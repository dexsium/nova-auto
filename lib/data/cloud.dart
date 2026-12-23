import 'dart:typed_data';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:latlong2/latlong.dart';
import '../domain/vehicle.dart';
import 'ble.dart';
import 'services.dart';

const alerts = {
  'armed': 0,
  'disarmed': 1,
  'low_fuel': 10,
  'engine_start': 11,
  'engine_stop': 12,
  'start_failed': 15,
  'zone_enter': 16,
  'zone_exit': 16,
  'door': 2,
  'trunk': 3,
  'hood': 4,
  'impact': 5,
  'tilt': 6,
  'motion': 7,
  'alarm': 8,
  'low_voltage': 9,
  'power_lost': 9,
  'offline': 13,
  'online': 14,
};
final _id = RegExp(r'^nova-[0-9a-f]{12}$');
final _key = RegExp(r'^[A-Za-z0-9_-]{43}$');
String endpoint(String input) {
  final host = input.trim().toLowerCase();
  final labels = host.split('.');
  if (host.length > 100 ||
      labels.length < 2 ||
      labels.any(
        (s) => !RegExp(r'^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$').hasMatch(s),
      ) ||
      (RegExp(r'^[0-9.]+$').hasMatch(host) &&
          InternetAddress.tryParse(host)?.address != host)) {
    throw const LinkError(
      'Укажите IPv4 или имя сервера без протокола и порта.',
    );
  }
  return host;
}

VehicleState? cloudFrame(String id, Json sync, {DateTime? at}) {
  final now = (at ?? DateTime.now()).toUtc();
  final t = sync['telemetry'];
  if (sync['id'] != id || !_id.hasMatch(id)) {
    throw const FormatException('identity');
  }
  if (t == null) return null;
  if (t is! Json ||
      t['deviceId'] != id ||
      t['simulation'] != false ||
      t['schemaVersion'] != 1 ||
      t['received'] is! int ||
      t['timestamp'] is! String) {
    throw const FormatException('telemetry');
  }
  final stamp = DateTime.parse(t['timestamp']).toUtc();
  final seen = DateTime.fromMillisecondsSinceEpoch(
    t['received'] * 1000,
    isUtc: true,
  );
  bool fresh(DateTime value) =>
      now.difference(value).inSeconds >= -15 &&
      now.difference(value).inSeconds <= 115;
  const keys = {
    'load': 'engineLoad',
    'intake': 'intakeTemperature',
    'throttle': 'throttle',
    'rate': 'fuelRate',
    'dtc': 'diagnosticErrors',
    'temp': 'engineTemperature',
    'inside': 'cabinTemperature',
    'outside': 'outsideTemperature',
    'oil': 'transmissionTemperature',
    'volts': 'batteryVoltage',
    'fuel': 'fuelLevelLiters',
    'range': 'estimatedRange',
    'odo': 'odometer',
    'sat': 'satellites',
    'accuracy': 'gpsAccuracy',
    'security': 'securityState',
    'engine': 'engineState',
    'source': 'engineStartType',
    'firmware': 'firmwareVersion',
    'gear': 'gearPosition',
    'brake': 'parkingBrake',
    'lights': 'headlights',
    'humidity': 'cabinHumidity',
    'backup': 'backupBatteryVoltage',
    'pressure': 'pressure',
    'dbm': 'signalStrength',
    'mobile': 'networkType',
    'fix': 'gpsFix',
  };
  final fix = t['gpsFix'] == true;
  final packet = NovaPacket.parse(<String, dynamic>{
    'v': 1,
    'seq': t['received'],
    'id': id,
    for (final k in [
      'uptime',
      'speed',
      'rpm',
      'currentGear',
      'heading',
      ...NovaPacket.openings,
    ])
      k: t[k],
    for (final e in keys.entries) e.key: t[e.value],
    'lat': t[fix ? 'latitude' : 'lastFixLatitude'],
    'lon': t[fix ? 'longitude' : 'lastFixLongitude'],
    'gpsAge': t['lastFixAge'],
  });
  final d = packet.data;
  d['network'] = d['mobile'] ?? 'Сервер';
  d['transport'] = 'cloud';
  d['online'] = sync['online'] == true && fresh(stamp) && fresh(seen);
  d['updated'] = stamp.toLocal().toIso8601String();
  d['seen'] = seen.toLocal().toIso8601String();
  final gps =
      DateTime.tryParse(t['gpsTimestamp'] ?? '') ??
      stamp.subtract(Duration(seconds: (d['gpsAge'] as num? ?? 0).round()));
  final meta = <String, dynamic>{};
  for (final entry in {
    ...keys,
    for (final k in ['speed', 'rpm', 'currentGear', 'heading']) k: k,
  }.entries) {
    final item = t['metadata'] is Json ? t['metadata'][entry.value] : null;
    if (item is! Json) continue;
    final received = item['received'] is String
        ? DateTime.tryParse(item['received'])
        : null;
    if (received == null || received.isAfter(stamp) || item['ttl'] is! num) {
      continue;
    }
    meta[entry.key] = {
      'updated': received.toLocal().toIso8601String(),
      'ttl': item['ttl'],
      'source': item['source'] is String ? item['source'] : 'cloud',
      'fresh': item['fresh'] == true,
    };
  }
  for (final key in ['lat', 'lon']) {
    meta[key] = {
      'updated': gps.toLocal().toIso8601String(),
      'source': 'gnss',
      'ttl': 75,
      'fresh': fix,
    };
  }
  d['metadata'] = meta;
  return packet;
}

