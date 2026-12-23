import 'common.dart';
import 'dart:math';

class Diagnostics extends ConsumerWidget {
  const Diagnostics({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(provider), d = c.d;
    final h = (d['history'] as List).whereType<num>().toList();
    final units = Units(d);
    final voltage = c.v.batteryVoltage;
    final updated = c.v.lastUpdated;
    final fault = d['fault'] as bool?,
        transmissionFault = d['transFault'] as bool?;
    String metric(num? value, String unit) =>
        value == null ? '—' : '$value $unit';
    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        if (!c.isDemo)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(
              updated == null
                  ? 'Показания модуля ещё не получены'
                  : '${c.v.online ? 'Обновлено' : 'Нет связи • Последние показания'}  ${stamp(updated.toLocal().toIso8601String())}',
              style: TextStyle(color: c.v.online ? muted : amber),
            ),
          ),
        for (final (name, values) in <(String, Map<String, String>)>[
          (
            'Двигатель',
            {
              'Охлаждающая жидкость': units.temperature(c.v.engineTemperature),
              'Обороты': metric(c.v.rpm, 'об/мин'),
              'Скорость': units.speed(c.v.speed),
              'Напряжение': voltage == null ? '—' : '${decimal(voltage)} В',
              if (c.isDemo) 'Нагрузка • впуск • дроссель': '—',
            },
          ),
          (
            c.isDemo ? 'АКПП • Jatco' : 'АКПП',
            {
              'Температура масла': units.temperature(
                c.v.transmissionTemperature,
              ),
              'Селектор': c.v.gearPosition ?? '—',
              'Передача': (c.v.currentGear ?? 0) == 0
                  ? '—'
                  : '${c.v.currentGear}',
              'Состояние': switch (transmissionFault) {
                true => 'Ошибка',
                false => 'Ошибок нет',
                null => '—',
              },
            },
          ),
          if (!c.isDemo)
            (
              'Датчики модуля',
              {
                'Влажность': metric(d['humidity'], '%'),
                'Давление': metric(d['pressure'], 'гПа'),
                'Резервная батарея': metric(d['backup'], 'В'),
                'Сигнал модема': metric(d['dbm'], 'дБм'),
                'Возраст фиксации GPS': metric(d['gpsAge'], 'с'),
              },
            ),
          (
            'Аккумулятор',
            {
              'Минимум': h.isEmpty ? '—' : '${decimal(h.reduce(min))} В',
              'Максимум': h.isEmpty ? '—' : '${decimal(h.reduce(max))} В',
            },
          ),
        ])
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: panel(
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  label(name, 19, cyan),
                  for (final e in values.entries)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Row(
                        children: [
                          Expanded(child: Text(e.key)),
                          Text(e.value),
                        ],
                      ),
                    ),
                  if (name == 'Аккумулятор' && h.isNotEmpty)
                    CustomPaint(
                      size: const Size(double.infinity, 55),
                      painter: Chart(h),
                    ),
                ],
              ),
            ),
          ),
        if (!c.isDemo && updated != null)
          ExpansionTile(
            title: const Text('Время показаний'),
            subtitle: const Text(
              'Если модуль не передал время замера, указано время пакета.',
            ),
            children: [
              for (final e in const {
                'temp': 'Двигатель',
                'inside': 'Салон',
                'oil': 'АКПП',
                'volts': 'АКБ',
                'fuel': 'Топливо',
                'odo': 'Пробег',
                'speed': 'Скорость',
                'rpm': 'Обороты',
                'humidity': 'Влажность',
                'pressure': 'Давление',
                'backup': 'Резервная батарея',
                'dbm': 'Сигнал',
                'lat': 'GPS',
              }.entries)
                if (d[e.key] != null)
                  Builder(
                    builder: (_) {
                      final reading = c.v.reading<num>(e.key);
                      final meta = d['metadata']?[e.key];
                      final seconds = reading.updated == null
                          ? null
                          : DateTime.now()
                                .difference(reading.updated!)
                                .inSeconds;
                      final stale =
                          !c.v.online ||
                          seconds == null ||
                          seconds < 0 ||
                          meta?['fresh'] == false ||
                          (meta?['ttl'] is num &&
                              meta['ttl'] > 0 &&
                              seconds > meta['ttl']);
                      return ListTile(
                        dense: true,
                        title: Text(e.value),
                        subtitle: Text(
                          "${meta == null ? 'Пакет' : 'Замер'} · ${stamp(reading.updated?.toLocal().toIso8601String())}"
                          "${stale ? ' · устарело' : ''}",
                          style: TextStyle(color: stale ? amber : muted),
                        ),
                      );
                    },
                  ),
            ],
          ),
        const Text('Ошибки и предупреждения • только чтение'),
        if (fault == false && transmissionFault == false)
          const ListTile(title: Text('Активных ошибок нет')),
        if (fault == null && transmissionFault == null)
          const ListTile(title: Text('Модуль не передал данные об ошибках')),
        if (fault == null && transmissionFault != null)
          const ListTile(title: Text('Нет данных об ошибках двигателя')),
        if (transmissionFault == null && fault != null)
          const ListTile(title: Text('Нет данных об ошибках АКПП')),
        if (!c.isDemo && fault == true)
          const ListTile(title: Text('Ошибка двигателя')),
        if (!c.isDemo && transmissionFault == true)
          const ListTile(title: Text('Ошибка АКПП')),
        if (c.isDemo && fault == true)
          const ListTile(
            title: Text('P0300 • Пропуски зажигания'),
            subtitle: Text('Обнаружены пропуски в нескольких цилиндрах'),
          ),
        if (c.isDemo && transmissionFault == true)
          const ListTile(
            title: Text('P0700 • АКПП'),
            subtitle: Text('Блок управления трансмиссией сообщил об ошибке'),
          ),
        for (final e in d['logs'])
          if ([8, 9, 15].contains(e['type']))
            ListTile(title: Text(e['text']), subtitle: Text(stamp(e['time']))),
      ],
    );
  }
}

