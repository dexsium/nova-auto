import 'dart:convert';
import 'dart:io';
import 'package:auto/data/ble.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Firmware and Flutter agree on every simulated state', () async {
    final lines = [for (int i = 1; i <= 20; i++) 'scenario $i\nble'];
    final proc = await Process.start(Platform.environment['NOVA_EXE']!, []);
    final out = proc.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .toList();
    proc.stdin.writeln(lines.join('\n'));
    await proc.stdin.close();
    final packets = await out;
    expect(await proc.exitCode, 0);
    expect(packets, hasLength(40));
    for (var i = 1; i <= 20; i++) {
      final v = NovaPacket.decode(utf8.encode(packets[2 * i - 1]));
      expect(v.vehicleId, 'NOVA-DEMO-001');
      expect(v.data['seq'], i);
      if (i == 6) expect(v.driverDoor, true);
      if (i == 12) {
        final wire = jsonDecode(packets[2 * i - 1]);
        expect(wire.containsKey('lat'), false);
        expect(wire.containsKey('lon'), false);
        expect(v.data['fix'], isNot(true));
        expect(v.latitude, closeTo(54.9848, .00001));
        expect(v.longitude, wire['lastLon']);
        expect(v.data['gpsAge'], isNonNegative);
        expect(v.reading<num>('lat').updated, isNotNull);
      }
      if (i == 18) expect(v.cabinTemperature, isNull);
    }
  });
}
