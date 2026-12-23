import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:go_router/go_router.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'ui/common.dart';
import 'ui/dashboard.dart';
import 'ui/map.dart';
import 'ui/settings.dart';
import 'ui/events.dart';
import 'ui/connection.dart';
import 'data/services.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final store = await VehicleRepository.open();
  final notifications = NotificationService();
  await notifications.init();
  final controller = VehicleStateController.restore(
    await store.load(),
    repository: store,
    notifications: notifications,
  )..start();
  try {
    await controller.changePhoto('read');
  } catch (_) {
    /* Optional local image. */
  }
  runApp(
    ProviderScope(
      overrides: [provider.overrideWith((_) => controller)],
      child: const Nova(),
    ),
  );
}

final router = GoRouter(
  routes: [
    GoRoute(path: '/', builder: (_, s) => const Garage()),
    GoRoute(path: '/events', builder: (_, s) => const EventsPage()),
    GoRoute(path: '/connect', builder: (_, s) => const ConnectionPage()),
    GoRoute(path: '/sim', builder: (_, s) => const Settings(simulator: true)),
  ],
);

class Nova extends ConsumerStatefulWidget {
  const Nova({super.key});
  @override
  ConsumerState<Nova> createState() => _NovaState();
}

class _NovaState extends ConsumerState<Nova> with WidgetsBindingObserver {
  late bool locked = ref.read(provider).d['pin'] == true;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final c = ref.read(provider);
    c.foreground = state == AppLifecycleState.resumed;
    if (state == AppLifecycleState.paused && c.d['pin'] == true) {
      setState(() => locked = true);
    }
    if (state == AppLifecycleState.resumed) c.resume();
  }

  @override
  Widget build(BuildContext context) => MaterialApp.router(
    routerConfig: router,
    debugShowCheckedModeBanner: false,
    locale: const Locale('ru'),
    supportedLocales: const [Locale('ru')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    theme: ThemeData(
      brightness: Brightness.dark,
      colorScheme: ColorScheme.fromSeed(
        seedColor: cyan,
        brightness: Brightness.dark,
        primary: cyan,
        surface: const Color(0xff111c25),
      ),
      scaffoldBackgroundColor: bg,
      dividerColor: Colors.white24,
    ),
    builder: (context, child) => Stack(
      fit: StackFit.expand,
      children: [
        Offstage(offstage: locked, child: child),
        if (locked)
          Overlay.wrap(
            child: Scaffold(
              body: Center(
                child: Padding(
                  padding: const EdgeInsets.all(40),
                  child: TextField(
                    obscureText: true,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'PIN • Nova Auto',
                    ),
                    onSubmitted: (value) async {
                      if (await secure.read(key: 'pin') == value && mounted) {
                        setState(() => locked = false);
                      }
                    },
                  ),
                ),
              ),
            ),
          ),
      ],
    ),
  );
}

class Garage extends ConsumerStatefulWidget {
  const Garage({super.key});
  @override
  ConsumerState<Garage> createState() => _GarageState();
}

class _GarageState extends ConsumerState<Garage>
    with SingleTickerProviderStateMixin {
  late final transition = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
    value: 1,
  );
  @override
  void dispose() {
    transition.dispose();
    super.dispose();
  }

  int get tab => ref.watch(tabIndexProvider);
  final seen = {0};
  static const names = ['Авто', 'Карта', 'Поездки', 'Диагностика', 'Настройки'];
  static const paths = [
    'M3 11L6 5H18L21 11M3 11H21Q23 11 23 14V20H20V18H4V20H1V14Q1 11 3 11Z',
    'M12 22Q4 14 4 9A8 8 0 1 1 20 9Q20 14 12 22ZM15 9A3 3 0 1 1 9 9A3 3 0 1 1 15 9',
    'M7 18A3 3 0 1 1 1 18A3 3 0 1 1 7 18M6 15L9 9L17 13L20 7M23 4A3 3 0 1 1 17 4A3 3 0 1 1 23 4',
    'M1 12H7L11 2L15 22L18 12H23',
  ];
  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Column(
        children: [
          if (tab > 0)
            Padding(
              padding: const EdgeInsets.all(14),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      names[tab],
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 25,
                      ),
                    ),
                  ),
                  label(ref.watch(provider.select((c) => c.badge)), 11, cyan),
                ],
              ),
            ),
          Expanded(
            child: FadeTransition(
              opacity: transition.drive(Tween<double>(begin: .55, end: 1)),
              child: SlideTransition(
                position: transition.drive(
                  Tween<Offset>(
                    begin: const Offset(0, .018),
                    end: Offset.zero,
                  ).chain(CurveTween(curve: Curves.easeOut)),
                ),
                child: IndexedStack(
                  index: tab,
                  children: [
                    for (final (i, page) in const <Widget>[
                      Dashboard(),
                      CarMap(),
                      Trips(),
                      Diagnostics(),
                      Settings(),
                    ].indexed)
                      TickerMode(
                        enabled: i == tab,
                        child: seen.contains(i) ? page : const SizedBox(),
                      ),
                  ],
                ),
              ),
            ),
          ),
          SizedBox(
            height: 62,
            child: Row(
              children: [
                for (final (i, s) in names.indexed)
                  Expanded(
                    flex: i == 3 ? 13 : 10,
                    child: InkWell(
                      onTap: () => setState(() {
                        if (i != ref.read(tabIndexProvider) &&
                            !MediaQuery.disableAnimationsOf(context)) {
                          transition.forward(from: 0);
                        }
                        seen.add(i);
                        ref.read(tabIndexProvider.notifier).state = i;
                      }),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          if (i == 4)
                            Icon(
                              CupertinoIcons.gear_alt,
                              size: 24,
                              color: tab == i ? cyan : Colors.white,
                            )
                          else
                            SvgPicture.string(
                              '<svg viewBox="0 0 24 24" xmlns="http://www.w3.org/2000/svg"><path d="${paths[i]}" stroke="${tab == i ? '#62f2f2' : 'white'}" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.7" fill="none"/></svg>',
                              height: 22,
                              width: 24,
                            ),
                          const SizedBox(height: 4),
                          label(s, 11, tab == i ? cyan : Colors.white),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}
