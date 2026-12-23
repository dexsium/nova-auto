import 'dart:math';
import '../domain/diagnostics.dart';
import 'common.dart';

String _date(int seconds) => stamp(
  DateTime.fromMillisecondsSinceEpoch(seconds * 1000).toIso8601String(),
);

class HistoryLink extends StatelessWidget {
  const HistoryLink({super.key});
  @override
  Widget build(BuildContext context) => ListTile(
    leading: const Icon(Icons.history),
    title: const Text('История команд'),
    trailing: const Icon(Icons.chevron_right),
    onTap: () => Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => const _Commands())),
  );
}

const _stages = {
  'created': 'Создана',
  'sending': 'Отправка',
  'sent': 'Отправлена',
  'received': 'Получена платой',
  'validating': 'Проверка',
  'accepted': 'Принята',
  'delivered': 'Ответ получен',
  'executing': 'Выполнение',
  'done': 'Выполнена',
  'completed': 'Выполнена',
  'rejected': 'Отклонена',
  'expired': 'Истёк срок',
  'unknown': 'Нет подтверждения',
  'failed': 'Ошибка',
};
const _actions = {
  'arm': 'Постановка на охрану',
  'disarm': 'Снятие с охраны',
  'start': 'Запуск',
  'stop': 'Остановка',
  'extend': 'Продление',
  'status': 'Статус',
};
String _stage(String s) => _stages[s.toLowerCase()] ?? s;

class _Commands extends ConsumerStatefulWidget {
  const _Commands();
  @override
  ConsumerState<_Commands> createState() => _CommandsState();
}

