import 'package:auto/ui/common.dart';
import 'package:auto/ui/controls.dart';
import 'package:auto/ui/dashboard.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const down = 'HapticFeedbackType.selectionClick';
  const complete = 'HapticFeedbackType.mediumImpact';

  for (final (action, icon, initial, target) in [
    (Op.arm, CupertinoIcons.lock, Security.open, Security.armed),
    (Op.disarm, CupertinoIcons.lock_open, Security.armed, Security.open),
  ]) {
    testWidgets('$action requires one full hold and gives haptic feedback', (
      tester,
    ) async {
      final feedback = <String>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'HapticFeedback.vibrate') {
          feedback.add(call.arguments as String);
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );

      final c = VehicleStateController()
        ..scenario(initial == Security.open ? 2 : 0);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [provider.overrideWith((_) => c)],
          child: const MaterialApp(home: Scaffold(body: Dashboard())),
        ),
      );
      final button = find.byWidgetPredicate(
        (w) => w is HoldButton && w.icon == icon,
      );
      final ring = find.descendant(
        of: button,
        matching: find.byType(CircularProgressIndicator),
      );
      await tester.ensureVisible(button);
      await tester.pumpAndSettle();
      final center = tester.getCenter(button);
      final early = await tester.startGesture(center);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(feedback, [down]);
      expect(
        tester.widget<CircularProgressIndicator>(ring).value,
        closeTo(0.5, 0.01),
      );
      await early.up();
      await tester.pump(const Duration(seconds: 2));
      expect(ring, findsNothing);
      expect(feedback, [down]);
      expect(c.pending, isNull);
      expect(c.v.security, initial);
      expect(c.d['logs'], isEmpty);

      final hold = await tester.startGesture(center);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1999));
      expect(c.pending, isNull);
      await tester.pump(const Duration(milliseconds: 1));
      expect(feedback, [down, down, complete]);
      expect(c.pending?.action, action);
      expect(tester.widget<CircularProgressIndicator>(ring).value, isNull);
      expect(c.v.security, initial);
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump(const Duration(milliseconds: 450));
      expect(c.pending, isNull);
      expect(c.v.security, target);
      expect(
        tester.widget<HoldButton>(button).color,
        action == Op.arm ? green : amber,
      );
      await tester.pump(const Duration(seconds: 3));
      await hold.up();
      await tester.pumpAndSettle();
      expect(feedback, [down, down, complete]);
      expect(c.d['logs'], hasLength(1));
      expect(ring, findsNothing);
    });
  }

  testWidgets(
    'Dragging off the lock or cancelling the pointer resets the hold',
    (tester) async {
      var count = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: HoldButton(
                CupertinoIcons.lock,
                'Поставить на охрану',
                () => count++,
              ),
            ),
          ),
        ),
      );
      final center = tester.getCenter(find.byType(HoldButton));
      final drag = await tester.startGesture(center);
      await tester.pump(const Duration(seconds: 1));
      await drag.moveBy(const Offset(60, 0));
      await tester.pump(const Duration(seconds: 2));
      await drag.up();
      final cancel = await tester.startGesture(center);
      await tester.pump(const Duration(seconds: 1));
      await cancel.cancel();
      await tester.pump(const Duration(seconds: 2));
      expect(count, 0);
      expect(find.byType(CircularProgressIndicator), findsNothing);
    },
  );
}
