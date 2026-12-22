import '../domain/vehicle.dart';
import 'services.dart';

class MockVehicleTransport implements VehicleTransport {
  final Json d;
  final void Function(int, String) log;
  final void Function() refresh;
  final Set<String> seen = {};
  MockVehicleTransport(this.d, this.log, this.refresh);
  VehicleState get v => VehicleState(d);
  @override
  Future<VehicleState> read() async => v;
  void engine(bool on, {bool driver = false, int? seconds, DateTime? time}) {
    final now = time ?? DateTime.now();
    d.addAll({
      'engine': on ? 3 : 0,
      'source': on ? (driver ? 1 : 0) : 2,
      'lights': on,
      'volts': on ? 14.2 : d['volts'],
      'rpm': on ? 950 : 0,
      'start': on ? now.toIso8601String() : null,
      'end': on && !driver
          ? now
                .add(Duration(seconds: seconds ?? (d['minutes'] ?? 15) * 60))
                .toIso8601String()
          : null,
      'thermal': now.toIso8601String(),
      'cool': !on,
    });
  }

  @override
  Future<void> execute(Command c) async {
    final a = c.action;
    void check() {
      if (!DateTime.now().isBefore(c.expires)) {
        c.status = Delivery.expired;
        throw 'Время ожидания истекло';
      }
      final reason = v.block(a);
      if (reason != null) throw reason;
    }

    try {
      if (!seen.add(c.id) || c.vehicleId != v.vehicleId) {
        throw 'Недопустимая команда';
      }
      check();
      c.status = Delivery.sending;
      refresh();
      await Future<void>.delayed(const Duration(milliseconds: 300));
      check();
      c.receipt = DateTime.now();
      c.status = Delivery.delivered;
      c.status = Delivery.executing;
      refresh();
      await Future<void>.delayed(
        Duration(milliseconds: a == Op.start ? 2200 : 400),
      );
      check();
      switch (a) {
        case Op.arm:
        case Op.disarm:
          d['security'] = a.index;
          log(a.index, events[a.index]);
        case Op.start:
          if (d['fail'] == true) throw 'Сигнализация отклонила команду';
          engine(true);
          log(11, 'Прогрев начат');
        case Op.stop:
          engine(false);
          log(12, 'Прогрев завершён');
        case Op.extend:
          d['end'] = v.stopAt!
              .add(const Duration(minutes: 5))
              .toIso8601String();
        case Op.trunk:
          throw 'Нет поддержки';
        default:
          break;
      }
      c.status = Delivery.done;
    } catch (e) {
      if (c.status != Delivery.expired) c.status = Delivery.rejected;
      c.error = e.toString();
      if (a == Op.start && !v.running) {
        d['engine'] = 6;
        d['reason'] = c.error;
        log(15, c.error!);
      }
    } finally {
      c.result = DateTime.now();
      refresh();
    }
  }

  void tick(DateTime now) {
    if (v.running &&
        v.start == Start.remote &&
        v.remaining(now) == 0 &&
        d['speed'] == 0 &&
        d['gear'] == 'P') {
      engine(false, time: v.stopAt);
      log(12, 'Время прогрева истекло');
    }
    final last = DateTime.tryParse(d['thermal'] ?? '');
    if (last == null || (!v.running && d['cool'] != true)) return;
    final n = now.difference(last).inSeconds ~/ 5;
    if (n < 1) return;
    num move(String key, num target, num rate) {
      final current = d[key] as num;
      return current + (target - current).clamp(-n * rate, n * rate);
    }

    d['temp'] = move('temp', v.running ? 89 : -12, 2);
    d['inside'] = move('inside', v.running ? 22 : -8, 1);
    if (!v.running) {
      d['volts'] = move('volts', 12.7, 0.2);
      d['cool'] = d['temp'] != -12 || d['inside'] != -8 || d['volts'] != 12.7;
    }
    d['thermal'] = now.toIso8601String();
    refresh();
  }
}
