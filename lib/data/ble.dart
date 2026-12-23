import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:universal_ble/universal_ble.dart';
import '../domain/vehicle.dart';
import 'services.dart';
import '../domain/diagnostics.dart';

const novaService = '8c87a100-a1be-4e8d-aeb7-4e5e2fb3ad01';
const novaTelemetry = '8c87a101-a1be-4e8d-aeb7-4e5e2fb3ad01';

typedef Peripheral = ({String address, String name, int? rssi});

class LinkError implements Exception {
  final String text;
  const LinkError(this.text);
}

abstract interface class ModuleRadio {
  Stream<Peripheral> get results;
  Future<void> start();
  Future<void> stop();
  Future<void> open(String address);
  Stream<bool> connected(String address);
  Future<List<int>> read(String address, {required bool first});
  Future<void> close(String address);
}

abstract interface class ModuleMaintenance {
  Future<List<int>> readAttribute(String address, int index);
  Future<void> writeAttribute(String address, int index, List<int> bytes);
}

class BluetoothRadio implements ModuleRadio, ModuleMaintenance {
  String _attribute(int n) => novaService.replaceFirst('a100-', 'a10$n-');
  @override
  Future<List<int>> readAttribute(String address, int index) =>
      UniversalBle.read(
        address,
        novaService,
        _attribute(index),
        timeout: const Duration(seconds: 8),
      );
  @override
  Future<void> writeAttribute(
    String address,
    int index,
    List<int> bytes,
  ) async {
    if ((index != 3 && index != 6) || bytes.isEmpty || bytes.length > 192) {
      throw const FormatException();
    }
    await UniversalBle.write(
      address,
      novaService,
      _attribute(index),
      Uint8List.fromList(bytes),
      timeout: const Duration(seconds: 18),
    );
  }

  @override
  Stream<Peripheral> get results => UniversalBle.scanStream
      .where((device) => device.connectable != false)
      .map(
        (device) => (
          address: device.deviceId,
          name: device.name ?? 'Nova Auto',
          rssi: device.rssi,
        ),
      );

  @override
  Future<void> start() async {
    try {
      await UniversalBle.requestPermissions().timeout(
        const Duration(seconds: 45),
      );
    } catch (_) {
      throw const LinkError(
        'Разрешите доступ к Bluetooth в настройках телефона.',
      );
    }
    var state = await UniversalBle.getBluetoothAvailabilityState();
    if (state == AvailabilityState.unknown ||
        state == AvailabilityState.resetting) {
      state = await UniversalBle.availabilityStream
          .firstWhere(
            (s) =>
                s != AvailabilityState.unknown &&
                s != AvailabilityState.resetting,
          )
          .timeout(
            const Duration(seconds: 4),
            onTimeout: () => AvailabilityState.unknown,
          );
    }
    if (state == AvailabilityState.unauthorized) {
      throw const LinkError(
        'Доступ к Bluetooth запрещён. Проверьте разрешения Nova Auto.',
      );
    }
    if (state != AvailabilityState.poweredOn) {
      throw const LinkError('Включите Bluetooth и повторите поиск.');
    }
    await UniversalBle.startScan(
      scanFilter: ScanFilter(
        withServices: [novaService],
        connectableOnly: true,
      ),
      skipDuplicates: true,
    );
  }

  @override
  Future<void> stop() => UniversalBle.stopScan();
  @override
  Future<void> open(String address) async {
    await UniversalBle.connect(address, timeout: const Duration(seconds: 12));
    final services = await UniversalBle.discoverServices(
      address,
      timeout: const Duration(seconds: 50),
    );
    if (!services.any(
      (s) =>
          s.uuid.toLowerCase() == novaService &&
          s.characteristics.any(
            (c) =>
                c.uuid.toLowerCase() == novaTelemetry &&
                c.properties.contains(CharacteristicProperty.read),
          ),
    )) {
      throw const LinkError(
        'Устройство не поддерживает протокол Nova Auto v1.',
      );
    }
  }