class _CommandsState extends ConsumerState<_Commands> {
  final remote = <Json>[];
  bool loading = false, error = false, more = false;
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load({bool next = false}) async {
    final link = ref.read(provider).cloud;
    if (loading || link == null) return;
    setState(() {
      loading = true;
      error = false;
    });
    try {
      final page =
          ((await link.commands(next ? remote.last['seq'] : null))['commands']
                  as List)
              .whereType<Json>()
              .toList();
      if (!mounted || ref.read(provider).cloud != link) return;
      if (!next) remote.clear();
      remote.addAll(page);
      more = page.length == 50;
    } catch (_) {
      error = true;
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = ref.watch(provider);
    final all = [
      ...(c.d['localCommands'] as List? ?? []).whereType<Json>(),
      if (c.cloud != null) ...remote,
    ]..sort((a, b) => b['sent'].compareTo(a['sent']));
    return Scaffold(
      appBar: AppBar(
        title: const Text('История команд'),
        actions: [
          if (c.cloud != null)
            IconButton(
              icon: const Icon(Icons.refresh),
              onPressed: loading ? null : () => load(),
            ),
        ],
      ),
      body: SafeArea(
        child: ListView.builder(
          itemCount: all.length + 1,
          itemBuilder: (_, i) {
            if (i == all.length) {
              return Column(
                children: [
                  if (loading) const LinearProgressIndicator(),
                  if (error)
                    const ListTile(
                      title: Text('Не удалось получить историю с сервера'),
                    ),
                  if (!loading && all.isEmpty)
                    const ListTile(title: Text('Запросов пока нет')),
                  if (more)
                    TextButton(
                      onPressed: loading ? null : () => load(next: true),
                      child: const Text('Показать ещё'),
                    ),
                ],
              );
            }
            final row = all[i];
            return ExpansionTile(
              title: Text(
                '${_actions[row['op']] ?? 'Статус'} • ${_stage(row['status'])}',
              ),
              subtitle: Text(
                '${row['channel'] ?? 'Сервер'} · ${_date(row['sent'])}',
              ),
              children: [
                for (final s in (row['steps'] as List))
                  ListTile(
                    dense: true,
                    leading: const Icon(Icons.circle, size: 8, color: cyan),
                    title: Text(_stage(s['status'])),
                    trailing: Text(
                      DateTime.fromMillisecondsSinceEpoch(
                        s['at'],
                      ).toIso8601String().substring(11, 23),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class PowerHistory extends ConsumerStatefulWidget {
  const PowerHistory({super.key});
  @override
  ConsumerState<PowerHistory> createState() => _PowerHistoryState();
}

class _PowerHistoryState extends ConsumerState<PowerHistory> {
  int days = 1, token = 0;
  bool server = false, loading = false, error = false;
  List<Json> samples = [], diagnostics = [], faults = [];
  int? next;
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load({bool append = false}) async {
    final c = ref.read(provider), seq = ++token;
    setState(() {
      error = false;
      loading = true;
      if (!append) {
        samples = [];
        diagnostics = [];
        faults = [];
        next = null;
      }
    });
    try {
      if (server) {
        final m = await c.cloud!.metrics(days, append ? next : null);
        if (!mounted || seq != token) return;
        samples = (m['samples'] as List).whereType<Json>().toList();
        diagnostics.addAll((m['diagnostics'] as List).whereType<Json>());
        faults = (m['faults'] as List).whereType<Json>().toList();
        next = m['next'];
      } else {
        final rows = await c.repo?.voltage(c.series, days);
        if (!mounted || seq != token) return;
        samples = rows ?? [];
      }
    } catch (_) {
      if (seq == token) error = true;
    } finally {
      if (mounted && seq == token) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = ref.watch(provider);
    final units = Units(c.d);
    final values = [...samples];
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final v = c.v.batteryVoltage;
    final at = c.v.reading<num>('volts').updated;
    if (!server &&
        v != null &&
        at != null &&
        c.v.online &&
        at.millisecondsSinceEpoch ~/ 1000 >= now - days * 86400) {
      values.add({
        'time': at.millisecondsSinceEpoch ~/ 1000,
        'lo': v,
        'hi': v,
        'avg': v,
      });
    }
    return panel(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: label('Напряжение АКБ', 19, cyan)),
              IconButton(
                tooltip: 'Обновить график',
                onPressed: loading ? null : () => load(),
                icon: const Icon(Icons.refresh),
              ),
            ],
          ),
          Wrap(
            spacing: 6,
            children: [
              for (final e in const {
                1: 'Сутки',
                7: 'Неделя',
                30: 'Месяц',
              }.entries)
                ChoiceChip(
                  showCheckmark: false,
                  label: Text(e.value),
                  selected: days == e.key,
                  onSelected: (_) {
                    days = e.key;
                    load();
                  },
                ),
            ],
          ),
          if (c.cloud != null)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(server ? 'История сервера' : 'История телефона'),
              value: server,
              onChanged: (value) {
                server = value;
                load();
              },
            ),
          if (loading) const LinearProgressIndicator(),
          if (error || c.storageError)
            const Text(
              'Часть истории недоступна. Обновите данные.',
              style: TextStyle(color: amber),
            ),
          if (values.isEmpty && !loading)
            const Text('За этот период показаний нет'),
          if (values.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              'Мин. ${decimal(values.map<num>((s) => s['lo']).reduce(min))} В     Макс. ${decimal(values.map<num>((s) => s['hi']).reduce(max))} В',
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              height: 94,
              child: CustomPaint(painter: _Voltage(values, days, now)),
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  _date(now - days * 86400),
                  style: const TextStyle(color: muted, fontSize: 12),
                ),
                const Text(
                  'Сейчас',
                  style: TextStyle(color: muted, fontSize: 12),
                ),
              ],
            ),
            Text(
              'Среднее и диапазон за ${days == 1
                  ? '5 мин'
                  : days == 7
                  ? '30 мин'
                  : '2 ч'}',
              style: const TextStyle(color: muted, fontSize: 12),
            ),
          ],
          if (server) ...[
            ExpansionTile(
              title: const Text('Журнал кодов с сервера'),
              children: [
                if (faults.isEmpty) const Text('Нет показаний'),
                for (final f in faults)
                  ListTile(
                    title: Text(
                      parseCodes(f['codes'])
                              ?.map(
                                (code) =>
                                    '$code • ${descriptions[code] ?? 'См. документацию автомобиля'}',
                              )
                              .join('\n')
                              .replaceFirst(RegExp(r'^$'), 'Нет кодов') ??
                          '—',
                    ),
                    subtitle: Text(_date(f['at'])),
                  ),
              ],
            ),
            ExpansionTile(
              title: const Text('Показания с сервера'),
              children: [
                for (final row in diagnostics)
                  ListTile(
                    title: Text(_date(row['at'])),
                    subtitle: Text(
                      'АКБ ${row['batteryVoltage'] ?? '—'} В  ·  ${row['rpm'] ?? '—'} об/мин\nДвигатель ${units.temperature(row['engineTemperature'])}  ·  АКПП ${units.temperature(row['transmissionTemperature'])}',
                    ),
                  ),
                if (next != null)
                  TextButton(
                    onPressed: loading ? null : () => load(append: true),
                    child: const Text('Загрузить ещё'),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _Voltage extends CustomPainter {
  final List<Json> rows;
  final int days, now;
  _Voltage(this.rows, this.days, this.now);
  @override
  void paint(Canvas canvas, Size size) {
    final low = rows.map<num>((s) => s['lo']).reduce(min) - .2,
        high = rows.map<num>((s) => s['hi']).reduce(max) + .2;
    final line = Paint()
      ..color = cyan
      ..strokeWidth = 1.8;
    final grid = Paint()..color = Colors.white12;
    for (int i = 0; i < 5; i++) {
      final y = size.height * i / 4;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
    }
    double y(num n) => size.height * (high - n) / (high - low);
    Offset? prev;
    for (final row in rows) {
      final x = (size.width * (1 + (row['time'] - now) / (days * 86400)))
          .clamp(2.0, size.width - 2)
          .toDouble();
      final p = Offset(x, y(row['avg']));
      if (prev != null && p.dx - prev.dx < size.width / 100) {
        canvas.drawLine(prev, p, line);
      }
      canvas.drawLine(Offset(x, y(row['lo'])), Offset(x, y(row['hi'])), line);
      canvas.drawCircle(p, 1.8, line);
      prev = p;
    }
  }

  @override
  bool shouldRepaint(_Voltage old) => true;
}