class CloudVehicleTransport implements VehicleTransport {
  final NovaCloud api;
  final bool Function() current;
  CloudVehicleTransport(this.api, this.current);
  @override
  Future<VehicleState> read() async {
    final frame = cloudFrame(api.id, await api.sync());
    if (!current() || frame == null || !frame.online) {
      throw const LinkError('Нет свежих данных с платы.');
    }
    return frame;
  }

  @override
  Future<void> execute(Command c) async {
    if (!current() ||
        c.action != Op.status ||
        c.vehicleId != api.id ||
        !DateTime.now().isBefore(c.expires)) {
      c.status = Delivery.rejected;
      c.error = 'Запрос недоступен.';
      return;
    }
    c.status = Delivery.sending;
    final token = (await api.status())['requestId'];
    if (token is! String) throw const FormatException();
    for (int n = 0; n < 12 && current(); n++) {
      await Future<void>.delayed(const Duration(seconds: 1));
      if (!current()) break;
      final history = await api.commands();
      final ack = (history['commands'] as List)
          .whereType<Json>()
          .where((row) => row['id'] == token)
          .firstOrNull;
      if (ack == null) continue;
      if ([
            'RECEIVED',
            'VALIDATING',
            'ACCEPTED',
            'EXECUTING',
            'COMPLETED',
          ].contains(ack['status']) &&
          c.receipt == null) {
        c.receipt = DateTime.now();
        c.status = Delivery.delivered;
      }
      switch (ack['status']) {
        case 'COMPLETED':
          c.status = Delivery.done;
          return;
        case 'FAILED':
        case 'REJECTED':
          c.status = Delivery.rejected;
          c.error = 'Модуль отклонил запрос.';
          return;
        case 'EXPIRED':
          c.status = Delivery.expired;
          c.error = 'Время запроса истекло.';
          return;
        case 'UNKNOWN':
          throw const LinkError('Нет подтверждения от модуля.');
        case 'EXECUTING':
          if (c.status != Delivery.executing) c.status = Delivery.executing;
      }
    }
    throw const LinkError('Нет подтверждения от модуля.');
  }
}

class NovaCloud {
  static const _vault = FlutterSecureStorage(
    iOptions: IOSOptions(
      accessibility: KeychainAccessibility.unlocked_this_device,
    ),
  );
  final String host, id;
  final String _owner;
  NovaCloud._(this.host, this.id, this._owner);
  String get _root => '/v1/devices/$id';
  static String _name(String id) => 'nova.v2.$id';

  static Future<NovaCloud?> load(String id) async {
    if (!_id.hasMatch(id)) return null;
    final s = await _vault.read(key: _name(id));
    if (s == null) return null;
    final o = jsonDecode(s);
    if (o['id'] != id || !_key.hasMatch(o['owner'])) {
      throw const FormatException();
    }
    return NovaCloud._(endpoint(o['host']), id, o['owner']);
  }

  static Future<NovaCloud> activate(
    String id,
    String input,
    String code,
  ) async {
    final host = endpoint(input);
    if (!_id.hasMatch(id) || !RegExp(r'^[0-9a-f]{32}$').hasMatch(code)) {
      throw const LinkError('Проверьте ID модуля и 32 символа кода.');
    }
    if (await load(id) != null) throw const LinkError('Сервер уже привязан.');
    final o = await NovaCloud._(
      host,
      id,
      '',
    )._json('/v1/claim', {'id': id, 'code': code});
    if (o['id'] != id ||
        !_key.hasMatch(o['owner']) ||
        !_key.hasMatch(o['device']) ||
        o['owner'] == o['device']) {
      throw const FormatException();
    }
    await _vault.write(
      key: _name(id),
      value: jsonEncode({
        'host': host,
        'id': id,
        'owner': o['owner'],
        'device': o['device'],
      }),
    );
    return NovaCloud._(host, id, o['owner']);
  }

  Future<void> provision(Future<void> Function(int, List<int>) write) async {
    final o = jsonDecode((await _vault.read(key: _name(id)))!);
    if (o['host'] != host ||
        o['id'] != id ||
        o['owner'] != _owner ||
        !_key.hasMatch(o['device'])) {
      throw const FormatException();
    }
    await write(
      3,
      utf8.encode(jsonEncode({'host': host, 'token': o['device']})),
    );
  }

  static Future<void> forget(String id) => _vault.delete(key: _name(id));

