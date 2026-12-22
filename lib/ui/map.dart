import 'common.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:geolocator/geolocator.dart';
import 'package:url_launcher/url_launcher.dart';

class CarMap extends ConsumerStatefulWidget {
  final List<LatLng>? route;
  const CarMap({this.route, super.key});
  @override
  ConsumerState<CarMap> createState() => _CarMapState();
}

class _CarMapState extends ConsumerState<CarMap> {
  final controller = MapController();
  LatLng? phone;
  bool night = true;
  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  Future<void> locate() async {
    try {
      var p = await Geolocator.checkPermission();
      if (p == LocationPermission.denied) {
        p = await Geolocator.requestPermission();
      }
      if (p == LocationPermission.deniedForever ||
          p == LocationPermission.denied) {
        throw Exception();
      }
      final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          timeLimit: Duration(seconds: 20),
        ),
      );
      if (!mounted) return;
      setState(() => phone = LatLng(pos.latitude, pos.longitude));
      controller.move(phone!, 14);
    } catch (_) {
      if (mounted) message(context, 'Проверьте GPS и доступ к геопозиции');
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = ref.watch(provider), p = c.point, d = c.d, r = widget.route;
    final stale =
        !c.v.online ||
        DateTime.now().difference(DateTime.parse(d['updated'])).inMinutes >= 1;
    return Stack(
      children: [
        FlutterMap(
          mapController: controller,
          options: MapOptions(
            initialCenter: r?.first ?? p,
            initialZoom: 14,
            initialCameraFit: r == null
                ? null
                : CameraFit.coordinates(
                    coordinates: r,
                    padding: const EdgeInsets.all(38),
                  ),
          ),
          children: [
            ColorFiltered(
              colorFilter: ColorFilter.matrix(
                night
                    ? const [
                        -.83,
                        0,
                        0,
                        0,
                        225,
                        0,
                        -.8,
                        0,
                        0,
                        230,
                        0,
                        0,
                        -.7,
                        0,
                        220,
                        0,
                        0,
                        0,
                        1,
                        0,
                      ]
                    : const [
                        1,
                        0,
                        0,
                        0,
                        0,
                        0,
                        1,
                        0,
                        0,
                        0,
                        0,
                        0,
                        1,
                        0,
                        0,
                        0,
                        0,
                        0,
                        1,
                        0,
                      ],
              ),
              child: TileLayer(
                urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                userAgentPackageName: 'com.nova.auto',
              ),
            ),
            if (r != null)
              PolylineLayer(
                polylines: [Polyline(points: r, color: cyan, strokeWidth: 5)],
              ),
            if (c.zone != null && r == null)
              CircleLayer(
                circles: [
                  CircleMarker(
                    point: c.zone!,
                    useRadiusInMeter: true,
                    radius: 500,
                    color: cyan.withValues(alpha: .13),
                    borderColor: cyan,
                    borderStrokeWidth: 1,
                  ),
                ],
              ),
            MarkerLayer(
              markers: [
                Marker(
                  point: r?.last ?? p,
                  width: 42,
                  height: 42,
                  child: CircleAvatar(
                    backgroundColor: cyan,
                    child: Transform.rotate(
                      angle: d['heading'] * .0174533,
                      child: const Icon(Icons.navigation, color: bg),
                    ),
                  ),
                ),
                if (phone != null)
                  Marker(
                    point: phone!,
                    child: const Icon(Icons.person_pin_circle, color: amber),
                  ),
              ],
            ),
          ],
        ),
        Positioned(
          top: 4,
          left: 5,
          child: ColoredBox(
            color: bg,
            child: InkWell(
              onTap: () => launchUrl(
                Uri.parse('https://www.openstreetmap.org/copyright'),
              ),
              child: label(' © OpenStreetMap contributors ', 11),
            ),
          ),
        ),
        Positioned(
          top: 8,
          right: 8,
          child: Column(
            children: [
              IconButton.filled(
                onPressed: () => setState(() => night = !night),
                icon: Icon(night ? Icons.light_mode : Icons.dark_mode),
              ),
              if (r == null) ...[
                IconButton.filled(
                  onPressed: () => controller.move(p, 15),
                  icon: const Icon(Icons.directions_car),
                ),
                IconButton.filled(
                  onPressed: locate,
                  icon: const Icon(Icons.my_location),
                ),
              ],
            ],
          ),
        ),
        if (r == null)
          Positioned(
            left: 10,
            right: 10,
            bottom: 8,
            child: panel(
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                title: Text(
                  '${stale ? 'Последняя позиция' : d['Название']} • ${d['speed']} км/ч',
                ),
                subtitle: Text(
                  '${p.latitude.toStringAsFixed(5)}, ${p.longitude.toStringAsFixed(5)}\n${stamp(d['updated'])}${phone == null ? '' : ' • ${const Distance()(phone!, p).round()} м'}',
                ),
                children: [
                  TextButton(
                    onPressed: () async {
                      if (!await launchUrl(
                            Uri.https('yandex.ru', '/maps/', {
                              'rtext': '~${p.latitude},${p.longitude}',
                              'rtt': 'pd',
                            }),
                            mode: LaunchMode.externalApplication,
                          ) &&
                          context.mounted) {
                        message(context, 'Не удалось открыть маршрут');
                      }
                    },
                    child: const Text('Маршрут до автомобиля'),
                  ),
                  TextButton(
                    onPressed: () {
                      if (c.zone == null) {
                        d['zoneLat'] = p.latitude;
                        d['zoneLon'] = p.longitude;
                      } else {
                        d.remove('zoneLat');
                      }
                      c.save();
                    },
                    child: Text(
                      c.zone == null
                          ? 'Создать геозону 500 м'
                          : 'Удалить геозону',
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class Trips extends ConsumerStatefulWidget {
  const Trips({super.key});
  @override
  ConsumerState<Trips> createState() => _TripsState();
}

class _TripsState extends ConsumerState<Trips> {
  int period = 0;
  DateTimeRange? range;
  @override
  Widget build(BuildContext context) {
    final d = ref.watch(provider).d;
    final today = DateUtils.dateOnly(DateTime.now());
    final rows = (d['trips'] as List).where((e) {
      final day = DateUtils.dateOnly(DateTime.parse(e['date']));
      final n = today.difference(day).inDays;
      return switch (period) {
        0 => n == 0,
        1 => n == 1,
        2 => n < 7,
        3 => n < 30,
        _ => !day.isBefore(range!.start) && !day.isAfter(range!.end),
      };
    }).toList();
    num sum(String k) => rows.fold<num>(0, (n, e) => n + e[k]);
    const path = [
      LatLng(54.9848, 73.3682),
      LatLng(54.9814, 73.3732),
      LatLng(54.972, 73.381),
      LatLng(54.970, 73.392),
      LatLng(54.963, 73.384),
    ];
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        Wrap(
          spacing: 6,
          children: [
            for (final (i, s) in [
              'Сегодня',
              'Вчера',
              'Неделя',
              'Месяц',
              'Период',
            ].indexed)
              ChoiceChip(
                label: Text(s),
                selected: i == period,
                onSelected: (_) async {
                  if (i == 4) {
                    final dates = await showDateRangePicker(
                      context: context,
                      firstDate: DateTime(2013),
                      lastDate: today,
                    );
                    if (dates == null || !mounted) return;
                    range = dates;
                  }
                  setState(() => period = i);
                },
              ),
          ],
        ),
        panel(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              label('${sum('km')} км  •  ${sum('mins')} мин', 22, cyan),
              Text(
                'Поездок: ${rows.length}   •   ${decimal(sum('litres'))} л   •   ${decimal(sum('litres') * d['price'])} ₽',
              ),
            ],
          ),
        ),
        for (final e in rows)
          Builder(
            builder: (context) {
              final start = DateTime.parse(e['date']),
                  end = start.add(Duration(minutes: e['mins']));
              final details =
                  '${stamp(e['date'])} – ${stamp(end.toIso8601String()).substring(12)}\n${e['km']} км • ${e['mins']} мин • ${decimal(e['litres'] * d['price'])} ₽';
              return ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.route, color: cyan),
                title: const Text('Соборная пл. → ул. Ленина'),
                subtitle: Text(details),
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => Scaffold(
                      appBar: AppBar(title: const Text('Маршрут • Демо')),
                      body: SafeArea(
                        child: Column(
                          children: [
                            const Expanded(child: CarMap(route: path)),
                            panel(
                              Text(
                                '$details\nСредняя ${(e['km'] * 60 / e['mins']).round()} км/ч • Макс. 68 км/ч\nТопливо ${decimal(e['litres'])} л',
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
      ],
    );
  }
}
