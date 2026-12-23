import 'common.dart';
import '../data/ble.dart';

class AccessPage extends ConsumerStatefulWidget {
  const AccessPage({super.key});
  @override
  ConsumerState<AccessPage> createState() => _AccessState();
}

class _AccessState extends ConsumerState<AccessPage> {
  bool busy = false;
  Future<void> revoke(VehicleStateController c) async {
    final link = c.cloud;
    if (link == null || busy) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Отозвать доступ к серверу?'),
        content: Text(
          'Сервер отключит этот iPhone и модуль ${link.id}. Push прекратятся. История и локальное подключение Bluetooth сохранятся. Для повторной привязки понадобится новый код от администратора.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Отмена'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Отозвать', style: TextStyle(color: red)),
          ),
        ],
      ),
    );
    if (!mounted || ok != true || c.cloud != link) return;
    setState(() => busy = true);
    try {
      if (!await biometric(allowPasscode: c.d['bio'] != true)) {
        throw const LinkError('iPhone не подтвердил действие.');
      }
      if (!mounted || c.cloud != link) return;
      await c.revokeAccess();
      if (mounted) message(context, 'Доступ к серверу отозван.');
    } catch (e) {
      if (mounted) {
        message(
          context,
          e is LinkError
              ? e.text
              : 'Нет подтверждения от сервера. Обновите статус.',
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = ref.watch(provider), s = c.remote?['session'], link = c.cloud;
    String when(dynamic t) => t is int
        ? stamp(DateTime.fromMillisecondsSinceEpoch(t * 1000).toIso8601String())
        : '—';
    return PopScope(
      canPop: !busy,
      child: Scaffold(
        appBar: AppBar(title: const Text('Устройства и доступ')),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(14),
            children: [
              if (busy) const LinearProgressIndicator(),
              panel(
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Владелец', style: TextStyle(color: cyan)),
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.phone_iphone),
                      title: const Text('Этот iPhone'),
                      subtitle: Text(
                        link == null
                            ? 'Нет привязки к серверу'
                            : '${link.host}\nСинхронизация  ${when(c.remote?['serverTime'])}',
                      ),
                    ),
                    if (s != null)
                      Text(
                        s['push'] == true
                            ? 'Push зарегистрированы'
                            : 'Push не зарегистрированы',
                      ),
                    if (c.cloudError != null)
                      Text(c.cloudError!, style: const TextStyle(color: amber)),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              panel(
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Автомобильный модуль',
                      style: TextStyle(color: cyan),
                    ),
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.memory),
                      title: Text(c.moduleId ?? 'Нет подключения'),
                      subtitle: Text(
                        [
                          if (s?['board'] != null) s['board'],
                          if (s?['version'] != null) 'Прошивка ${s['version']}',
                          if (s?['registered'] != null)
                            'Регистрация  ${when(s['registered'])}',
                          c.nearby
                              ? 'Bluetooth подключён'
                              : 'Bluetooth отключён',
                          if (c.remote != null)
                            c.remote!['online'] == true
                                ? 'В сети'
                                : 'Нет свежих данных с сервера',
                        ].join('\n'),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              const Text(
                'Для модуля доступна одна привязка владельца. Отзыв отключает оба серверных ключа.',
                style: TextStyle(color: muted),
              ),
              if (link != null) ...[
                TextButton(
                  onPressed: busy ? null : c.sync,
                  child: const Text('Обновить статус'),
                ),
                OutlinedButton(
                  onPressed: busy ? null : () => revoke(c),
                  child: const Text(
                    'Отозвать доступ к серверу',
                    style: TextStyle(color: red),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