  @override
  Stream<bool> connected(String address) =>
      UniversalBle.connectionStream(address);
  @override
  Future<List<int>> read(String address, {required bool first}) =>
      UniversalBle.read(
        address,
        novaService,
        novaTelemetry,
        timeout: Duration(seconds: first ? 50 : 5),
      );
  @override
  Future<void> close(String address) => UniversalBle.disconnect(address);
}

// Only fields explicitly defined by the module protocol may enter app state.
// Do not merge arbitrary JSON into settings, the PIN state, or vehicle identity.
class NovaPacket {
  static const numbers = <String, (num, num)>{
    'load': (0, 100),
    'intake': (-80, 250),
    'throttle': (0, 100),
    'rate': (0, 500),
    'temp': (-80, 250),
    'inside': (-80, 150),
    'outside': (-80, 150),
    'oil': (-80, 250),
    'fuel': (0, 200),
    'range': (0, 10000),
    'volts': (0, 60),
    'odo': (0, 9999999),
    'speed': (0, 400),
    'rpm': (0, 20000),
    'heading': (0, 360),
    'sat': (0, 255),
    'accuracy': (0, 100000),
    'lat': (-90, 90),
    'lon': (-180, 180),
    'uptime': (0, 4294967295),
    'currentGear': (0, 20),
    'gpsAge': (0, 4294967295),
    'humidity': (0, 100),
    'pressure': (0, 150000),
    'backup': (0, 60),
    'dbm': (-150, 0),
  };
  static const openings = [
    'driverDoor',
    'frontPassengerDoor',
    'rearLeftDoor',
    'rearRightDoor',
    'trunk',
    'hood',
    'door',
  ];
  static VehicleState decode(List<int> bytes) {
    if (bytes.length > 512) throw const FormatException('length');
    return parse(jsonDecode(utf8.decode(bytes)));
  }

  static VehicleState parse(dynamic raw) {
    if (raw is! Json ||
        raw['v'] != 1 ||
        raw['id'] is! String ||
        !RegExp(r'^[a-zA-Z0-9._-]{1,48}$').hasMatch(raw['id']) ||
        raw['seq'] is! int ||
        raw['seq'] < 0) {
      throw const FormatException('header');
    }
    if (raw['fix'] == false &&
        raw['lat'] == null &&
        raw['lastLat'] != null &&
        raw['lastLon'] != null &&
        raw['gpsAge'] != null) {
      raw = <String, dynamic>{
        ...raw,
        'lat': raw['lastLat'],
        'lon': raw['lastLon'],
      };
    }
    final codes = parseCodes(raw['dtc']);
    final now = DateTime.now().toIso8601String();
    final d = <String, dynamic>{
      'id': raw['id'],
      'seq': raw['seq'],
      'codes': ?codes,
      'transport': 'ble',
      'online': true,
      'simulation':
          raw['simulation'] == true ||
          (raw['firmware'] is String && raw['firmware'].startsWith('SIM-')),
      if (raw['fix'] is bool) 'fix': raw['fix'],
      if (raw['mobile'] is String && raw['mobile'].length <= 16)
        'mobile': raw['mobile'],
      'network': 'Bluetooth',
      'seen': now,
      'updated': now,
      'security':
          Security.values.asNameMap()[raw['security']]?.index ??
          Security.unknown.index,
      'engine':
          Engine.values.asNameMap()[raw['engine']]?.index ??
          Engine.unknown.index,
      'source':
          Start.values.asNameMap()[raw['source']]?.index ?? Start.unknown.index,
    };
    for (final entry in numbers.entries) {
      final key = entry.key;
      final n = raw[key];
      if (n == null) continue;
      if (n is! num ||
          !n.isFinite ||
          n < entry.value.$1 ||
          n > entry.value.$2 ||
          (['sat', 'currentGear', 'uptime'].contains(key) && n is! int)) {
        throw FormatException(key);
      }
      d[key] = n;
    }
    if ((d['lat'] == null) != (d['lon'] == null)) {
      throw const FormatException('GPS');
    }
    for (final (i, k) in openings.indexed) {
      if (raw[k] is bool) d[doors[i]] = raw[k];
    }
    for (final key in ['brake', 'lights', 'fault', 'transFault']) {
      if (raw[key] is bool) d[key] = raw[key];
    }
    if (raw['firmware'] is String && raw['firmware'].length <= 48) {
      d['firmware'] = raw['firmware'];
    }
    if (['P', 'R', 'N', 'D', '2', '1'].contains(raw['gear'])) {
      d['gear'] = raw['gear'];
    }
    if (d['fix'] == true && d['lat'] == null) d['fix'] = false;
    if (d['gpsAge'] != null && d['lat'] != null) {
      d['metadata'] = {
        'lat': {
          'updated': DateTime.now()
              .subtract(Duration(seconds: (d['gpsAge'] as num).round()))
              .toIso8601String(),
        },
      };
    }
    final ages = raw['ages'];
    if (ages is Json) {
      for (final entry in ages.entries) {
        final key = entry.key, pair = entry.value;
        if (!numbers.containsKey(key) ||
            d[key] == null ||
            ['lat', 'lon', 'gpsAge', 'uptime'].contains(key)) {
          continue;
        }
        if (pair is! List ||
            pair.length != 2 ||
            pair.first is! int ||
            pair.last is! int ||
            pair.first < 0 ||
            pair.last <= 0 ||
            pair.first > pair.last ||
            pair.last > 4294967295) {
          throw const FormatException('age');
        }
        final metadata = d['metadata'] ??= <String, dynamic>{};
        metadata[key] = {
          'updated': DateTime.parse(
            now,
          ).subtract(Duration(seconds: pair.first)).toIso8601String(),
          'source': 'ble',
          'ttl': pair.last,
          'fresh': true,
        };
      }
    }
    d['capabilities'] = d.keys.toList();
    return VehicleState(d);
  }
}

