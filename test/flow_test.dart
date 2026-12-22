import 'package:auto/main.dart';
import 'package:auto/ui/common.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'Commands require a result, replay and expired commands are rejected',
    (tester) async {
      final c = VehicleStateController();
      final start = c.send(Op.start);
      final cmd = c.pending!;
      expect(await c.send(Op.disarm), isNotNull);
      await tester.pump(const Duration(milliseconds: 310));
      expect(cmd.receipt, isNotNull);
      expect(c.v.running, false);
      await tester.pump(const Duration(milliseconds: 2300));
      expect(await start, isNull);
      expect(cmd.status, Delivery.done);
      expect(c.v.running, true);
      expect(c.v.batteryVoltage, 14.2);
      expect(c.v.headlights, true);
      final end = c.v.stopAt!;
      await c.mock.execute(cmd);
      expect(cmd.status, Delivery.rejected);
      expect(c.v.stopAt, end);
      final old = Command(Op.stop, c.v.vehicleId, DateTime(2020));
      await c.mock.execute(old);
      expect(old.status, Delivery.expired);
      expect(c.v.running, true);
      final stop = c.send(Op.stop);
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump(const Duration(milliseconds: 450));
      expect(await stop, isNull);
      expect(c.v.running, false);
      expect(c.v.headlights, false);
      c.mock.tick(DateTime.now().add(const Duration(minutes: 1)));
      expect(c.v.batteryVoltage, 12.7);
    },
  );
  testWidgets('Navigate to simulator and return to dashboard', (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final c = VehicleStateController();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [provider.overrideWith((_) => c)],
        child: const Nova(),
      ),
    );
    await tester.pumpAndSettle();
    for (final name in [
      'Поездки',
      'Диагностика',
      'Настройки',
      'Симулятор автомобиля',
      'Водительская дверь',
    ]) {
      await tester.tap(find.text(name).last);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }
    expect(find.text(doors.first), findsOneWidget);
    expect(c.v.running, true);
    await tester.tap(find.byIcon(CupertinoIcons.bell));
    await tester.pumpAndSettle();
    expect(find.text('Уведомления'), findsOneWidget);
  });
}
