import 'package:flutter/material.dart';
import 'package:local_auth/local_auth.dart';
export 'package:flutter/material.dart';
export 'package:flutter/cupertino.dart' show CupertinoIcons;
export 'package:flutter_riverpod/flutter_riverpod.dart';
export '../controller.dart';
export '../domain/units.dart';

const bg = Color(0xff05090d),
    cyan = Color(0xff62f2f2),
    green = Color(0xff79ecaf),
    amber = Color(0xffffc45c),
    red = Color(0xffff7474),
    muted = Color(0xffaeb7c2);
const assets = 'assets/images/vehicles/granta_2013/granta_';
String decimal(num n) => n.toStringAsFixed(1).replaceAll('.', ',');
String stamp(String? t) =>
    t == null ? '—' : t.substring(0, 16).replaceFirst('T', '  ');
Widget label(
  String s, [
  double size = 16,
  Color color = Colors.white,
  FontWeight weight = FontWeight.normal,
]) => FittedBox(
  fit: BoxFit.scaleDown,
  child: Text(
    s,
    style: TextStyle(fontSize: size, color: color, fontWeight: weight),
  ),
);
Widget panel(Widget child) => Container(
  decoration: BoxDecoration(
    gradient: const LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [Color(0xe51a2630), Color(0xaa0b1118)],
    ),
    borderRadius: BorderRadius.circular(16),
    border: Border.all(color: Colors.white12),
  ),
  padding: const EdgeInsets.all(14),
  child: child,
);
void message(BuildContext context, String text) => ScaffoldMessenger.of(context)
  ..hideCurrentSnackBar()
  ..showSnackBar(SnackBar(content: Text(text)));
Future<bool> biometric({bool allowPasscode = false}) async {
  try {
    return await LocalAuthentication().authenticate(
      localizedReason: 'Подтвердите действие в Nova Auto',
      options: AuthenticationOptions(biometricOnly: !allowPasscode),
    );
  } catch (_) {
    return false;
  }
}

void sheet(BuildContext c, List<Widget> items) => showModalBottomSheet<void>(
  context: c,
  useSafeArea: true,
  builder: (_) => SafeArea(child: ListView(shrinkWrap: true, children: items)),
);
