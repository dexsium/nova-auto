import 'dart:io';
import '../domain/diagnostics.dart';
import 'common.dart';
import 'history.dart';
import 'access.dart';
import 'places.dart';

import 'package:go_router/go_router.dart';
import 'package:geolocator/geolocator.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

const secure = FlutterSecureStorage();
Future<String?> ask(
  BuildContext context,
  String title, {
  String initial = '',
  bool pin = false,
}) async {
  String value = initial;
  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: TextFormField(
        initialValue: initial,
        autofocus: true,
        obscureText: pin,
        keyboardType: pin ? TextInputType.number : null,
        onChanged: (s) => value = s,
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Отмена'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(ctx, value.trim()),
          child: const Text('Готово'),
        ),
      ],
    ),
  );
}

class Settings extends ConsumerWidget {
  final bool simulator;
  const Settings({this.simulator = false, super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(provider), d = c.d;
    Widget toggle(String k, String title, {bool fallback = false}) =>
        SwitchListTile(
          title: Text(title),
          value: d[k] ?? fallback,
          onChanged: (v) => c.set(k, v),
        );
    Widget number(
      String k,
      String title,
      num min,
      num max, {
      bool fraction = false,
    }) => ListTile(
      title: Text(title),
      trailing: Text('${d[k] ?? '—'}', style: const TextStyle(color: cyan)),
      onTap: () async {
        final t = await ask(
          context,
          '$title ($min … $max)',
          initial: '${d[k] ?? ''}',
        );
        if (t == null || !context.mounted) return;
        final n = fraction
            ? double.tryParse(t.replaceAll(',', '.'))
            : int.tryParse(t);
        if (n == null || !n.isFinite || n < min || n > max) {
          message(context, 'Проверьте значение');
          return;
        }
        c.set(k, n);
      },
    );
    Widget group(String title, IconData icon, List<Widget> children) =>
        ExpansionTile(
          leading: Icon(icon, color: cyan),
          title: Text(title),
          children: children,
        );
    Widget choose(String k, List<String> names, {bool index = false}) => Wrap(
      spacing: 6,
      children: [
        for (final (i, s) in names.indexed)
          ChoiceChip(
            label: Text(s),
            selected: d[k] == (index ? i : s),
            onSelected: (_) => c.set(k, index ? i : s),
          ),
      ],
    );
    if (simulator && !c.isDemo) {
      return Scaffold(
        appBar: AppBar(title: const Text('Симулятор автомобиля')),
        body: const Center(child: Text('Включите деморежим в настройках')),
      );
    }
    if (simulator) {
      return Scaffold(
        appBar: AppBar(title: const Text('Симулятор автомобиля')),
        body: AbsorbPointer(
          absorbing: c.pending != null,
          child: ListView(
            padding: const EdgeInsets.all(14),
            children: [
              const Text('Готовые сценарии'),
              Wrap(
                spacing: 6,
                children: [
                  for (final (i, s) in scenarios.indexed)
                    ActionChip(
                      label: Text(s),
                      onPressed: () {
                        c.scenario(i);
                        context.pop(true);
                      },
                    ),
                ],
              ),
              const Divider(),
              choose('security', [
                'Охрана',
                'Открыто',
                'Тревога',
                'Неизвестно',
              ], index: true),
              Wrap(
                spacing: 6,
                children: [
                  for (final s in ['Выключить', 'Прогрев', 'Водитель'])
                    ActionChip(
                      label: Text(s),
                      onPressed: () {
                        c.mock.engine(
                          s != 'Выключить',
                          driver: s == 'Водитель',
                        );
                        c.save();
                      },
                    ),
                ],
              ),
              for (final key in doors) toggle(key, key),
              toggle('lights', 'Фары'),
              toggle('brake', 'Ручной тормоз'),
              toggle('fail', 'Отказ при запуске'),
              number('fuel', 'Топливо, л', 0, d['tank']),
              number('temp', 'Двигатель, °C', -60, 140),
              number('inside', 'Салон, °C', -60, 80),
              number('oil', 'АКПП, °C', -60, 160),
              number('volts', 'АКБ, В', 0, 18, fraction: true),
              number('speed', 'Скорость, км/ч', 0, 220),
              number('rpm', 'Обороты', 0, 8000),
              choose('gear', ['P', 'R', 'N', 'D', '2', '1']),
              toggle('online', 'Связь'),
              number('signal', 'Сигнал', 0, 4),
              choose('network', ['4G', 'LTE', '3G', '2G', 'Bluetooth']),
              number('lat', 'Широта', -85, 85, fraction: true),
              number('lon', 'Долгота', -180, 180, fraction: true),
              toggle('fault', 'Ошибка двигателя'),
              toggle('transFault', 'Ошибка АКПП'),
              for (final i in [5, 6, 7])
                ListTile(
                  title: Text(events[i]),
                  onTap: () => c.log(i, events[i]),
                ),
            ],
          ),
        ),
      );
    }
    return ListView(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      children: [
        ListTile(
          leading: const Icon(Icons.bluetooth, color: cyan),
          title: const Text('Подключение'),
          subtitle: Text(
            c.isDemo
                ? 'Перейти к модулю ESP32'
                : c.v.online
                ? 'Bluetooth • ${c.moduleId}'
                : c.moduleId == null
                ? 'Найти модуль ESP32'
                : '${c.moduleId} • нет связи',
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => context.push('/connect'),
        ),
        SwitchListTile(
          title: const Text('Демонстрационный режим'),
          subtitle: Text(
            c.isDemo
                ? 'Автомобиль моделируется на телефоне'
                : 'При включении связь с модулем завершится',
          ),
          value: c.isDemo,
          onChanged: c.pending != null || c.session.busy ? null : c.switchMode,
        ),
        if (c.isDemo)
          ListTile(
            leading: const Icon(Icons.tune, color: cyan),
            title: const Text('Симулятор автомобиля'),
            subtitle: const Text('Демо • оборудование отключено'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () async {
              if (await context.push<bool>('/sim') == true && context.mounted) {
                ref.read(tabIndexProvider.notifier).state = 0;
              }
            },
          ),
        group('Мой автомобиль', CupertinoIcons.car_detailed, [
          if (c.photo != null)
            Image.memory(c.photo!, height: 130)
          else
            Image.asset('${assets}base.webp', height: 130),
          if (Platform.isIOS)
            ListTile(
              leading: const Icon(Icons.add_photo_alternate_outlined),
              title: Text(
                c.photo == null ? 'Выбрать фотографию' : 'Заменить фотографию',
              ),
              subtitle: const Text('Снимок хранится на этом iPhone'),
              onTap: () async {
                try {
                  await c.changePhoto('pick');
                } catch (_) {
                  if (context.mounted) {
                    message(context, 'Не удалось загрузить изображение');
                  }
                }
              },
              trailing: c.photo == null
                  ? null
                  : IconButton(
                      tooltip: 'Вернуть стандартное изображение',
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () async {
                        try {
                          await c.changePhoto('remove');
                        } catch (_) {
                          if (context.mounted) {
                            message(context, 'Не удалось удалить фотографию');
                          }
                        }
                      },
                    ),
            ),
          for (final k in profile.keys)
            ListTile(
              title: Text(k),
              subtitle: Text(d[k] == '' ? 'Указать' : d[k]),
              onTap: () async {
                final t = await ask(context, k, initial: d[k]);
                if (t != null && t.isNotEmpty) c.set(k, t);
              },
            ),
          number(
            'tank',
            'Объём бака, л',
            (d['fuel'] ?? 0) > 0 ? d['fuel'] : 1,
            150,
          ),
        ]),
        if (!c.isDemo)
          const ListTile(
            leading: Icon(CupertinoIcons.power, color: muted),
            title: Text('Автозапуск'),
            subtitle: Text('Недоступен с прошивкой для чтения данных.'),
          ),
        if (c.isDemo)
          group('Автозапуск', CupertinoIcons.power, [
            number('minutes', 'Прогрев, мин', 1, 60),
            if (c.v.running && c.v.start == Start.remote)
              ListTile(
                title: const Text('Продлить на 5 минут'),
                onTap: () async {
                  final e = await c.send(Op.extend);
                  if (context.mounted) message(context, e ?? 'Прогрев продлён');
                },
              ),
            const ListTile(
              subtitle: Text(
                'Проверка выполняется только в открытом деморежиме. Для расписания выберите время и дни недели. Действуют общий лимит за сутки и интервал.',
              ),
            ),
            toggle('automationEnabled', 'Проверять условия в демо'),
            toggle('schedule', 'Расписание'),
            ListTile(
              title: Text(d['time'] ?? 'Выбрать время'),
              onTap: () async {
                final time = await showTimePicker(
                  context: context,
                  initialTime: TimeOfDay.now(),
                );
                if (time != null && context.mounted) {
                  c.set('timeMinutes', time.hour * 60 + time.minute);
                  c.set('time', time.format(context));
                }
              },
            ),
            Wrap(
              children: [
                for (final day in ['Пн', 'Вт', 'Ср', 'Чт', 'Пт', 'Сб', 'Вс'])
                  FilterChip(
                    label: Text(day),
                    selected: d[day] ?? false,
                    onSelected: (v) => c.set(day, v),
                  ),
              ],
            ),
            toggle('byTemperature', 'По температуре двигателя'),
            number('threshold', 'Порог, °C', -45, 0),
            number('interval', 'Интервал, ч', 1, 24),
            number('limit', 'Лимит запусков', 1, 10),
          ]),
        group('Уведомления', CupertinoIcons.bell, [
          SwitchListTile(
            title: const Text('Системные уведомления'),
            subtitle: Text(
              c.isDemo
                  ? 'Локальные события симулятора'
                  : 'Локальные события при связи с модулем',
            ),
            value: d['notify'] ?? false,
            onChanged: (v) async {
              final ok = v && await c.notifications!.request();
              c.set('notify', ok);
              if (v && !ok && context.mounted) {
                message(
                  context,
                  'Разрешите уведомления в настройках устройства',
                );
              }
            },
          ),
          ListTile(
            title: const Text('Разрешения устройства'),
            onTap: Geolocator.openAppSettings,
          ),
          if (!c.isDemo)
            ListTile(
              title: Text('Геозоны · ${c.zones.length}'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const ZonesPage()),
              ),
            ),
          for (final s in events) toggle(s, s, fallback: true),
        ]),
        group('Безопасность', CupertinoIcons.lock, [
          SwitchListTile(
            title: Text(
              c.isDemo ? 'Биометрия для команд' : 'Face ID или Touch ID',
            ),
            subtitle: c.isDemo
                ? null
                : const Text(
                    'Подтверждать изменение настроек модуля, геозон и обновление прошивки',
                  ),
            value: d['bio'] ?? false,
            onChanged: (_) async {
              if (await biometric()) {
                c.set('bio', d['bio'] != true);
              } else if (context.mounted) {
                message(context, 'Биометрия не подтверждена');
              }
            },
          ),
          ListTile(
            title: Text(d['pin'] == true ? 'Отключить PIN' : 'Установить PIN'),
            subtitle: const Text('Блокировка при запуске и сворачивании'),
            onTap: () async {
              final old = d['pin'] == true;
              final t = await ask(
                context,
                old ? 'Текущий PIN' : 'Новый PIN (4–8 цифр)',
                pin: true,
              );
              if (t == null) return;
              if (!RegExp(r'^\d{4,8}$').hasMatch(t) ||
                  old && await secure.read(key: 'pin') != t) {
                if (context.mounted) message(context, 'Некорректный PIN');
                return;
              }
              if (old) {
                c.set('pin', false);
                await secure.delete(key: 'pin');
              } else {
                await secure.write(key: 'pin', value: t);
                c.set('pin', true);
              }
            },
          ),
          if (!c.isDemo)
            ListTile(
              title: const Text('Устройства и доступ'),
              subtitle: Text(
                c.cloud == null
                    ? 'Сервер не привязан'
                    : 'Этот iPhone и ${c.cloud!.id}',
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const AccessPage()),
              ),
            ),
        ]),
        group('Дополнительно', Icons.info_outline, [
          number('price', 'Стоимость литра, ₽', 0, 999, fraction: true),
          const ListTile(
            title: Text('Единицы измерения'),
            subtitle: Text(
              'Цена топлива и калибровка модуля задаются в литрах и °C.',
            ),
          ),
          toggle('miles', 'Мили вместо километров'),
          toggle('fahrenheit', 'Температура в °F'),
          toggle('gallons', 'Галлоны США вместо литров'),
          const HistoryLink(),
          ListTile(
            title: const Text('О приложении'),
            leading: const Icon(Icons.info_outline),
            onTap: () async {
              Map<String, String>? info;
              try {
                info = await VehicleStateController.files
                    .invokeMapMethod<String, String>('about');
              } catch (_) {}
              if (!context.mounted) return;
              showDialog<void>(
                context: context,
                builder: (ctx) => AlertDialog(
                  title: const Text('Nova Auto'),
                  content: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Версия ${info?['version'] ?? '1.0.0'}  •  Сборка ${info?['build'] ?? '—'}',
                        ),
                        if (info != null) Text('SDK  ${info['sdk']}'),
                        const Divider(),
                        Text('Канал  ${c.badge}'),
                        Text('Прошивка  ${c.v.firmwareVersion ?? '—'}'),
                        const SizedBox(height: 12),
                        const Text(
                          'Телеметрия, поездки и журнал автомобиля. В режиме модуля доступны чтение данных и обслуживание. Управление автомобилем и проверка расписания доступны только в демо.',
                        ),
                        const SizedBox(height: 12),
                        const Text(
                          'До привязки сервера данные сохраняются локально. После привязки модуль передаёт показания и маршруты на выбранный сервер.',
                        ),
                        TextButton(
                          onPressed: () => showLicensePage(
                            context: ctx,
                            applicationName: 'Nova Auto',
                            applicationVersion: info?['version'],
                          ),
                          child: const Text('Лицензии компонентов'),
                        ),
                      ],
                    ),
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(ctx),
                      child: const Text('Закрыть'),
                    ),
                  ],
                ),
              );
            },
          ),
          if (Platform.isIOS)
            ListTile(
              title: const Text('Сохранить журнал диагностики'),
              subtitle: const Text('Файл JSON без координат и ключей'),
              leading: const Icon(Icons.ios_share),
              onTap: () async {
                try {
                  final ok = await VehicleStateController.files
                      .invokeMethod<bool>('export', diagnosticReport(d));
                  if (ok == true && context.mounted) {
                    message(context, 'Журнал сохранён');
                  }
                } catch (_) {
                  if (context.mounted) {
                    message(context, 'Не удалось сохранить файл');
                  }
                }
              },
            ),
        ]),
      ],
    );
  }
}
