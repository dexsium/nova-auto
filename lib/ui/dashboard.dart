import 'dart:async';
import 'common.dart';
import 'controls.dart';
import 'package:go_router/go_router.dart';

class Dashboard extends ConsumerWidget {
  const Dashboard({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(provider), v = c.v, d = c.d;
    final busy = c.pending != null;
    final demo = c.isDemo;
    final available = c.canControl;
    void connection() => context.push('/connect');
    final run = v.running;
    final err = v.engine == Engine.error;
    final start = c.pending?.action == Op.start;
    final stop = c.pending?.action == Op.stop;
    final status = v.online ? v.security.index : 3;
    final color = [green, amber, red, muted][status];
    final canStop = run && v.block(Op.stop) == null;
    Future<void> send(Op a) async {
      if (!demo || !available) return;
      if (d['bio'] == true &&
          [Op.disarm, Op.start, Op.stop].contains(a) &&
          !await biometric()) {
        if (context.mounted) message(context, 'Биометрия не подтверждена');
        return;
      }
      if (!context.mounted || demo != c.isDemo) return;
      final error = await c.send(a);
      if (context.mounted && error != null) message(context, error);
    }

    return LayoutBuilder(
      builder: (context, b) {
        final w = b.maxWidth.clamp(0, 500).toDouble();
        return SingleChildScrollView(
          child: Center(
            child: SizedBox(
              width: w,
              child: Column(
                children: [
                  SizedBox(
                    height: w * .795,
                    child: Stack(
                      children: [
                        Positioned.fill(
                          child: DecoratedBox(
                            decoration: const BoxDecoration(
                              gradient: RadialGradient(
                                center: Alignment(0, -.8),
                                radius: 1.15,
                                colors: [
                                  Color(0xff32495c),
                                  Color(0xff101e2b),
                                  bg,
                                ],
                              ),
                            ),
                          ),
                        ),
                        Positioned(
                          left: 0,
                          right: 0,
                          bottom: 10,
                          height: w * 526 / 852,
                          child: RepaintBoundary(
                            child: ShaderMask(
                              blendMode: BlendMode.dstIn,
                              shaderCallback: (r) => const LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: [
                                  Colors.transparent,
                                  Colors.white,
                                  Colors.white,
                                  Colors.transparent,
                                ],
                                stops: [.07, .16, .91, 1],
                              ).createShader(r),
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  if (c.photo != null)
                                    Image.memory(c.photo!, fit: BoxFit.cover)
                                  else
                                    for (final part in [
                                      'base',
                                      'shadow',
                                      'reflection',
                                      'headlights',
                                      'headlight_glow',
                                    ])
                                      AnimatedOpacity(
                                        opacity:
                                            part.startsWith('head') &&
                                                d['lights'] != true
                                            ? 0
                                            : 1,
                                        duration: Duration(
                                          milliseconds:
                                              MediaQuery.disableAnimationsOf(
                                                context,
                                              )
                                              ? 0
                                              : 500,
                                        ),
                                        child: Image.asset(
                                          '$assets$part.webp',
                                          fit: BoxFit.fill,
                                        ),
                                      ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        Positioned(
                          top: 5,
                          left: 18,
                          right: 16,
                          child: Column(
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: InkWell(
                                      onTap: () => sheet(context, [
                                        ListTile(
                                          leading: const Icon(
                                            Icons.check,
                                            color: cyan,
                                          ),
                                          title: Text(d['Название']),
                                          subtitle: Text('2013 • ${d['Цвет']}'),
                                          onTap: () => Navigator.pop(context),
                                        ),
                                        ListTile(
                                          leading: const Icon(
                                            Icons.bluetooth,
                                            color: cyan,
                                          ),
                                          title: const Text(
                                            'Подключить модуль',
                                          ),
                                          onTap: () {
                                            Navigator.pop(context);
                                            connection();
                                          },
                                        ),
                                      ]),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Row(
                                            children: [
                                              label('N O V A   A U T O', 12),
                                              const SizedBox(width: 12),
                                              GestureDetector(
                                                onTap: connection,
                                                child: label(
                                                  c.badge,
                                                  10,
                                                  demo ? muted : cyan,
                                                ),
                                              ),
                                            ],
                                          ),
                                          Row(
                                            children: [
                                              Flexible(
                                                child: label(
                                                  d['Название'],
                                                  30,
                                                  Colors.white,
                                                  FontWeight.w800,
                                                ),
                                              ),
                                              const SizedBox(width: 6),
                                              const Icon(
                                                CupertinoIcons.chevron_down,
                                                size: 16,
                                              ),
                                            ],
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                  IconButton.outlined(
                                    onPressed: () => context.push('/events'),
                                    icon: Badge(
                                      isLabelVisible: (d['logs'] as List).any(
                                        (e) => !e['read'],
                                      ),
                                      child: const Icon(CupertinoIcons.bell),
                                    ),
                                  ),
                                ],
                              ),
                              Row(
                                children: [
                                  Icon(
                                    status == 1
                                        ? CupertinoIcons.lock_open
                                        : CupertinoIcons.lock_fill,
                                    color: color,
                                    size: 17,
                                  ),
                                  const SizedBox(width: 7),
                                  Expanded(
                                    child: Align(
                                      alignment: Alignment.centerLeft,
                                      child: label(
                                        [
                                          'Под охраной',
                                          'Снято с охраны',
                                          'Тревога',
                                          'Статус неизвестен',
                                        ][status],
                                        15,
                                        color,
                                      ),
                                    ),
                                  ),
                                  if (!demo && v.online)
                                    Icon(
                                      c.viaCloud
                                          ? Icons.cloud_done_outlined
                                          : Icons.bluetooth_connected,
                                      size: 16,
                                      color: cyan,
                                    ),
                                  if (demo && v.online)
                                    for (int i = 1; i <= 4; i++)
                                      Container(
                                        margin: const EdgeInsets.only(right: 2),
                                        height: i * 3,
                                        width: 2,
                                        color: i <= d['signal']
                                            ? Colors.white
                                            : Colors.white24,
                                      ),
                                  label(
                                    v.online
                                        ? '  ${d['network']}'
                                        : 'Нет связи',
                                    12,
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        Positioned(
                          bottom: 0,
                          left: 12,
                          right: 12,
                          child: Center(
                            child: AnimatedSwitcher(
                              duration: const Duration(milliseconds: 300),
                              child: v.opened.isEmpty
                                  ? const SizedBox.shrink()
                                  : ActionChip(
                                      visualDensity: VisualDensity.compact,
                                      materialTapTargetSize:
                                          MaterialTapTargetSize.shrinkWrap,
                                      backgroundColor: const Color(0xd5382919),
                                      side: const BorderSide(color: amber),
                                      shape: const StadiumBorder(),
                                      avatar: const Icon(
                                        Icons.sensor_door_outlined,
                                        color: amber,
                                        size: 16,
                                      ),
                                      label: label(
                                        v.opened.length > 1
                                            ? 'Открыто несколько дверей'
                                            : v.opened.first,
                                        12,
                                        amber,
                                      ),
                                      onPressed: () => sheet(context, [
                                        for (final s in v.opened)
                                          ListTile(title: Text(s)),
                                      ]),
                                    ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  SizedBox(
                    height: 46,
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        if (run && v.online && !start && !stop)
                          _RunningIndicator(key: ValueKey(status))
                        else
                          label(
                            !demo && !v.online
                                ? (c.moduleId == null
                                      ? 'Модуль не подключён'
                                      : 'Нет связи с модулем')
                                : !v.online
                                ? 'Нет связи с автомобилем'
                                : start
                                ? (c.pending!.receipt == null
                                      ? 'Отправка команды…'
                                      : 'Запуск двигателя…')
                                : stop
                                ? 'Остановка двигателя…'
                                : run
                                ? '●  Двигатель работает'
                                : err
                                ? 'Не удалось запустить двигатель'
                                : v.engine == Engine.unknown
                                ? (demo
                                      ? 'Состояние неизвестно'
                                      : 'Двигатель • нет данных')
                                : v.engine == Engine.starting ||
                                      v.engine == Engine.sending
                                ? 'Запуск двигателя…'
                                : v.engine == Engine.stopping
                                ? 'Остановка двигателя…'
                                : 'Двигатель выключен',
                            17,
                            !v.online
                                ? muted
                                : start || stop
                                ? amber
                                : run
                                ? green
                                : err
                                ? red
                                : Colors.white,
                            run ? FontWeight.w600 : FontWeight.normal,
                          ),
                        if (!v.online && d['updated'] != null)
                          label(
                            'Последние данные • ${stamp(d['updated'])}',
                            12,
                            muted,
                          )
                        else if (run && v.stopAt != null)
                          Countdown(v)
                        else if (err)
                          label(d['reason'] ?? '', 12, red),
                      ],
                    ),
                  ),
                  if (!demo)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: panel(
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (v.online) ...[
                              Row(
                                children: [
                                  Icon(
                                    c.viaCloud
                                        ? Icons.cloud_done_outlined
                                        : Icons.bluetooth_connected,
                                    color: green,
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      c.moduleId!,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              Text(
                                c.viaCloud
                                    ? 'Сервер  •  ${stamp(d['updated'])}'
                                    : 'Прошивка ${v.firmwareVersion ?? '—'}  •  Пакет № ${d['seq']}',
                                style: const TextStyle(color: muted),
                              ),
                            ] else
                              const Text(
                                'Подключите ESP32 по Bluetooth для получения показаний.',
                                textAlign: TextAlign.center,
                                style: TextStyle(color: muted),
                              ),
                            const SizedBox(height: 8),
                            FilledButton.icon(
                              onPressed: connection,
                              icon: const Icon(Icons.bluetooth),
                              label: Text(
                                v.online
                                    ? 'Управление подключением'
                                    : 'Подключить модуль',
                              ),
                            ),
                          ],
                        ),
                      ),
                    )
                  else
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: [
                        HoldButton(
                          CupertinoIcons.lock,
                          'Поставить на охрану',
                          busy || !available ? null : () => send(Op.arm),
                          busy: c.pending?.action == Op.arm,
                          color: available && status == 0 ? green : null,
                        ),
                        HoldButton(
                          run ? CupertinoIcons.stop : CupertinoIcons.power,
                          run ? 'Остановить' : 'Запустить',
                          busy || !available || run && !canStop
                              ? null
                              : () => send(run ? Op.stop : Op.start),
                          large: true,
                          busy: start || stop,
                          color: !available || run && !canStop
                              ? muted
                              : run
                              ? red
                              : cyan,
                        ),
                        HoldButton(
                          CupertinoIcons.lock_open,
                          'Снять с охраны',
                          busy || !available ? null : () => send(Op.disarm),
                          busy: c.pending?.action == Op.disarm,
                          color: available && status == 1 ? amber : null,
                        ),
                      ],
                    ),
                  const SizedBox(height: 5),
                  label(
                    !demo
                        ? (v.online
                              ? 'Только чтение • команды недоступны'
                              : 'Деморежим доступен в настройках')
                        : !v.online
                        ? 'Команды недоступны'
                        : run && !canStop
                        ? 'Дистанционная остановка недоступна'
                        : run
                        ? 'Удерживайте для остановки'
                        : 'Удерживайте для запуска',
                    13,
                    muted,
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(15, 13, 15, 4),
                    child: TelemetryCard(v),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _RunningIndicator extends StatefulWidget {
  const _RunningIndicator({super.key});
  @override
  State<_RunningIndicator> createState() => _RunningIndicatorState();
}

class _RunningIndicatorState extends State<_RunningIndicator> {
  Timer? timer;
  bool dim = false;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    timer?.cancel();
    dim = false;
    if (!MediaQuery.disableAnimationsOf(context) &&
        TickerMode.valuesOf(context).enabled) {
      timer = Timer.periodic(
        const Duration(milliseconds: 1050),
        (_) => setState(() => dim = !dim),
      );
    }
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(end: dim ? 0.4 : 1.0),
    duration: const Duration(milliseconds: 700),
    builder: (context, a, _) => FittedBox(
      fit: BoxFit.scaleDown,
      child: Text.rich(
        TextSpan(
          children: [
            TextSpan(
              text: '●',
              style: TextStyle(color: green.withValues(alpha: a)),
            ),
            const TextSpan(text: '  Двигатель работает'),
          ],
        ),
        style: const TextStyle(
          fontSize: 17,
          color: green,
          fontWeight: FontWeight.w600,
        ),
      ),
    ),
  );
}

class TelemetryCard extends StatelessWidget {
  final VehicleState v;
  const TelemetryCard(this.v, {super.key});
  @override
  Widget build(BuildContext context) {
    final d = v.data;
    final f = v.fuel(d['tank']);
    final color = f == null
        ? muted
        : f < .15
        ? red
        : f < .30
        ? amber
        : f < .50
        ? Colors.lime
        : cyan;
    final units = Units(d);
    String temp(num? t) => units.temperature(t, signed: true);
    Widget metric(String s, String title, bool bad, [num? degrees]) => Expanded(
      child: Column(
        children: [
          if (degrees == null || MediaQuery.disableAnimationsOf(context))
            label(s, 20, bad ? red : Colors.white, FontWeight.w600)
          else
            TweenAnimationBuilder<double>(
              tween: Tween(end: degrees.toDouble()),
              duration: const Duration(milliseconds: 460),
              curve: Curves.easeOut,
              builder: (_, value, child) => label(
                temp(value),
                20,
                bad ? red : Colors.white,
                FontWeight.w600,
              ),
            ),
          label(title, 13, muted),
        ],
      ),
    );
    return panel(
      Column(
        children: [
          Row(
            children: [
              Icon(Icons.local_gas_station_outlined, color: color),
              const SizedBox(width: 8),
              label('Топливо'),
              const Spacer(),
              label(
                units.fuel(d['fuel'], compact: true),
                17,
                color == red ? red : Colors.white,
                FontWeight.bold,
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: TweenAnimationBuilder<double>(
              tween: Tween(end: f ?? 0.0),
              duration: const Duration(milliseconds: 450),
              builder: (_, value, child) => LinearProgressIndicator(
                value: value,
                minHeight: 7,
                color: color,
                backgroundColor: Colors.white12,
                borderRadius: BorderRadius.circular(6),
              ),
            ),
          ),
          Row(
            children: [
              label('Запас хода', 15, muted),
              const Spacer(),
              label(
                d['range'] == null &&
                        d['fuel'] != null &&
                        d['transport'] == 'demo'
                    ? '≈ ${units.distance(d['fuel'] * 12)}'
                    : units.distance(d['range']),
              ),
            ],
          ),
          const Divider(height: 20),
          IntrinsicHeight(
            child: Row(
              children: [
                metric(
                  temp(d['temp']),
                  'Двигатель',
                  (d['temp'] ?? 0) > 105,
                  d['temp'],
                ),
                const VerticalDivider(),
                metric(temp(d['inside']), 'Салон', false, d['inside']),
                const VerticalDivider(),
                metric(
                  d['volts'] == null ? '—' : '${decimal(d['volts'])} В',
                  'АКБ',
                  (d['volts'] ?? 12) < 11.8,
                ),
              ],
            ),
          ),
          const Divider(height: 20),
          Row(
            children: [
              label('Пробег', 15),
              const Spacer(),
              label(units.distance(d['odo'], grouped: true)),
            ],
          ),
        ],
      ),
    );
  }
}
