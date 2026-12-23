// Separate entry point. Production builds never use this radio or persist mock state.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:auto/ui/common.dart';
import 'package:auto/main.dart' show Nova;
import 'package:auto/data/ble.dart';
import 'package:auto/data/services.dart';

class HostRadio implements ModuleRadio {
  static final uri = Uri.parse('http://127.0.0.1:8790/ble');
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 3);
  final discovery = StreamController<Peripheral>.broadcast();
  @override
  Stream<Peripheral> get results => discovery.stream;
  @override
  Future<void> start() async {
    discovery.add((address: 'loopback', name: 'Симулятор на ПК', rssi: null));
  }

  @override
  Future<void> stop() async {}
  @override
  Future<void> open(String address) async {
    if (address != 'loopback') throw const FormatException();
  }

  @override
  Stream<bool> connected(String address) => const Stream.empty();
  @override
  Future<void> close(String address) async {}
  @override
  Future<List<int>> read(String address, {required bool first}) async {
    final req = await client.getUrl(uri);
    req.followRedirects = false;
    final res = await req.close();
    if (res.statusCode != 200 ||
        res.contentLength < 1 ||
        res.contentLength > 1024) {
      throw const FormatException();
    }
    final data = jsonDecode(await res.transform(utf8.decoder).join());
    if (data['simulation'] != true || data['id'] != 'NOVA-DEMO-001') {
      throw const FormatException();
    }
    return utf8.encode(jsonEncode(data));
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final alerts = NotificationService();
  await alerts.init();
  final controller = VehicleStateController.restore(
    null,
    radio: HostRadio(),
    notifications: alerts,
  );
  await controller.connect((
    address: 'loopback',
    name: 'Симулятор на ПК',
    rssi: null,
  ));
  runApp(
    ProviderScope(
      overrides: [provider.overrideWith((_) => controller)],
      child: const Banner(
        message: 'СТЕНД',
        location: BannerLocation.topEnd,
        textDirection: TextDirection.ltr,
        layoutDirection: TextDirection.ltr,
        child: Nova(),
      ),
    ),
  );
}
