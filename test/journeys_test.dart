import 'package:auto/data/cloud.dart';
import 'package:auto/data/ble.dart';
import 'package:auto/domain/journeys.dart';
import 'package:auto/ui/access.dart';
import 'package:auto/ui/common.dart';
import 'package:auto/ui/map.dart';
import 'package:auto/ui/places.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'device_test.dart' show FakeRadio;

Json aTrip(DateTime start) => {
  'trip': 5,
  'start': start.toUtc().toIso8601String(),
  'end': start.add(const Duration(hours: 1)).toUtc().toIso8601String(),
  'km': 40,
  'seconds': 3600,
  'stopped': 900,
  'peak': 80,
  'avg': 40,
  'litres': 3.5,
  'preview': [
    [50, 73],
    [50.12, 73.02],
    [50.12, 73.05],
  ],
};

void main() {
  test('BLE age is relative to the packet and cannot inject new values', () {
    final frame = <String, dynamic>{
      'v': 1,
      'seq': 1,
      'id': 'nova-0123456789ab',
      'volts': 12.6,
      'ages': {
        'volts': [4, 10],
        'bio': [1, 1],
      },
    };
    final sample = NovaPacket.parse(frame);
    expect(
      sample.lastUpdated!
          .difference(sample.reading<num>('volts').updated!)
          .inSeconds,
      4,
    );
    expect(sample.data['metadata']['bio'], isNull);
    frame['ages'] = {
      'volts': [12, 10],
    };
    expect(() => NovaPacket.parse(frame), throwsFormatException);
  });
  test('Date filters use local calendar days and exclude invalid rides', () {
    final start = DateTime(2026, 1, 1);
    final one = aTrip(start), two = aTrip(DateTime(2026, 1, 1, 23, 59));
    final rows = filterTrips(
      [
        one,
        two,
        aTrip(DateTime(2026, 1, 2)),
        {...one, 'km': -1},
        {...one, 'litres': 'bad'},
      ],
      start,
      start,
    );
    expect(rows, [two, one]);
    expect(TripStats(rows).moving, 5400);
    expect(TripStats(rows).km, 80);
    expect(TripStats(rows).cost(60), 420);
    expect(TripStats(rows).cost(0), isNull);
    expect(
      TripStats([
        one,
        {...two, 'litres': null},
      ]).cost(60),
      isNull,
    );
    expect(
      previewPoints({
        'preview': [
          [91, 0],
          ['x', 73],
          [1, 2],
          null,
        ],
      }),
      [const LatLng(1, 2)],
    );
  });
  test('Presentation units never alter raw vehicle values', () {
    final units = Units({'miles': true, 'fahrenheit': true, 'gallons': true});
    expect(units.temperature(-40), '-40 °F');
    expect(units.temperature(0), '32 °F');
    expect(units.distance(1.609344), '1 ми');
    expect(units.speed(80.4672), '50 ми/ч');
    expect(units.fuel(3.785411784), '1,0 гал США');
    expect(Units({}).distance(156284, grouped: true), '156 284 км');
    expect(Units({}).fuel(null), '—');
    expect(Units({}).consumption(100, 8.2), '8,2 л/100 км');
  });
  test('Measurement metadata and zone push categories are scoped', () {
    const id = 'nova-0123456789ab';
    final now = DateTime.utc(2026, 12, 22, 10);
    final measured = now.subtract(const Duration(seconds: 40));
    final frame = cloudFrame(id, {
      'id': id,
      'online': true,
      'telemetry': {
        'schemaVersion': 1,
        'deviceId': id,
        'simulation': false,
        'timestamp': now.toIso8601String(),
        'received': now.millisecondsSinceEpoch ~/ 1000,
        'batteryVoltage': 12.6,
        'metadata': {
          'batteryVoltage': {
            'received': measured.toIso8601String(),
            'ttl': 15,
            'fresh': false,
            'source': 'battery',
          },
          'bio': true,
        },
      },
    }, at: now)!;
    expect(frame.reading<num>('volts').updated?.toUtc(), measured);
    expect(frame.reading<num>('volts').source, 'battery');
    expect(frame.data.containsKey('bio'), isFalse);
    expect(alerts['zone_enter'], 16);
    expect(alerts['zone_exit'], 16);
  });
  testWidgets('Real trip details, no invented GPS or fuel and small display', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final c = VehicleStateController.restore(null, radio: FakeRadio());
    c.d['trips'] = [
      {...aTrip(DateTime.now()), 'litres': null},
    ];
    await tester.pumpWidget(
      ProviderScope(
        overrides: [provider.overrideWith((_) => c)],
        child: const MaterialApp(home: Scaffold(body: Trips())),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Нет полных данных'), findsOneWidget);
    await tester.tap(find.textContaining('Средняя 40'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Недостаточно точек'), findsOneWidget);
    expect(find.text('Запросить адрес у Apple'), findsNWidgets(2));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('Address lookup only happens after explicit tap', (tester) async {
    const ch = MethodChannel('nova/address');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var n = 0;
    messenger.setMockMethodCallHandler(ch, (call) async {
      n++;
      expect(call.method, 'lookup');
      return 'Улица теста';
    });
    addTearDown(() => messenger.setMockMethodCallHandler(ch, null));
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: PlaceLabel(LatLng(50, 73), 'Автомобиль')),
      ),
    );
    await tester.pumpAndSettle();
    expect(n, 0);
    await tester.tap(find.text('Запросить адрес у Apple'));
    await tester.pumpAndSettle();
    expect(n, 1);
    expect(find.text('Улица теста'), findsOneWidget);
  });
  testWidgets('No remote revocation is offered without a server binding', (
    tester,
  ) async {
    final c = VehicleStateController.restore(null, radio: FakeRadio());
    await tester.pumpWidget(
      ProviderScope(
        overrides: [provider.overrideWith((_) => c)],
        child: const MaterialApp(home: AccessPage()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Нет привязки к серверу'), findsOneWidget);
    expect(find.text('Отозвать доступ к серверу'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