  Future<List<int>> _request(String path, Json? data, int limit) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final req = await client.openUrl(
        data == null ? 'GET' : 'POST',
        Uri.https(host, path),
      );
      req.followRedirects = false;
      if (path.startsWith('$_root/') && _owner.isNotEmpty) {
        req.headers.set('Authorization', 'Bearer $_owner');
      }
      if (data != null) {
        req.headers.contentType = ContentType.json;
        req.add(utf8.encode(jsonEncode(data)));
      }
      final res = await req.close().timeout(const Duration(seconds: 12));
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw LinkError(switch (res.statusCode) {
          401 || 403 => 'Проверьте код, срок действия и привязку модуля.',
          404 => 'Данные или прошивка для этой платы ещё не опубликованы.',
          409 => 'Модуль недоступен или предыдущий запрос ещё выполняется.',
          503 => 'Сервер уведомлений ещё не настроен.',
          _ => 'Ошибка сервера HTTP ${res.statusCode}',
        });
      }
      final bytes = BytesBuilder(copy: false);
      await for (final b in res.timeout(const Duration(seconds: 15))) {
        if (b.length + bytes.length > limit) throw const FormatException();
        bytes.add(b);
      }
      return bytes.takeBytes();
    } on IOException {
      throw const LinkError(
        'Нет защищённого соединения. Проверьте адрес и доступность сервера.',
      );
    } finally {
      client.close(force: true);
    }
  }

  Future<Json> _json(String path, [Json? data]) async =>
      jsonDecode(utf8.decode(await _request(path, data, 2000000))) as Json;
  Future<Json> sync() => _json('$_root/sync');
  Future<Json> history(int before) =>
      _json('$_root/history', {'before': before});
  Future<Json> editZone(Json body) => _json('$_root/zones', body);
  Future<void> revoke() async {
    final res = await _json('$_root/revoke', {'confirm': id});
    if (res['revoked'] != id) throw const FormatException();
    await forget(id);
  }

  Future<Json> metrics(int days, [int? before]) =>
      _json('$_root/metrics', {'days': days, 'before': ?before});
  Future<Json> commands([int? before]) =>
      _json('$_root/commands', {'before': ?before});
  Future<Json> status() => _json('$_root/status', {});
  Future<void> push(bool on, Json settings) async {
    final token = on
        ? await const MethodChannel('nova/push')
              .invokeMethod<String>('register')
              .timeout(const Duration(seconds: 18))
        : null;
    if (on && token == null) {
      throw const LinkError('Не удалось зарегистрировать iPhone в APNs.');
    }
    await _json('$_root/push', {
      'token': token,
      'muted': [
        for (final e in alerts.entries)
          if (settings[events[e.value]] == false) e.key,
      ],
    });
  }

  Future<List<LatLng>> route(Json trip) async {
    final n = trip['trip'] as int;
    final points =
        (await _json('$_root/track', {
              'trip': n,
              'start': trip['start'],
              'end': trip['end'],
            }))['points']
            as List;
    return [
      for (final p in points)
        if (p['trip'] == n &&
            p['time'].compareTo(trip['start']) >= 0 &&
            p['time'].compareTo(trip['end']) <= 0 &&
            (p['lat'] as num).abs() <= 90 &&
            (p['lon'] as num).abs() <= 180)
          LatLng(p['lat'].toDouble(), p['lon'].toDouble()),
    ];
  }

  Future<void> transfer(
    String board,
    String installed,
    Future<void> Function(int, List<int>) write,
    void Function(double) progress,
  ) async {
    if (!RegExp(
      r'^(?:ESP32-S3-DevKitC-1-N16R8|ESP32-WROOM-32E-N(?:16|8|4))$',
    ).hasMatch(board)) {
      throw const FormatException();
    }
    final root = '/v1/firmware/$board/';
    final manifest = await _request('${root}manifest.json', null, 1400);
    final m = jsonDecode(utf8.decode(manifest));
    final v = m['version'] as String;
    if (m['board'] != board ||
        !RegExp(r'^\d+\.\d+\.\d+$').hasMatch(v) ||
        m['size'] is! int ||
        m['signature'] is! String) {
      throw const FormatException();
    }
    if (v == installed) throw const LinkError('Эта версия уже установлена.');
    final bin = await _request('$root$v.bin', null, 8000000);
    if (bin.length != m['size'] ||
        sha256.convert(bin).toString() != m['sha256']) {
      throw const LinkError('Проверка образа не прошла.');
    }
    try {
      for (int i = 0; i < manifest.length; i += 160) {
        await write(6, [
          i == 0 ? 1 : 2,
          ...manifest.sublist(i, min(i + 160, manifest.length)),
        ]);
      }
      await write(6, [3]);
      for (int i = 0; i < bin.length; i += 160) {
        final end = min(i + 160, bin.length);
        await write(6, [
          4,
          ...(ByteData(4)..setUint32(0, i)).buffer.asUint8List(),
          ...bin.sublist(i, end),
        ]);
        if (i % 3200 == 0) progress(end / bin.length);
      }
      await write(6, [5]);
      progress(1);
    } catch (_) {
      try {
        await write(6, [6]);
      } catch (_) {}
      rethrow;
    }
  }
}
