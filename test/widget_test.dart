import 'dart:convert';
import 'package:auto/ui/common.dart';
import 'package:auto/ui/dashboard.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Fuel, unknown and persisted data', () {
    final c = VehicleStateController();
    expect(c.v.fuel(50), .64);
    expect(VehicleState({}).fuel(50), isNull);
    c.scenario(3);
    expect(VehicleStateController(jsonDecode(jsonEncode(c.d))).v.opened, [
      doors.first,
    ]);
  });
  test('Resume and expiry', () {
    final c = VehicleStateController()..scenario(1);
    final end = c.v.stopAt!;
    expect(c.v.remaining(end.subtract(const Duration(seconds: 71))), 71);
    c.mock.tick(end);
    expect(c.v.running, false);
    expect(c.d['lights'], false);
  });
  test('Safety gates', () {
    final c = VehicleStateController();
    for (final i in [5, 7, 8, 11]) {
      c.scenario(i);
      expect(c.v.block(Op.start), isNotNull);
    }
    c.scenario(11);
    expect(c.v.block(Op.stop), isNotNull);
    c.d.addAll({'gear': 'P', 'speed': 0});
    expect(c.v.block(Op.stop), isNotNull);
  });
  testWidgets('Cancel hold, start once, lose connection', (tester) async {
    final c = VehicleStateController();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [provider.overrideWith((_) => c)],
        child: const MaterialApp(home: Scaffold(body: Dashboard())),
      ),
    );
    await tester.ensureVisible(find.byIcon(CupertinoIcons.power));
    await tester.pumpAndSettle();
    final p = tester.getCenter(
      find.byIcon(CupertinoIcons.power),
      warnIfMissed: true,
    );
    final touch = await tester.startGesture(p);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await touch.up();
    expect(c.pending, isNull);
    final hold = await tester.startGesture(p);
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    await hold.up();
    expect(c.pending?.action, Op.start);
    expect(c.v.running, false);
    await tester.pump(const Duration(milliseconds: 400));
    c.set('online', false);
    await tester.pump(const Duration(seconds: 3));
    expect(c.v.running, false);
  });
  for (final w in [375, 390, 393, 402, 430, 440]) {
    testWidgets('Dashboard $w', (tester) async {
      await tester.binding.setSurfaceSize(Size(w.toDouble(), w * 2.16));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final c = VehicleStateController();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [provider.overrideWith((_) => c)],
          child: const MaterialApp(home: Scaffold(body: Dashboard())),
        ),
      );
      for (int i = 0; i < 13; i++) {
        c.scenario(i);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 600));
        expect(tester.takeException(), isNull);
      }
    });
  }
}
