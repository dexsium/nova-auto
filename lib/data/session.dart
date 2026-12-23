import 'dart:async';
import '../domain/vehicle.dart';
import 'ble.dart';

enum LinkPhase { idle, scanning, pairing, active, closing }

class ModuleSession {
  final ModuleRadio radio;
  final void Function(Peripheral, VehicleState) onFrame;
  final void Function() onLost, changed;
  final devices = <String, Peripheral>{};
  LinkPhase phase = LinkPhase.idle;
  String? error;
  StreamSubscription<Peripheral>? _scan;
  StreamSubscription<bool>? _connection;
  Timer? _timer;
  int _epoch = 0;
  BleVehicleTransport? transport;
  bool _disposed = false;
  bool _starting = false;
  bool get busy =>
      phase == LinkPhase.closing || phase == LinkPhase.pairing || _starting;
  ModuleSession(this.radio, this.onFrame, this.onLost, this.changed);

  Future<void> scan() async {
    if (busy || phase != LinkPhase.idle || _disposed) return;
    final epoch = ++_epoch;
    devices.clear();
    error = null;
    phase = LinkPhase.scanning;
    _starting = true;
    changed();
    try {
      _scan = radio.results.listen(
        (p) {
          if (epoch != _epoch) return;
          devices[p.address] = p;
          changed();
        },
        onError: (_) {
          if (epoch == _epoch) {
            unawaited(close(reason: 'Не удалось получить результаты поиска.'));
          }
        },
      );
      await radio.start();
      if (epoch != _epoch) {
        if (phase != LinkPhase.scanning) await radio.stop();
        return;
      }
      _starting = false;
      changed();
      _timer = Timer(const Duration(seconds: 12), () {
        if (epoch == _epoch) {
          unawaited(
            close(
              reason: devices.isEmpty
                  ? 'Модуль не найден. Проверьте питание и прошивку ESP32.'
                  : null,
            ),
          );
        }
      });
    } catch (e) {
      if (epoch == _epoch) {
        await close(
          reason: e is LinkError
              ? e.text
              : 'Поиск недоступен. Проверьте Bluetooth и разрешения.',
        );
      }
    }
  }

  Future<void> connect(Peripheral p, String? expectedId) async {
    if (busy || _disposed || phase == LinkPhase.active) return;
    if (phase == LinkPhase.scanning) {
      final stopped = _epoch + 1;
      await close();
      if (_epoch != stopped) return;
    }
    if (_disposed || phase != LinkPhase.idle) return;
    final epoch = ++_epoch;
    phase = LinkPhase.pairing;
    error = null;
    final client = BleVehicleTransport(radio, p.address, expectedId);
    transport = client;
    changed();
    try {
      await radio.open(p.address);
      if (epoch != _epoch) {
        if (transport?.address != p.address) await radio.close(p.address);
        return;
      }
      _connection = radio
          .connected(p.address)
          .listen(
            (up) {
              if (!up && epoch == _epoch) {
                unawaited(close(reason: 'Связь с модулем потеряна.'));
              }
            },
            onError: (_) {
              if (epoch == _epoch) {
                unawaited(close(reason: 'Ошибка соединения Bluetooth.'));
              }
            },
          );
      await _poll(p, client, epoch);
    } catch (e) {
      if (epoch == _epoch) {
        await close(
          reason: e is LinkError
              ? e.text
              : 'Не удалось подключиться. Приблизьте телефон и повторите поиск.',
        );
      }
    }
  }

  Future<void> _poll(
    Peripheral p,
    BleVehicleTransport client,
    int epoch,
  ) async {
    if (epoch != _epoch) return;
    final VehicleState frame;
    try {
      frame = await client.read().timeout(
        Duration(seconds: phase == LinkPhase.pairing ? 55 : 7),
      );
    } catch (e) {
      if (epoch == _epoch) {
        await close(
          reason: e is LinkError
              ? e.text
              : phase == LinkPhase.pairing
              ? 'Нет ответа. Проверьте код сопряжения и прошивку.'
              : 'Модуль не отвечает. Повторите подключение.',
        );
      }
      return;
    }
    if (epoch != _epoch) return;
    phase = LinkPhase.active;
    onFrame(p, frame);
    if (epoch == _epoch) {
      _timer = Timer(
        const Duration(seconds: 2),
        () => unawaited(_poll(p, client, epoch)),
      );
    }
  }

  // The route may disappear between stopping discovery and starting pairing.
  // Keep a successful connection alive when navigating back to the dashboard.
  void leaveSearch() {
    if (phase == LinkPhase.closing) {
      ++_epoch;
    } else if (phase == LinkPhase.scanning || phase == LinkPhase.pairing) {
      unawaited(close(silent: true));
    }
  }

  Future<void> close({String? reason, bool silent = false}) async {
    if (phase == LinkPhase.closing) return;
    ++_epoch;
    final old = phase;
    phase = LinkPhase.closing;
    _starting = false;
    _timer?.cancel();
    error = reason;
    final client = transport;
    transport = null;
    client?.cancelStatus();
    if (!_disposed && !silent) {
      if (old == LinkPhase.active) {
        onLost();
      } else {
        changed();
      }
    }
    await _scan?.cancel();
    _scan = null;
    await _connection?.cancel();
    _connection = null;
    try {
      if (old == LinkPhase.scanning) {
        await radio.stop().timeout(const Duration(seconds: 4));
      }
      if (client != null) {
        await radio.close(client.address).timeout(const Duration(seconds: 5));
      }
    } catch (_) {
      error ??= 'Проверьте состояние Bluetooth на телефоне.';
    }
    phase = LinkPhase.idle;
    if (!_disposed) changed();
  }

  void dispose() {
    _disposed = true;
    unawaited(close());
  }
}
