import 'dart:io';
import 'package:flutter/services.dart';
import 'package:auto/main.dart';
import 'package:auto/ui/common.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('Golden • Granta', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    final c = VehicleStateController();
    await tester.runAsync(() async {
      for (final entry in {
        'MaterialIcons': 'fonts/MaterialIcons-Regular.otf',
        'packages/cupertino_icons/CupertinoIcons':
            'packages/cupertino_icons/assets/CupertinoIcons.ttf',
      }.entries) {
        await (FontLoader(
          entry.key,
        )..addFont(rootBundle.load(entry.value))).load();
      }
      for (final f in ['Roboto', 'Ahem', '.SF Pro Text', '.SF Pro Display']) {
        await (FontLoader(f)
              ..addFont(
                File(
                  'C:/Windows/Fonts/segoeui.ttf',
                ).readAsBytes().then((b) => ByteData.sublistView(b)),
              )
              ..addFont(
                File(
                  'C:/Windows/Fonts/segoeuib.ttf',
                ).readAsBytes().then((b) => ByteData.sublistView(b)),
              ))
            .load();
      }
    });
    await tester.pumpWidget(
      ProviderScope(
        overrides: [provider.overrideWith((_) => c)],
        child: const Nova(),
      ),
    );
    await tester.pumpAndSettle();
    final ctx = tester.element(find.byType(Garage));
    await tester.runAsync(() async {
      for (final part in [
        'base',
        'shadow',
        'reflection',
        'headlights',
        'headlight_glow',
      ]) {
        await precacheImage(AssetImage('$assets$part.webp'), ctx);
      }
    });
    await tester.pumpAndSettle();
    await c.switchMode(false);
    await tester.pumpAndSettle();
    await expectLater(
      find.byType(Garage),
      matchesGoldenFile('goldens/connect.png'),
    );
    await c.switchMode(true);
    c.timer?.cancel();
    for (final i in [0, 1, 3]) {
      c.scenario(i);
      if (i != 0) {
        c.d['end'] = DateTime.now()
            .add(const Duration(minutes: 12, seconds: 48))
            .toIso8601String();
      }
      await tester.pumpAndSettle();
      await expectLater(
        find.byType(Garage),
        matchesGoldenFile('goldens/granta-$i.png'),
      );
    }
  }, skip: !Platform.isWindows || !const bool.fromEnvironment('GOLDENS'));
}
