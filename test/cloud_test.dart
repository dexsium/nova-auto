import 'dart:convert';
import 'package:auto/data/ble.dart';
import 'package:auto/data/cloud.dart';
import 'package:auto/ui/common.dart';
import 'package:auto/ui/module.dart';
import 'package:flutter_test/flutter_test.dart';
import 'device_test.dart' show FakeRadio, probe, packet;

const id = 'nova-abc123456789';
const s3 = 'ESP32-S3-DevKitC-1-N16R8';

class BenchRadio extends FakeRadio implements ModuleMaintenance {
  final writes = <int>[];
  @override
  Future<List<int>> readAttribute(String address, int index) async =>
      utf8.encode(
        jsonEncode(switch (index) {
          2 => {'id': id, 'board': s3, 'firmware': '0.2.0'},
          3 => {
            'tank': 50,
            'offset': 0,
            'shock': 1.1,
            'economy': 1,
            'runningMin': 12.5,
            'threshold': 11.8,
          },
          4 => [
            {'component': 'SYSTEM', 'code': 'boot'},
          ],
          5 => {
            'flash': 16777216,
            'psram': 8388608,
            'boots': 2,
            'heap': 42000,
            'otaSafe': false,
          },
          _ => throw const FormatException(),
        }),
      );
  @override
  Future<void> writeAttribute(
    String address,
    int index,
    List<int> bytes,
  ) async {
    writes.add(index);
  }
}

void main() {
  test('Only bare hostnames and IPs are accepted', () {
    expect(endpoint('192.0.2.1'), '192.0.2.1');
    expect(endpoint('NOVA.example'), 'nova.example');
    for (final s in [
      'https://x.example',
      '@foo.com',
      'a.example/path',
      'host:443',
      'a.b?x',
      'a..b',
      '256.0.0.1',
      'a.example#b',
    ]) {
      expect(() => endpoint(s), throwsA(isA<LinkError>()));
    }
  });
  test(
    'Authenticated sync keeps actual sample time, GPS age and isolation',
    () {
      final now = DateTime.utc(2026, 12, 22, 10);
      final t = <String, dynamic>{
        'deviceId': id,
        'hardwareVersion': s3,
        'schemaVersion': 1,
        'simulation': false,
        'timestamp': now.toIso8601String(),
        'received': now.millisecondsSinceEpoch ~/ 1000,
        'batteryVoltage': 12.7,
        'gpsFix': true,
        'latitude': 54,
        'longitude': 73,
        'lastFixAge': 21,
        'pin': true,
        'notify': true,
        'logs': ['xyz'],
      };
      final data = <String, dynamic>{'id': id, 'telemetry': t, 'online': true};
      final sample = cloudFrame(id, data, at: now)!;
      expect(sample.online, isTrue);
      expect(sample.batteryVoltage, 12.7);
      expect(
        sample.reading<num>('lat').updated!.toUtc(),
        now.subtract(const Duration(seconds: 21)),
      );
      for (final field in ['pin', 'notify', 'logs']) {
        expect(sample.data.containsKey(field), isFalse);
      }
      expect(
        cloudFrame(id, data, at: now.add(const Duration(seconds: 116)))!.online,
        isFalse,
      );
      expect(
        () => cloudFrame('nova-123456abcdef', data, at: now),
        throwsFormatException,
      );
      t['simulation'] = true;
      expect(() => cloudFrame(id, data, at: now), throwsFormatException);
    },
  );
  test('Simulated hardware cannot write or impersonate a vehicle', () async {
    final radio = BenchRadio()
      ..reply = () async => packet({'simulation': true});
    final c = VehicleStateController.restore(null, radio: radio);
    await c.connect(probe);
    expect(c.badge, 'СТЕНД');
    expect(c.canControl, isFalse);
    await expectLater(c.writeAttribute(6, [7]), throwsA(isA<LinkError>()));
    expect(radio.writes, isEmpty);
    c.dispose();
  });
  testWidgets('S3 board settings read measured memory and leave OTA locked', (
    tester,
  ) async {
    final radio = BenchRadio()
      ..reply = () async => packet({'simulation': false, 'firmware': '0.2.0'});
    final c = VehicleStateController.restore(null, radio: radio);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [provider.overrideWith((_) => c)],
        child: const MaterialApp(home: ModulePage()),
      ),
    );
    await c.connect(probe);
    await tester.pump();
    await tester.tap(find.byIcon(Icons.refresh));
    await tester.pumpAndSettle();
    expect(find.text(s3), findsOneWidget);
    expect(find.textContaining('PSRAM  8 МБ'), findsOneWidget);
    expect(radio.writes, isEmpty);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
