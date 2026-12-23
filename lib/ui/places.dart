import 'package:flutter/services.dart';
import 'package:latlong2/latlong.dart';
import 'common.dart';
import '../data/ble.dart';

String coordinates(LatLng p) =>
    '${p.latitude.toStringAsFixed(5)}, ${p.longitude.toStringAsFixed(5)}';

class PlaceLabel extends StatefulWidget {
  final LatLng point;
  final String title;
  const PlaceLabel(this.point, this.title, {super.key});
  @override
  State<PlaceLabel> createState() => _PlaceState();
}

class _PlaceState extends State<PlaceLabel> {
  bool busy = false;
  String? address;
  @override
  void didUpdateWidget(PlaceLabel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.point != oldWidget.point) address = null;
  }

  Future<void> lookup() async {
    final p = widget.point;
    if (busy) return;
    setState(() => busy = true);
    try {
      final result = await const MethodChannel('nova/address')
          .invokeMethod<String>('lookup', {
            'lat': p.latitude,
            'lon': p.longitude,
          })
          .timeout(const Duration(seconds: 12));
      if (!mounted || widget.point != p) return;
      if (result == null || result.trim().isEmpty) {
        throw const FormatException();
      }
      address = result.trim();
    } catch (_) {
      if (mounted && p == widget.point) {
        message(context, 'Адрес недоступен. Координаты сохранены на экране.');
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(widget.title, style: const TextStyle(color: muted, fontSize: 13)),
      Text(address ?? coordinates(widget.point)),
      if (address == null)
        TextButton.icon(
          onPressed: busy ? null : lookup,
          icon: const Icon(Icons.place_outlined, size: 17),
          label: Text(busy ? 'Ищем адрес…' : 'Запросить адрес у Apple'),
        ),
    ],
  );
}

Future<void> editZone(
  BuildContext context,
  VehicleStateController c, {
  LatLng? point,
  Json? remove,
}) async {
  final link = c.cloud;
  if (link == null || c.isDemo || c.simulatedBoard) {
    message(context, 'Сначала привяжите модуль к серверу.');
    return;
  }
  if (remove == null && c.zones.length >= 8) {
    message(context, 'Уже создано 8 зон. Сначала удалите одну из них.');
    return;
  }
  String name = '';
  int radius = 500;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, refresh) => AlertDialog(
        title: Text(
          remove != null ? 'Удалить «${remove['name']}»?' : 'Новая геозона',
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (remove == null) ...[
                Text(coordinates(point!), style: const TextStyle(color: muted)),
                TextField(
                  maxLength: 32,
                  decoration: const InputDecoration(
                    labelText: 'Название',
                    hintText: 'Дом, работа…',
                  ),
                  onChanged: (v) => refresh(() => name = v.trim()),
                ),
                Text('Радиус  $radius м'),
                Slider(
                  value: radius.toDouble(),
                  min: 100,
                  max: 5000,
                  divisions: 49,
                  label: '$radius м',
                  onChanged: (v) => refresh(() => radius = v.round()),
                ),
                const Text(
                  'Центр и радиус сохранятся на вашем сервере. События появятся при пересечении границы после первого определения позиции.',
                  style: TextStyle(color: muted),
                ),
              ] else
                const Text(
                  'Уведомления для этой зоны прекратятся. История событий сохранится.',
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Отмена'),
          ),
          TextButton(
            onPressed: remove == null && name.isEmpty
                ? null
                : () => Navigator.pop(ctx, true),
            child: Text(remove == null ? 'Создать' : 'Удалить'),
          ),
        ],
      ),
    ),
  );
  if (ok != true || !context.mounted || link != c.cloud) return;
  if (c.d['bio'] == true && !await biometric()) {
    if (context.mounted) message(context, 'Биометрия не подтверждена.');
    return;
  }
  if (!context.mounted || link != c.cloud) return;
  try {
    await c.editZone(
      remove != null
          ? {'remove': remove['id']}
          : {
              'name': name,
              'lat': point!.latitude,
              'lon': point.longitude,
              'radius': radius,
            },
    );
    if (context.mounted) {
      message(context, remove == null ? 'Геозона создана' : 'Геозона удалена');
    }
  } catch (e) {
    if (context.mounted) {
      message(
        context,
        e is LinkError ? e.text : 'Нет подтверждения от сервера.',
      );
    }
  }
}

class ZonesPage extends ConsumerWidget {
  const ZonesPage({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(provider);
    return Scaffold(
      appBar: AppBar(title: const Text('Геозоны')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(14),
          children: [
            panel(
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    c.cloud == null
                        ? 'Для геозон привяжите сервер в настройках модуля.'
                        : 'Удерживайте любую точку на карте, чтобы создать зону. Доступно до 8 зон радиусом от 100 м до 5 км.',
                  ),
                  const SizedBox(height: 8),
                  Text(
                    c.pushEnabled && c.d[events[16]] != false
                        ? 'Push для геозон включены на этом iPhone.'
                        : 'Для оповещений включите Push в настройках модуля и «Геозона» в уведомлениях.',
                    style: const TextStyle(color: muted),
                  ),
                  if (c.cloudError != null)
                    Text(c.cloudError!, style: const TextStyle(color: amber)),
                  if (c.cloud != null)
                    TextButton(
                      onPressed: c.sync,
                      child: const Text('Обновить'),
                    ),
                ],
              ),
            ),
            for (final z in c.zones)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.radar, color: cyan),
                title: Text(z['name']),
                subtitle: Text(
                  [
                    '${z['radius']} м · ${coordinates(LatLng(z['lat'].toDouble(), z['lon'].toDouble()))}',
                    if (z['inside'] == null)
                      'Ожидание GPS'
                    else
                      '${z['inside'] == 1 ? 'Внутри' : 'Снаружи'} · ${stamp(DateTime.fromMillisecondsSinceEpoch(z['stamp'] * 1000).toIso8601String())}',
                  ].join('\n'),
                ),
                trailing: IconButton(
                  tooltip: 'Удалить геозону',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () => editZone(context, c, remove: z),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
