import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:auto/main.dart';
import 'package:auto/ui/common.dart';
import 'package:auto/data/ble.dart';
import 'package:auto/data/cloud.dart';
import 'package:auto/data/services.dart';
import 'package:auto/domain/diagnostics.dart';
import 'device_test.dart' show FakeRadio, probe, packet;

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));
  test(
    'SQLite v1 migration preserves old state, groups isolated measurements and reopens after interruption',
    () async {
      final dir = await Directory.systemTemp.createTemp('nova-test');
      addTearDown(() => dir.delete(recursive: true));
      final r = await Process.run(Platform.isWindows ? 'python' : 'python3', [
        '-c',
        r"""
import sqlite3,sys
path,create,insert,query=sys.argv[1:]
db=sqlite3.connect(path)
db.execute('CREATE TABLE demo(id INTEGER PRIMARY KEY,body TEXT)')
db.execute("INSERT INTO demo VALUES(1,'saved')")
db.execute(create)
for unit,slot,v in [('a',300,10),('a',300,14),('b',300,50),('a',600,12)]:
 db.execute(insert,(unit,slot,v,v,v))
db.commit()
db.execute("UPDATE demo SET body='uncommitted'")
db.close()
db=sqlite3.connect(path)
assert db.execute('SELECT body FROM demo').fetchone()==('saved',)
assert db.execute(query,(300,300,'a',300)).fetchall()==[(300,10,14,12,2),(600,12,12,12,1)]
assert db.execute(query,(1800,1800,'a',300)).fetchall()==[(0,10,14,12,3)]
assert db.execute(query,(300,300,'a',600)).fetchall()==[(600,12,12,12,1)]
db.close()
""",
        '${dir.path}/test.db',
        VehicleRepository.createVoltage,
        VehicleRepository.insertVoltage,
        VehicleRepository.queryVoltage,
      ]);
      expect(r.exitCode, 0, reason: r.stderr.toString());
    },
  );
  test('Unknown DTC is not a clearance and real flags do not invent codes', () {
    final d = <String, dynamic>{
      'online': true,
      'updated': '2026-01-02T10:00:00',
      'codes': ['P0300'],
    };
    trackFaults(d, demo: false);
    trackFaults(d, demo: false);
    d.remove('codes');
    trackFaults(d, demo: false);
    expect(d['faultHistory'], hasLength(1));
    expect(d['faultHistory'][0]['end'], isNull);
    d['updated'] = '2026-01-02T12:00:00';
    d['codes'] = [];
    trackFaults(d, demo: false);
    expect(d['faultHistory'][0]['end'], d['updated']);
    d['fault'] = true;
    expect(VehicleState(d).diagnosticErrors, ['ENGINE']);
    expect(parseCodes('bad'), isNull);
  });
  test(
    'Last GPS fix is stale, retains original timestamp and never crosses vehicle boundaries',
    () {
      final first = NovaPacket.decode(
        packet({'fix': true, 'lat': 53, 'lon': 74}),
      ).data;
      final lost = NovaPacket.decode(packet({'fix': false})).data;
      preserveLocation(first, lost);
      expect(lost['lat'], 53);
      expect(lost['metadata']['lat']['fresh'], false);
      expect(lost['metadata']['lat']['updated'], first['updated']);
      final other = NovaPacket.decode(packet({'id': 'another'})).data;
      preserveLocation(lost, other);
      expect(other['lat'], isNull);
      final cold = NovaPacket.decode(
        packet({
          'fix': false,
          'lastLat': 54,
          'lastLon': 72,
          'gpsAge': 234,
          'dtc': 'P0700',
          'load': 36,
          'throttle': 14,
          'rate': 1.2,
        }),
      );
      expect(cold.data['lat'], 54);
      expect(cold.diagnosticErrors, ['P0700']);
      expect(cold.data['fix'], false);
    },
  );
  test('Export excludes free text, credentials, location and identity', () {
    final c = VehicleStateController();
    addTearDown(c.dispose);
    c.log(9, 'private');
    c.d['pin'] = 'private';
    c.d['Название'] = 'private';
    final report = diagnosticReport(c.d);
    expect(report, isNot(contains('private')));
    expect(report, isNot(contains('54.9848')));
    expect(jsonDecode(report)['events'][0]['category'], events[9]);
  });
  test(
    'Demo scheduler is opt-in and deduplicates selected weekdays and daily quotas',
    () {
      final c = VehicleStateController();
      addTearDown(c.dispose);
      final monday = DateTime(2026, 1, 5, 7, 30);
      c.d.addAll({'schedule': true, 'Пн': true, 'timeMinutes': 450});
      c.mock.tick(monday);
      expect(c.v.running, false);
      c.d['automationEnabled'] = true;
      c.mock.tick(monday.subtract(const Duration(minutes: 1)));
      expect(c.v.running, false);
      c.mock.tick(monday);
      expect(c.v.running, true);
      c.mock.tick(monday.add(const Duration(minutes: 16)));
      expect(c.v.running, false);
      c.d.addAll({'byTemperature': true, 'threshold': 0, 'temp': -15});
      c.mock.tick(monday.add(const Duration(hours: 2)));
      expect(c.v.running, false);
      c.mock.tick(monday.add(const Duration(days: 1)));
      expect(c.v.running, true);
    },
  );
  test(
    'Temperature, hood, background, engine source and interval limit simulated starts',
    () {
      final c = VehicleStateController();
      addTearDown(c.dispose);
      final t = DateTime(2026, 1, 5, 8);
      c.d.addAll({
        'automationEnabled': true,
        'byTemperature': true,
        'threshold': -10,
        'limit': 3,
        doors[5]: true,
      });
      c.mock.tick(t);
      expect(c.v.running, false);
      c.d[doors[5]] = false;
      c.mock.tick(t.add(const Duration(minutes: 1)), allowAutomatic: false);
      expect(c.v.running, false);
      c.mock.tick(t.add(const Duration(minutes: 2)));
      expect(c.v.running, true);
      c.mock.engine(false, time: t.add(const Duration(minutes: 3)));
      c.mock.tick(t.add(const Duration(minutes: 45)));
      expect(c.v.running, false);
      c.mock.engine(true, driver: true, time: t);
      c.mock.tick(t.add(const Duration(hours: 2)));
      expect(c.v.start, Start.driver);
    },
  );
  test(
    'Channel choice is deterministic and unavailable channels stay unavailable',
    () {
      final c = VehicleStateController();
      addTearDown(c.dispose);
      final ble = BleVehicleTransport(FakeRadio(), 'id', null);
      expect(
        ConnectionManager.select(ble: ble, cloud: c.mock)?.transport,
        same(ble),
      );
      expect(ConnectionManager.select(cloud: c.mock)?.transport, same(c.mock));
      expect(ConnectionManager.select(), isNull);
      expect(alerts['armed'], 0);
      expect(alerts['engine_stop'], 12);
      expect(alerts['low_fuel'], 10);
    },
  );
  testWidgets(
    'Bound status waits for a new BLE sequence, survives restore offline and never drives the vehicle',
    (t) async {
      final r = FakeRadio();
      int seq = 0;
      r.reply = () async => packet({
        'seq': ++seq,
        'volts': 12.1,
        'fix': true,
        'lat': 54,
        'lon': 70,
      });
      final c = VehicleStateController.restore(null, radio: r);
      await c.connect(probe);
      expect(c.nearby, true);
      final result = c.refreshStatus();
      expect(c.pending, isNotNull);
      await t.pump(const Duration(seconds: 2));
      await result;
      expect(c.d['localCommands'][0]['status'], 'done');
      expect(await c.send(Op.start), isNotNull);
      final restored = VehicleStateController.restore(
        jsonDecode(jsonEncode(c.snapshot())),
      );
      expect(restored.v.online, false);
      expect(restored.d['lat'], 54);
      expect(restored.isDemo, false);
      c.dispose();
      restored.dispose();
      await t.pump();
    },
  );
  testWidgets(
    'PIN survives cold start, wrong entry and returning from background',
    (t) async {
      FlutterSecureStorage.setMockInitialValues({'pin': '1357'});
      final c = VehicleStateController()..set('pin', true);
      await t.pumpWidget(
        ProviderScope(
          overrides: [provider.overrideWith((_) => c)],
          child: const Nova(),
        ),
      );
      await t.pumpAndSettle();
      Future<void> unlock(String value) async {
        await t.enterText(find.byType(TextField), value);
        await t.testTextInput.receiveAction(TextInputAction.done);
        await t.pumpAndSettle();
      }

      await unlock('2468');
      expect(find.text('PIN • Nova Auto'), findsOneWidget);
      await unlock('1357');
      expect(find.text('PIN • Nova Auto'), findsNothing);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await t.pumpAndSettle();
      expect(find.text('PIN • Nova Auto'), findsOneWidget);
    },
  );
  testWidgets(
    'Photo selection, cancellation and reset use a separate native channel',
    (t) async {
      final c = VehicleStateController();
      addTearDown(c.dispose);
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        VehicleStateController.files,
        (call) async => switch (call.method) {
          'read' => Uint8List.fromList([1, 2]),
          'remove' => true,
          _ => null,
        },
      );
      await c.changePhoto('read');
      await c.changePhoto('pick');
      expect(c.photo, [1, 2]);
      await c.changePhoto('remove');
      expect(c.photo, isNull);
    },
  );
}
