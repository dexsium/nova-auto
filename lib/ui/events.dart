import 'common.dart';
import 'dart:math';

class Diagnostics extends ConsumerWidget {
  const Diagnostics({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final d = ref.watch(provider).d;
    final h = List<num>.from(d['history']);
    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        for (final (name, values) in <(String, Map<String, String>)>[
          (
            'Двигатель',
            {
              'Охлаждающая жидкость': "${d['temp']} °C",
              'Обороты': "${d['rpm']} об/мин",
              'Скорость': "${d['speed']} км/ч",
              'Напряжение': "${decimal(d['volts'])} В",
              'Нагрузка • впуск • дроссель': '—',
            },
          ),
          (
            'АКПП • Jatco',
            {
              'Температура масла': "${d['oil']} °C",
              'Селектор': d['gear'],
              'Передача': d['currentGear'] == 0 ? '—' : "${d['currentGear']}",
              'Состояние': d['transFault'] ? 'Ошибка' : 'Норма',
            },
          ),
          (
            'Аккумулятор',
            {
              'Минимум': "${decimal(h.reduce(min))} В",
              'Максимум': "${decimal(h.reduce(max))} В",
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
                  if (name == 'Аккумулятор')
                    CustomPaint(
                      size: const Size(double.infinity, 55),
                      painter: Chart(h),
                    ),
                ],
              ),
            ),
          ),
        const Text('Ошибки и предупреждения • только чтение'),
        if (!d['fault'] && !d['transFault'])
          const ListTile(title: Text('Активных ошибок нет')),
        if (d['fault'])
          const ListTile(
            title: Text('P0300 • Пропуски зажигания'),
            subtitle: Text('Обнаружены пропуски в нескольких цилиндрах'),
          ),
        if (d['transFault'])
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
            const ListTile(
              title: Text('Событий пока нет'),
              subtitle: Text('Попробуйте запустить прогрев в деморежиме.'),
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
              title: Text(events[e['type']]),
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