class Chart extends CustomPainter {
  final List<num> h;
  Chart(this.h);
  @override
  void paint(Canvas canvas, Size size) {
    final path = Path();
    for (int i = 0; i < max(2, h.length); i++) {
      final y = size.height * (1 - h[min(i, h.length - 1)] / 18);
      if (i == 0) {
        path.moveTo(0, y);
      } else {
        path.lineTo(i * size.width / max(1, h.length - 1), y);
      }
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = cyan
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
  }

  @override
  bool shouldRepaint(Chart old) => true;
}

class EventsPage extends ConsumerStatefulWidget {
  const EventsPage({super.key});
  @override
  ConsumerState<EventsPage> createState() => _EventsPageState();
}

class _EventsPageState extends ConsumerState<EventsPage> {
  int filter = -1;
  @override
  Widget build(BuildContext context) {
    final c = ref.watch(provider);
    final logs = (c.d['logs'] as List)
        .where((e) => filter < 0 || filter == e['type'])
        .toList();
    return Scaffold(
      appBar: AppBar(
        title: const Text('Уведомления'),
        actions: [
          IconButton(
            onPressed: () {
              for (final e in c.d['logs']) {
                e['read'] = true;
              }
              c.save();
            },
            icon: const Icon(Icons.done_all),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          DropdownButton<int>(
            isExpanded: true,
            value: filter,
            items: [
              for (int i = -1; i < events.length; i++)
                DropdownMenuItem(
                  value: i,
                  child: label(i < 0 ? 'Все события' : events[i]),
                ),
            ],
            onChanged: (v) => setState(() => filter = v!),
          ),
          if (logs.isEmpty)
            ListTile(
              title: const Text('Событий пока нет'),
              subtitle: Text(
                c.isDemo
                    ? 'Попробуйте запустить прогрев в деморежиме.'
                    : 'Здесь появятся события вашего автомобиля.',
              ),
            ),
          for (final (i, e) in logs.indexed) ...[
            if (i == 0 ||
                logs[i - 1]['time'].substring(0, 10) !=
                    e['time'].substring(0, 10))
              Text(e['time'].substring(0, 10)),
            ListTile(
              leading: Icon(
                e['read']
                    ? Icons.notifications_none
                    : Icons.notifications_active,
                color: [8, 15].contains(e['type'])
                    ? red
                    : [0, 1, 11, 12, 14].contains(e['type'])
                    ? green
                    : e['type'] >= 9
                    ? amber
                    : cyan,
              ),
              title: Text(
                e['type'] == -1 ? 'Журнал модуля' : events[e['type']],
              ),
              subtitle: Text(e['text']),
              trailing: Text(e['time'].substring(11, 16)),
              onTap: () {
                e['read'] = true;
                c.save();
              },
            ),
          ],
        ],
      ),
    );
  }
}
