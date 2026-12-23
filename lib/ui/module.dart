import 'dart:convert';
import 'package:flutter/services.dart';
import '../data/ble.dart';
import 'common.dart';
import 'history.dart';

class ModulePage extends ConsumerStatefulWidget {
  const ModulePage({super.key});
  @override
  ConsumerState<ModulePage> createState() => _ModulePageState();
}

class _ModulePageState extends ConsumerState<ModulePage> {
  final host = TextEditingController(),
      code = TextEditingController(),
      apn = TextEditingController();
  static const ranges = <String, (String, double, double)>{
    'tank': ('Объём бака, л', 1, 150),
    'offset': ('Поправка температуры, °C', -15, 15),
    'threshold': ('Предупреждение АКБ, В', 9, 14.9),
    'runningMin': ('Порог напряжения работы, В', 10, 15.9),
    'shock': ('Порог удара, g', .3, 5),
  };
  final fields = {for (final key in ranges.keys) key: TextEditingController()};
  Json? info, health;
  List logs = [];
  int economy = 1;
  bool busy = false;
  String? feedback;
  double? progress;
  @override
  void initState() {
    super.initState();
    final c = ref.read(provider);
    host.text = c.cloud?.host ?? '';
    if (c.nearby) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) run(() => read(c));
      });
    }
  }

  @override
  void dispose() {
    for (final f in [host, code, apn, ...fields.values]) {
      f.dispose();
    }
    super.dispose();
  }

  Future<void> run(Future<void> Function() work, [String? done]) async {
    if (busy) return;
    setState(() {
      busy = true;
      feedback = null;
    });
    try {
      final c = ref.read(provider), id = ref.read(provider).moduleId;
      if (done != null && c.d['bio'] == true) {
        if (!await biometric()) {
          throw const LinkError('Биометрия не подтверждена.');
        }
        if (!mounted || c.moduleId != id || c.isDemo) return;
      }
      await work();
      feedback = done;
    } catch (e) {
      feedback = e is LinkError
          ? e.text
          : 'Нет подтверждения. Проверьте связь, версию прошивки и настройки.';
    } finally {
      if (mounted) {
        setState(() {
          busy = false;
          progress = null;
        });
        if (feedback != null) message(context, feedback!);
      }
    }
  }

  Future<void> read(VehicleStateController c) async {
    Future<dynamic> get(int n) async =>
        jsonDecode(utf8.decode(await c.readAttribute(n)));
    final a = await get(2) as Json;
    if (a['id'] != c.moduleId) {
      throw const LinkError('ID платы не совпадает с сохранённым.');
    }
    final b = await get(3) as Json;
    final list = await get(4) as List;
    final h = await get(5) as Json;
    if (!mounted) return;
    info = a;
    logs = list;
    health = h;
    economy = b['economy'];
    for (final e in fields.entries) {
      e.value.text = (b[e.key] as num).toStringAsFixed(2);
    }
  }

  Future<void> save(VehicleStateController c) async {
    final data = <String, dynamic>{'economy': economy};
    for (final e in ranges.entries) {
      final v = double.tryParse(fields[e.key]!.text.replaceAll(',', '.'));
      if (v == null || !v.isFinite || v < e.value.$2 || v > e.value.$3) {
        throw LinkError('${e.value.$1} · от ${e.value.$2} до ${e.value.$3}');
      }
      data[e.key] = v;
    }
    await c.writeAttribute(3, utf8.encode(jsonEncode(data)));
    await read(c);
    c.set('tank', data['tank']);
  }

  Widget section(String name, List<Widget> children) => Padding(
    padding: const EdgeInsets.only(bottom: 14),
    child: panel(
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            name,
            style: const TextStyle(
              color: cyan,
              fontSize: 18,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 10),
          ...children,
        ],
      ),
    ),
  );
  Widget field(
    TextEditingController controller,
    String title, {
    bool secret = false,
    bool number = false,
  }) => TextField(
    controller: controller,
    enabled: !busy,
    obscureText: secret,
    autocorrect: false,
    enableSuggestions: false,
    keyboardType: number
        ? const TextInputType.numberWithOptions(signed: true, decimal: true)
        : TextInputType.text,
    decoration: InputDecoration(labelText: title),
  );
  @override
  Widget build(BuildContext context) {
    final c = ref.watch(provider);
    final local = c.nearby;
    final link = c.cloud;
    final data = c.remote;
    final h = local ? health : data?['health'];
    final canWrite = local && !busy && !c.simulatedBoard;
    final ready =
        canWrite && health?['otaSafe'] == true && info != null && link != null;
    String memory(dynamic bytes) =>
        bytes is int ? '${bytes ~/ 1048576} МБ' : '—';
    return PopScope(
      canPop: !busy,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Модуль Nova Auto'),
          actions: [
            IconButton(
              onPressed: busy
                  ? null
                  : () => run(() async {
                      if (local) await read(c);
                      await c.sync();
                    }),
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(14),
            children: [
              if (busy) LinearProgressIndicator(value: progress),
              if (feedback != null)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Text(feedback!),
                ),
              section(
                info?['board'] ??
                    data?['telemetry']?['hardwareVersion'] ??
                    'Плата',
                [
                  SelectableText(c.moduleId ?? '—'),
                  Text('Прошивка  ${c.v.firmwareVersion ?? '—'}'),
                  if (h != null) ...[
                    Text(
                      'Flash  ${memory(h['flash'])}     PSRAM  ${memory(h['psram'])}',
                    ),
                    Text(
                      'Сеть  ${h['ip'] == true ? 'есть IP' : 'нет IP'}   •   MQTT  ${h['mqtt'] == true ? 'подключён' : 'нет связи'}',
                    ),
                    Text(
                      'Загрузок  ${h['boots']}   •   Свободно  ${h['heap']} Б',
                    ),
                    Text(
                      'Хранилище  ${h['storageMounted'] == true ? 'доступно' : 'нет связи'}',
                    ),
                    if (h['hdop'] != null) Text('GPS HDOP  ${h['hdop']}'),
                    if (h['signalDbm'] != null)
                      Text('Сигнал  ${h['signalDbm']} дБм'),
                  ],
                  if (!local)
                    const Text(
                      'Для настройки подойдите к плате и подключитесь по Bluetooth.',
                      style: TextStyle(color: muted),
                    ),
                  if (c.simulatedBoard)
                    const Text(
                      'Стендовая прошивка. Доступно только чтение.',
                      style: TextStyle(color: amber),
                    ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Переподключать Bluetooth'),
                    value: c.reconnect,
                    onChanged: busy ? null : c.autoConnect,
                  ),
                  if (local)
                    OutlinedButton(
                      onPressed: busy ? null : () => run(() => read(c)),
                      child: const Text('Прочитать с платы'),
                    ),
                ],
              ),
              OutlinedButton.icon(
                icon: const Icon(Icons.sync),
                onPressed: busy || (!local && link == null)
                    ? null
                    : () => run(
                        c.refreshStatus,
                        'Получено подтверждение от модуля.',
                      ),
                label: Text(
                  'Запросить статус • ${local
                      ? 'Bluetooth'
                      : link != null
                      ? 'Сервер'
                      : 'Нет связи'}',
                ),
              ),
              const HistoryLink(),
              if (!c.simulatedBoard) ...[
                section('Сервер и связь', [
                  if (link == null) ...[
                    const Text(
                      'Сначала привяжите плату по Bluetooth. Введите адрес своего сервера и одноразовый код привязки.',
                      style: TextStyle(color: muted),
                    ),
                    field(host, 'IPv4 или домен'),
                    field(code, 'Код привязки', secret: true),
                    FilledButton(
                      onPressed: canWrite
                          ? () => run(() async {
                              await c.activate(
                                host.text,
                                code.text.trim().toLowerCase(),
                              );
                              code.clear();
                            }, 'Настройки переданы. Перезапустите плату.')
                          : null,
                      child: const Text('Привязать сервер'),
                    ),
                  ] else ...[
                    Text(link.host),
                    Text(
                      data == null
                          ? 'Нет данных сервера'
                          : data['registered'] != true
                          ? 'Ожидаем регистрацию платы'
                          : data['online'] == true
                          ? 'Модуль в сети'
                          : 'Последний пакет устарел или модуль отключён',
                    ),
                    if (c.cloudError != null)
                      Text(c.cloudError!, style: const TextStyle(color: amber)),
                    if (data?['command'] != null)
                      Text('Последний запрос  ${data!['command']['status']}'),
                    OutlinedButton(
                      onPressed: canWrite
                          ? () => run(
                              () => link.provision(c.writeAttribute),
                              'Настройки повторно переданы. Перезапустите плату.',
                            )
                          : null,
                      child: const Text('Передать настройки на плату'),
                    ),

                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Push на этом iPhone'),
                      subtitle: Text(
                        data?['pushAvailable'] == true
                            ? 'События с сервера через APNs'
                            : 'APNs на сервере пока недоступен',
                      ),
                      value: c.pushEnabled,
                      onChanged:
                          busy ||
                              (!c.pushEnabled && data?['pushAvailable'] != true)
                          ? null
                          : (on) => run(
                              () => c.setPush(on),
                              on ? 'Push включены' : 'Push отключены',
                            ),
                    ),
                  ],
                  field(apn, 'APN оператора SIM-карты'),
                  OutlinedButton(
                    onPressed: canWrite
                        ? () => run(() async {
                            final name = apn.text.trim();
                            if (!RegExp(
                              r'^[A-Za-z0-9._-]{1,60}$',
                            ).hasMatch(name)) {
                              throw const LinkError(
                                'Проверьте APN у оператора.',
                              );
                            }
                            await c.writeAttribute(
                              3,
                              utf8.encode(jsonEncode({'apn': name})),
                            );
                            apn.clear();
                          }, 'APN сохранён. Перезапустите плату.')
                        : null,
                    child: const Text('Сохранить APN'),
                  ),
                ]),
                if (local && info != null)
                  section('Датчики и питание', [
                    for (final e in ranges.entries)
                      field(fields[e.key]!, e.value.$1, number: true),
                    DropdownButton<int>(
                      value: economy,
                      isExpanded: true,
                      items: [
                        for (final (i, name) in [
                          'Частая связь',
                          'Баланс',
                          'Экономия',
                        ].indexed)
                          DropdownMenuItem(value: i, child: Text(name)),
                      ],
                      onChanged: canWrite
                          ? (n) => setState(() => economy = n!)
                          : null,
                    ),
                    FilledButton(
                      onPressed: canWrite
                          ? () => run(
                              () => save(c),
                              'Параметры записаны и прочитаны с платы.',
                            )
                          : null,
                      child: const Text('Записать в модуль'),
                    ),
                  ]),
                section('Обновление прошивки', [
                  Text(
                    ready
                        ? 'Доступна проверка подписанного образа.'
                        : 'Требуются сервер, Bluetooth и подтверждение от платы, что автомобиль припаркован, двигатель выключен и питание достаточно.',
                  ),
                  if (progress != null)
                    LinearProgressIndicator(value: progress),
                  OutlinedButton(
                    onPressed: ready
                        ? () => run(
                            () => link.transfer(
                              info!['board'],
                              info!['firmware'],
                              c.writeAttribute,
                              (v) {
                                if (mounted) setState(() => progress = v);
                              },
                            ),
                            'Образ проверен и записан. Перезапустите модуль.',
                          )
                        : null,
                    child: const Text('Передать по Bluetooth'),
                  ),
                  OutlinedButton(
                    onPressed: ready && h?['ip'] == true
                        ? () => run(
                            () => c.writeAttribute(6, [7]),
                            'Плата начала проверку обновления через модем. Проверьте журнал.',
                          )
                        : null,
                    child: const Text('Проверить через модем'),
                  ),
                ]),
              ],
              if (h != null)
                section('Диагностика', [
                  for (final e in logs.whereType<Json>())
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text("${e['component']} · ${e['code']}"),
                      subtitle: Text(
                        e['timestamp'] ?? 'Время не синхронизировано',
                      ),
                    ),
                  TextButton(
                    onPressed: () => run(
                      () => Clipboard.setData(
                        ClipboardData(
                          text: const JsonEncoder.withIndent('  ').convert({
                            'firmware': c.v.firmwareVersion,
                            'health': h,
                            'events': logs,
                          }),
                        ),
                      ),
                      'Диагностика скопирована без ключей и координат.',
                    ),
                    child: const Text('Скопировать отчёт'),
                  ),
                ]),
            ],
          ),
        ),
      ),
    );
  }
}
