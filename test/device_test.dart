import 'dart:async';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'dart:convert';
import 'package:auto/data/ble.dart';
import 'package:auto/data/session.dart';
import 'package:auto/main.dart';
import 'package:auto/ui/common.dart';
import 'package:auto/ui/controls.dart';
import 'package:flutter_test/flutter_test.dart';

const probe = (address: 'ios-id', name: 'Nova Auto ABC123', rssi: -57);
List<int> packet([Json fields = const {}]) => utf8.encode(
  jsonEncode({
    'v': 1,
    'seq': 1,
    'id': 'nova-abc123456789',
    'firmware': 'probe-1',
    'uptime': 42,
    ...fields,
  }),
);

class FakeRadio implements ModuleRadio {
  final devices = StreamController<Peripheral>(onCancel: () async {});
  final link = StreamController<bool>.broadcast();
  Future<List<int>> Function() reply = () async => packet();
  int stops = 0, opens = 0;
  @override
  Stream<Peripheral> get results => devices.stream;
  @override
  Future<void> start() async {
    devices.add(probe);
  }

  @override
  Future<void> stop() async {
    stops++;
  }

  @override
  Future<void> open(String address) async {
    opens++;
  }

  @override
  Stream<bool> connected(String address) => link.stream;
  @override
  Future<List<int>> read(String address, {required bool first}) => reply();
  @override
  Future<void> close(String address) async {}
}

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));
  test('Only validated sensor data can enter device state', () {
    final v = NovaPacket.decode(
      packet({
        'temp': 0,
        'fuel': 0,
        'engine': 'running',
        'security': 'open',
        'driverDoor': true,
        'pin': true,
        'transport': 'demo',
        'logs': [1],
        'online': false,
      }),
    );
    expect(v.engineTemperature, 0);
    expect(v.fuelLevelLiters, 0);
    expect(v.online, true);
    expect(v.running, true);
    expect(v.security, Security.open);
    expect(v.driverDoor, true);
    expect(v.data['pin'], isNull);
    expect(v.data['logs'], isNull);
    expect(v.data['transport'], 'ble');
    for (final invalid in [
      {'v': 2},
      {'id': '../file'},
      {'seq': 1.5},
      {'temp': 500},
      {'fuel': '32'},
      {'lat': 55},
      {'rpm': -1},
    ]) {
      expect(() => NovaPacket.decode(packet(invalid)), throwsFormatException);
    }
    expect(() => NovaPacket.decode(List.filled(513, 0)), throwsFormatException);
  });
  test(
    'Upgrading an existing demo preserves it without pretending a car is connected',
    () async {
      final old = VehicleStateController()
        ..scenario(3)
        ..set('pin', true);
      final c = VehicleStateController.restore(old.d)..start();
      expect(c.isDemo, false);
      expect(c.d['pin'], true);
      expect(c.v.online, false);
      expect(c.v.security, Security.unknown);
      expect(c.v.engine, Engine.unknown);
      expect(c.v.fuelLevelLiters, isNull);
      expect(c.d['trips'], isEmpty);
      expect(c.d['logs'], isEmpty);
      expect(c.timer, isNull);
      c.scenario(1);
      expect(c.v.running, false);
      await c.switchMode(true);
      expect(c.v.driverDoor, true);
      expect(c.d['trips'], isNotEmpty);
      await c.switchMode(false);
      expect(c.v.driverDoor, isNull);
      expect(c.d['logs'], isEmpty);
      c.dispose();
      old.dispose();
    },
  );
  test('Bound identity, polling, stale frames and command isolation', () async {
    final radio = FakeRadio();
    final c = VehicleStateController.restore(null, radio: radio);
    await c.connect(probe);
    expect(c.v.online, true);
    expect(c.canControl, false);
    expect(c.d['uptime'], 42);
    expect(c.savedAddress, probe.address);
    expect(await c.send(Op.disarm), isNotNull);
    expect(c.pending, isNull);
    expect(c.v.security, Security.unknown);
    radio.reply = () async => packet({'seq': 2, 'volts': 12.1});
    final stopped = Completer<void>();
    c.addListener(() {
      if (c.session.phase == LinkPhase.idle && !stopped.isCompleted) {
        stopped.complete();
      }
    });
    await stopped.future.timeout(const Duration(seconds: 10));
    expect(c.v.batteryVoltage, 12.1);
    expect(c.v.online, false);
    expect(c.session.error, contains('перестали'));
    final restored = VehicleStateController.restore(
      jsonDecode(jsonEncode(c.snapshot())),
      radio: radio,
    );
    expect(restored.v.online, false);
    expect(restored.savedAddress, probe.address);
    await restored.connect((
      address: 'another',
      name: probe.name,
      rssi: probe.rssi,
    ));
    expect(radio.opens, 1);
    radio.reply = () async => packet({'id': 'wrong'});
    await restored.connect(probe);
    expect(restored.session.error, contains('Идентификатор'));
    expect(restored.v.online, false);
    expect(restored.v.batteryVoltage, 12.1);
    await restored.forget();
    expect(restored.moduleId, isNull);
    expect(restored.v.batteryVoltage, isNull);
    c.dispose();
    restored.dispose();
  });
  test(
    'Leaving discovery prevents pairing even while stopping the scan',
    () async {
      final radio = FakeRadio();
      final c = VehicleStateController.restore(null, radio: radio);
      await c.session.scan();
      final connect = c.connect(probe);
      c.session.leaveSearch();
      await connect;
      expect(radio.opens, 0);
      expect(c.session.phase, LinkPhase.idle);
      c.dispose();
    },
  );
  test('Disconnect and cancel discard late data', () async {
    final radio = FakeRadio();
    final c = VehicleStateController.restore(null, radio: radio);
    final pending = Completer<List<int>>();
    radio.reply = () => pending.future;
    final pairing = c.connect(probe);
    await Future<void>.delayed(Duration.zero);
    await c.session.close();
    pending.complete(packet());
    await Future<void>.delayed(Duration.zero);
    await pairing;
    expect(c.moduleId, isNull);
    radio.reply = () async => packet();
    await c.connect(probe);
    radio.link.add(false);
    await Future<void>.delayed(Duration.zero);
    expect(c.v.online, false);
    expect(c.session.phase, LinkPhase.idle);
    expect(c.session.error, contains('потеряна'));
    c.dispose();
  });
  testWidgets(
    'First launch, nearby device, read-only dashboard and empty sensor pages',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final radio = FakeRadio();
      final c = VehicleStateController.restore(null, radio: radio)..start();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [provider.overrideWith((_) => c)],
          child: const Nova(),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Модуль не подключён'), findsOneWidget);
      expect(find.text('32 л'), findsNothing);
      expect(find.byType(HoldButton), findsNothing);
      await tester.tap(find.text('Подключить модуль'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Найти модуль'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(find.text(probe.name));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(c.session.phase, LinkPhase.active);
      expect(radio.stops, 1);
      expect(find.text('Модуль подключён'), findsOneWidget);
      expect(find.textContaining('42 с'), findsOneWidget);
      await tester.tap(find.byType(BackButton));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.textContaining('probe-1'), findsOneWidget);
      expect(find.byType(HoldButton), findsNothing);
      radio.link.add(false);
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();
      expect(c.v.online, false);
      for (final tab in ['Карта', 'Поездки', 'Диагностика', 'Настройки']) {
        await tester.tap(find.text(tab).last);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }
      expect(find.text('Симулятор автомобиля'), findsNothing);
      expect(find.text('Демонстрационный режим'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
