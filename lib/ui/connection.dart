import 'common.dart';
import 'module.dart';
import '../data/session.dart';
import 'package:geolocator/geolocator.dart';

class ConnectionPage extends ConsumerStatefulWidget {
  const ConnectionPage({super.key});
  @override
  ConsumerState<ConnectionPage> createState() => _ConnectionPageState();
}

class _ConnectionPageState extends ConsumerState<ConnectionPage> {
  late final ModuleSession session;
  @override
  void initState() {
    super.initState();
    session = ref.read(provider).session;
  }

  @override
  void dispose() {
    session.leaveSearch();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = ref.watch(provider);
    final phase = session.phase;
    final scanning = phase == LinkPhase.scanning;
    final busy = session.busy || c.pending != null;
    final paired = c.savedAddress;
    final devices = session.devices.values.toList()
      ..sort((a, b) => (b.rssi ?? -120).compareTo(a.rssi ?? -120));
    final live = c.nearby;
    Future<void> search() async {
      if (c.isDemo) await c.switchMode(false);
      if (!mounted || c.isDemo) return;
      await session.scan();
    }

    return Scaffold(
      appBar: AppBar(title: const Text('Подключение')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          children: [
            panel(
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Icon(
                        live ? Icons.bluetooth_connected : Icons.bluetooth,
                        color: live ? green : cyan,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          live
                              ? 'Модуль подключён'
                              : paired == null
                              ? 'Модуль ESP32'
                              : 'Сохранённый модуль',
                          style: const TextStyle(
                            fontWeight: FontWeight.w600,
                            fontSize: 19,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  if (paired != null)
                    Text(c.moduleId!, style: const TextStyle(color: cyan)),
                  if (c.isDemo)
                    const Text(
                      'Сейчас включён симулятор. Поиск переключит приложение в режим устройства.',
                    ),
                  if (!c.isDemo && paired != null) ...[
                    Text('Прошивка  ${c.v.firmwareVersion ?? '—'}'),
                    Text('Последние данные  ${stamp(c.d['updated'])}'),
                    if (c.d['uptime'] != null)
                      Text('Время работы платы  ${c.d['uptime']} с'),
                    if (live)
                      Text(
                        'Пакет № ${c.d['seq']}',
                        style: const TextStyle(color: muted),
                      ),
                  ],
                  if (!live && !c.isDemo)
                    Text(
                      paired == null
                          ? 'Включите плату с прошивкой Nova Auto и положите её рядом с телефоном.'
                          : 'Включите плату и повторите поиск для подключения.',
                    ),
                  const SizedBox(height: 14),
                  if (phase == LinkPhase.idle)
                    FilledButton.icon(
                      onPressed: busy ? null : search,
                      icon: const Icon(Icons.bluetooth_searching),
                      label: Text(
                        paired == null
                            ? 'Найти модуль'
                            : 'Найти сохранённый модуль',
                      ),
                    ),
                  if (scanning ||
                      phase == LinkPhase.pairing ||
                      phase == LinkPhase.closing) ...[
                    const LinearProgressIndicator(),
                    const SizedBox(height: 10),
                    Text(
                      scanning
                          ? 'Поиск поблизости…'
                          : phase == LinkPhase.closing
                          ? 'Отключение…'
                          : 'Проверяем модуль. Если телефон запросит код Bluetooth, введите код с платы.',
                    ),
                  ],
                  if (live || scanning || phase == LinkPhase.pairing)
                    OutlinedButton(
                      onPressed: () => session.close(),
                      child: Text(live ? 'Отключить' : 'Отмена'),
                    ),
                  if (session.error != null) ...[
                    const SizedBox(height: 10),
                    Text(session.error!, style: const TextStyle(color: amber)),
                    TextButton(
                      onPressed: Geolocator.openAppSettings,
                      child: const Text('Разрешения телефона'),
                    ),
                  ],
                ],
              ),
            ),
            if (!live && (phase == LinkPhase.idle || scanning))
              for (final p in devices)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.bluetooth, color: cyan),
                  title: Text(
                    p.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    paired != null && paired != p.address
                        ? 'Другой модуль • сначала удалите привязку'
                        : p.rssi == null
                        ? p.address
                        : '${p.address}\nСигнал ${p.rssi} дБм',
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  enabled: !busy && (paired == null || p.address == paired),
                  onTap: () => c.connect(p),
                ),
            if (paired != null && !c.isDemo)
              ListTile(
                leading: const Icon(Icons.memory, color: cyan),
                title: const Text('Настройки модуля'),
                subtitle: Text(
                  c.simulatedBoard
                      ? 'Стенд · только чтение'
                      : c.viaCloud && c.v.online
                      ? 'Сервер подключён'
                      : 'Сервер, SIM, датчики и прошивка',
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: busy
                    ? null
                    : () => Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => const ModulePage()),
                      ),
              ),
            if (paired != null && !c.isDemo)
              TextButton(
                onPressed: busy
                    ? null
                    : () async {
                        final yes = await showDialog<bool>(
                          context: context,
                          builder: (ctx) => AlertDialog(
                            title: const Text('Забыть модуль?'),
                            content: const Text(
                              'Локальные показания и журнал этого модуля будут удалены. Ключи на телефоне будут удалены. Для повторной привязки потребуется помощь администратора сервера. Системное сопряжение Bluetooth останется.',
                            ),
                            actions: [
                              TextButton(
                                onPressed: () => Navigator.pop(ctx, false),
                                child: const Text('Отмена'),
                              ),
                              TextButton(
                                onPressed: () => Navigator.pop(ctx, true),
                                child: const Text('Забыть'),
                              ),
                            ],
                          ),
                        );
                        if (yes == true && context.mounted) {
                          try {
                            final id = c.moduleId;
                            if (c.d['bio'] == true && !await biometric()) {
                              if (context.mounted) {
                                message(context, 'Биометрия не подтверждена.');
                              }
                              return;
                            }
                            if (!context.mounted || id != c.moduleId) return;
                            await c.forget();
                          } catch (_) {
                            if (context.mounted) {
                              message(
                                context,
                                'Не удалось отключить уведомления или удалить ключи. Проверьте связь с сервером.',
                              );
                            }
                          }
                        }
                      },
                child: const Text(
                  'Забыть модуль',
                  style: TextStyle(color: red),
                ),
              ),
            const SizedBox(height: 12),
            const Text(
              'Первое подключение',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 6),
            const Text(
              '1. Установите прошивку Nova Auto на чистую ESP32-S3 N16R8 по USB–UART. Введите pair в мониторе 115200.\n2. Разрешите Bluetooth и выберите свою плату из списка.\n3. Введите код сопряжения из последовательного монитора USB.',
              style: TextStyle(color: muted, height: 1.55),
            ),
            const SizedBox(height: 12),
            const Text(
              'В настройках модуля можно подключить сервер и задать APN оператора. Для управления охраной и прогревом нужен совместимый модуль с проверенными блокировками.',
            ),
            const SizedBox(height: 18),
            const Divider(),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Демонстрационный режим'),
              subtitle: const Text('Отдельный симулятор без связи с ESP32'),
              value: c.isDemo,
              onChanged: busy ? null : c.switchMode,
            ),
          ],
        ),
      ),
    );
  }
}