class BleVehicleTransport implements VehicleTransport {
  final ModuleRadio radio;
  final String address;
  final String? expectedId;
  String? _identity;
  int? _lastSequence;
  BleVehicleTransport(this.radio, this.address, this.expectedId);
  @override
  Future<VehicleState> read() async {
    final data = await radio.read(address, first: _identity == null);
    final VehicleState state;
    try {
      state = NovaPacket.decode(data);
    } on FormatException {
      throw const LinkError(
        'Модуль вернул неверные данные. Проверьте версию прошивки.',
      );
    }
    final expected = _identity ?? expectedId;
    if (expected != null && expected != state.vehicleId) {
      throw const LinkError(
        'Идентификатор модуля изменился. Проверьте устройство.',
      );
    }
    final seq = state.data['seq'] as int;
    if (_lastSequence != null && seq <= _lastSequence!) {
      throw const LinkError(
        'Данные модуля перестали обновляться. Подключитесь снова.',
      );
    }
    _identity = state.vehicleId;
    _lastSequence = seq;
    final request = _status;
    _status = null;
    request?.complete(state);
    return state;
  }

  Completer<VehicleState>? _status;
  void cancelStatus() {
    final waiter = _status;
    _status = null;
    waiter?.completeError(const LinkError('Соединение прервано.'));
  }

  @override
  Future<void> execute(Command command) async {
    if (command.action == Op.status &&
        command.vehicleId == _identity &&
        _status == null &&
        DateTime.now().isBefore(command.expires)) {
      final waiter = _status = Completer<VehicleState>();
      command.status = Delivery.sending;
      try {
        await waiter.future.timeout(command.expires.difference(DateTime.now()));
        command.receipt = DateTime.now();
        command.status = Delivery.delivered;
        command.status = Delivery.done;
      } finally {
        if (_status == waiter) _status = null;
      }
      return;
    }
    command.status = Delivery.rejected;
    command.error = 'Прошивка v1 поддерживает только чтение данных.';
  }
}
