import 'dart:async';
import 'package:flutter/services.dart';
import 'domain/diagnostics.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';
import 'data/services.dart';
import 'domain/journeys.dart';
import 'data/mock.dart';
import 'data/ble.dart';
import 'data/session.dart';
import 'data/cloud.dart';
import 'domain/vehicle.dart';
export 'domain/vehicle.dart';

final provider = ChangeNotifierProvider<VehicleStateController>(
  (ref) => throw StateError('Нет хранилища'),
);

class VehicleStateController extends ChangeNotifier {
  static const files = MethodChannel('nova/files');
  Uint8List? photo;
  Future<void> changePhoto(String op) async {
    if (op == 'remove') {
      await files.invokeMethod<bool>('remove');
      photo = null;
    } else {
      final bytes = await files.invokeMethod<Uint8List>(op);
      if (bytes == null) return;
      photo = bytes;
    }
    if (!_closed) notifyListeners();
  }

  final Json _demo;
  Json _device = {};
  bool _isDemo = true;
  bool get isDemo => _isDemo;
  Json get d => isDemo ? _demo : _device;
  String get badge => isDemo
      ? 'ДЕМО'
      : d['simulation'] == true
      ? 'СТЕНД'
      : v.online
      ? (viaCloud ? 'СЕРВЕР' : 'BLE')
      : 'МОДУЛЬ';
  late final ModuleSession session;
  NovaCloud? cloud;
  Json? remote;
  String? cloudError;
  bool get viaCloud => !isDemo && d['transport'] == 'cloud';
  bool get nearby => !isDemo && session.phase == LinkPhase.active;
  bool get simulatedBoard => !isDemo && d['simulation'] == true;
  bool get pushEnabled => _device['push'] == true;
  int _epoch = 0;
  bool _closed = false;
  bool _syncing = false;
  Timer? _retry;
  Timer? _preferences;
  bool get reconnect => _device['reconnect'] == true;
  void autoConnect(bool value) {
    _device['reconnect'] = value;
    _retry?.cancel();
    if (value) _reconnect();
    save();
  }

  void _reconnect() {
    if (_closed || isDemo || !reconnect || savedAddress == null || nearby) {
      return;
    }
    _retry?.cancel();
    _retry = Timer(const Duration(seconds: 6), () async {
      for (final delay in [0, 12, 30]) {
        final id = _epoch;
        if (delay != 0) await Future<void>.delayed(Duration(seconds: delay));
        if (id != _epoch ||
            _closed ||
            isDemo ||
            !reconnect ||
            savedAddress == null ||
            session.phase != LinkPhase.idle) {
          return;
        }
        await connect((
          address: savedAddress!,
          name: _device['moduleName'] ?? 'Nova Auto',
          rssi: null,
        ));
        if (nearby ||
            session.error == null ||
            session.error!.contains('Идентификатор')) {
          return;
        }
      }
    });
  }

  Future<void> _restoreCloud() async {
    final epoch = _epoch, id = moduleId;
    if (id == null || isDemo || simulatedBoard || _closed) return;
    try {
      final saved = await NovaCloud.load(id);
      if (epoch != _epoch || _closed || saved == null || cloud != null) return;
      cloud = saved;
      _pollServer();
      if (pushEnabled) unawaited(_updatePush());
    } catch (_) {
      if (epoch == _epoch && !_closed) {
        cloudError = 'Не удалось прочитать связку ключей.';
        notifyListeners();
      }
    }
  }

  Future<void> activate(String host, String code) async {
    final id = moduleId, epoch = _epoch;
    if (id == null || !nearby || simulatedBoard) {
      throw const LinkError('Подключите реальный модуль по Bluetooth.');
    }
    final link = await NovaCloud.activate(id, host, code);
    if (_closed || epoch != _epoch || moduleId != id) return;
    cloud = link;
    _pollServer();
    await link.provision(writeAttribute);
  }

  void _pollServer() {
    timer?.cancel();
    timer = Timer.periodic(
      const Duration(seconds: 20),
      (_) => unawaited(sync()),
    );
    unawaited(sync());
  }

  Future<void> sync() async {
    final link = cloud, epoch = _epoch;
    if (link == null || _closed || _syncing || isDemo || simulatedBoard) return;
    _syncing = true;
    try {
      final data = await link.sync();
      if (_closed ||
          epoch != _epoch ||
          cloud != link ||
          simulatedBoard ||
          moduleId != link.id) {
        return;
      }
      final frame = cloudFrame(link.id, data);
      final trips = (data['trips'] as List)
          .whereType<Json>()
          .where(validTrip)
          .toList();
      final logs = _device['logs'] as List;
      for (final e
          in (data['events'] as List).whereType<Json>().toList().reversed) {
        final key = [
          e['received'],
          e['id'],
          e['code'],
          e['timestamp'],
        ].join('/');
        if (logs.any((l) => l['remote'] == key)) continue;
        final when =
            DateTime.tryParse(e['timestamp'] ?? '') ??
            DateTime.fromMillisecondsSinceEpoch(e['received'] * 1000);
        logs.insert(0, {
          'type': alerts[e['code']] ?? -1,
          'remote': key,
          'service': e['component'],
          'reason': e['code'],
          'durationMs': e['durationMs'],
          'read': false,
          'time': when.toLocal().toIso8601String(),
          'text': e['component'] == 'geofence' && e['zone'] is String
              ? "${e['code'] == 'zone_enter' ? 'Въезд в геозону' : 'Выезд из геозоны'} «${e['zone']}»"
              : alerts.containsKey(e['code'])
              ? events[alerts[e['code']]!]
              : [
                  e['component'],
                  e['code'],
                  e['result'],
                ].whereType<String>().join(' · '),
        });
      }
      if (logs.length > 500) logs.length = 500;
      _device['trips'] = trips;
      remote = data;
      cloudError = null;
      if (!nearby) {
        final last = v.lastUpdated;
        if (frame != null &&
            (viaCloud || last == null || !frame.lastUpdated!.isBefore(last))) {
          preserveLocation(_device, frame.data);
          _device = {..._preserved(), ...frame.data};
        } else {
          _device['online'] = false;
        }
      }
      save();
    } catch (e) {
      if (!_closed && epoch == _epoch) {
        cloudError = e is LinkError
            ? e.text
            : 'Нет актуального ответа сервера.';
        if (viaCloud) _device['online'] = false;
        notifyListeners();
      }
    } finally {
      _syncing = false;
    }
  }

  Json _preserved() => {
    ..._newDevice(_device),
    for (final k in [
      'logs',
      'trips',
      'history',
      'faultHistory',
      'localCommands',
      'address',
      'moduleName',
      'moduleId',
      'push',
      'reconnect',
    ])
      if (_device.containsKey(k)) k: _device[k],
  };
  ModuleMaintenance get _radio {
    final radio = session.radio;
    if (!nearby || radio is! ModuleMaintenance) {
      throw const LinkError('Подключите модуль по Bluetooth.');
    }
    return radio as ModuleMaintenance;
  }

  Future<List<int>> readAttribute(int n) =>
      _radio.readAttribute(savedAddress!, n);
  Future<void> writeAttribute(int n, List<int> bytes) async {
    if (simulatedBoard || !nearby) {
      throw const LinkError('Требуется подключение к реальному модулю.');
    }
    await _radio.writeAttribute(savedAddress!, n, bytes);
  }

  List<Json> get zones => isDemo || remote?['zones'] is! List
      ? []
      : (remote!['zones'] as List)
            .whereType<Json>()
            .where(
              (z) =>
                  z['name'] is String &&
                  z['id'] is int &&
                  z['lat'] is num &&
                  z['lat'].abs() <= 90 &&
                  z['lon'] is num &&
                  z['lon'].abs() <= 180 &&
                  z['radius'] is int &&
                  z['radius'] >= 100 &&
                  z['radius'] <= 5000,
            )
            .toList();

  Future<void> editZone(Json body) async {
    final link = cloud;
    if (link == null || isDemo || simulatedBoard) {
      throw const LinkError('Подключите сервер.');
    }
    final response = await link.editZone(body);
    if (_closed || link != cloud) return;
    remote = {...?remote, 'zones': response['zones']};
    notifyListeners();
  }

  Future<void> revokeAccess() async {
    final link = cloud;
    if (link == null || isDemo || simulatedBoard) {
      throw const LinkError('Нет активной привязки.');
    }
    await link.revoke();
    if (_closed || link != cloud) return;
    _stop();
    _device['push'] = false;
    if (viaCloud) _device['online'] = false;
    if (!nearby) _reconnect();
    save();
  }

  Future<void> setPush(bool enabled) async {
    final link = cloud;
    if (link == null || isDemo) throw const LinkError('Подключите сервер.');
    if (enabled && await notifications?.request() != true) {
      throw const LinkError('Разрешите уведомления в iOS.');
    }
    await link.push(enabled, _device);
    if (_closed || link != cloud) return;
    _device['push'] = enabled;
    save();
  }

  Future<void> _updatePush() async {
    try {
      await setPush(true);
    } catch (_) {
      if (!_closed && !isDemo) {
        cloudError = 'Проверьте разрешения iOS и настройку APNs.';
        notifyListeners();
      }
    }
  }

  void _stop() {
    _epoch++;
    timer?.cancel();
    timer = null;
    _retry?.cancel();
    _preferences?.cancel();
    cloud = null;
    remote = null;
    cloudError = null;
  }

  String? get savedAddress => _device['address'];
  String? get moduleId => _device['moduleId'];
  bool get canControl => isDemo && v.online;
  static const _shared = [
    'pin',
    'bio',
    'notify',
    'price',
    'priceConfigured',
    'miles',
    'fahrenheit',
    'gallons',
    'tank',
    'minutes',
    ...events,
  ];
  Json snapshot() => {
    'format': 2,
    'demo': _demo,
    'device': _device,
    'isDemo': _isDemo,
  };
  static Json _newDevice(Json source) => <String, dynamic>{
    for (final key in profile.keys) key: source[key] ?? profile[key],
    for (final key in _shared)
      if (source.containsKey(key)) key: source[key],
    'id': 'unbound',
    'online': false,
    'transport': 'ble',
    'network': 'Bluetooth',
    'history': <num>[],
    'logs': [],
    'trips': [],
  };
  factory VehicleStateController.restore(
    Json? saved, {
    VehicleRepository? repository,
    NotificationService? notifications,
    ModuleRadio? radio,
  }) {
    final migrated = saved?['format'] == 2;
    final c = VehicleStateController(
      migrated ? saved!['demo'] : saved,
      repository,
      notifications,
      radio,
    );
    if (migrated) c._device = Json.from(saved!['device']);
    c._device['online'] = false;
    c._isDemo = migrated && saved!['isDemo'] == true;
    return c;
  }
  final VehicleRepository? repo;
  final NotificationService? notifications;
  late final mock = MockVehicleTransport(_demo, log, save);
  late final _demoCommands = VehicleCommandService(ConnectionManager(mock));
  VehicleState get v => VehicleState(d);
  Timer? timer;
  Command? pending;
  VehicleStateController([
    Json? saved,
    this.repo,
    this.notifications,
    ModuleRadio? radio,
  ]) : _demo =
           saved ??
           {
             ...profile,
             ...VehicleState.defaults(),
             'tank': 50,
             'minutes': 15,
             'price': 58,
             'logs': [],
             'history': <num>[12.7],
             'trips': [
               for (int i = 0; i < 9; i++)
                 {
                   'date': DateTime.now()
                       .subtract(Duration(days: i, hours: 1))
                       .toIso8601String(),
                   'km': 6 + i,
                   'mins': 17 + i,
                   'litres': (6 + i) * .09,
                 },
             ],
           } {
    _demo['interval'] ??= 1;
    _demo['limit'] ??= 1;
    _demo['threshold'] ??= -15;
    _device = _newDevice(_demo);
    session = ModuleSession(
      radio ?? BluetoothRadio(),
      _frame,
      _lost,
      notifyListeners,
    );
    _demo['updated'] ??= DateTime.now().toIso8601String();
  }
  bool foreground = true;
  void _tick() => mock.tick(
    DateTime.now(),
    allowAutomatic: foreground && pending == null && isDemo,
  );
  void start() {
    if (!isDemo) {
      _reconnect();
      unawaited(_restoreCloud());
      return;
    }
    _tick();
    timer = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
  }

  @override
  void dispose() {
    _closed = true;
    _stop();
    session.dispose();
    super.dispose();
  }

  String get series =>
      isDemo ? 'demo' : '${simulatedBoard ? 'bench' : 'device'}:$moduleId';
  String? _lastMeasurement;
  bool storageError = false;
  void save() {
    if (_closed) return;
    if (isDemo && v.online) {
      d['seen'] = DateTime.now().toIso8601String();
      d['updated'] = d['seen'];
    }
    trackFaults(d, demo: isDemo);
    final reading = v.reading<num>('volts');
    if (v.online &&
        reading.value != null &&
        reading.updated != null &&
        d['metadata']?['volts']?['fresh'] != false) {
      final time = reading.updated!.millisecondsSinceEpoch ~/ 1000;
      final key = '$series/$time/${reading.value}';
      if (key != _lastMeasurement) {
        _lastMeasurement = key;
        repo?.record(series, time, reading.value!).catchError((Object _) {
          storageError = true;
        });
      }
    }
    final h = d['history'] as List;
    if (d['volts'] != null && (h.isEmpty || h.last != d['volts'])) {
      h.add(d['volts']);
      if (h.length > 100) h.removeAt(0);
    }
    repo?.save(snapshot()).catchError((Object _) {
      storageError = true;
    });
    notifyListeners();
  }

  void log(int type, String text) {
    final list = d['logs'] as List;
    list.insert(0, {
      'type': type,
      'text': text,
      'time': DateTime.now().toIso8601String(),
      'read': false,
    });
    if (list.length > 500) list.removeLast();
    if (d['notify'] == true && d[events[type]] != false) {
      notifications?.send(type, text, demo: isDemo);
    }
    save();
  }

  LatLng get point => LatLng(d['lat'].toDouble(), d['lon'].toDouble());
  LatLng? get zone =>
      d['zoneLat'] == null ? null : LatLng(d['zoneLat'], d['zoneLon']);
  bool get within => zone != null && const Distance()(point, zone!) <= 500;
  void set(String key, dynamic value) {
    if (!isDemo && !_shared.contains(key) && !profile.containsKey(key)) return;
    final was = isDemo && within;
    if (key == 'price') {
      _device['priceConfigured'] = true;
      _demo['priceConfigured'] = true;
    }
    if (_shared.contains(key) || profile.containsKey(key)) {
      _demo[key] = value;
      _device[key] = value;
    }
    d[key] = value;
    if (!isDemo && pushEnabled && events.contains(key)) {
      _preferences?.cancel();
      _preferences = Timer(
        const Duration(seconds: 1),
        () => unawaited(_updatePush()),
      );
    }
    if (['lat', 'lon'].contains(key) && was != within) {
      log(16, within ? 'Въезд в геозону' : 'Выезд из геозоны');
    }
    if (key == 'fuel') {
      d['range'] = null;
      if (v.fuel(d['tank'])! < .15) log(10, events[10]);
    }
    if (key == 'volts' && value < 11.8) log(9, events[9]);
    if (key == 'online') log(value ? 14 : 13, events[value ? 14 : 13]);
    if (doors.contains(key) && value == true) {
      log(
        key == doors[4]
            ? 3
            : key == doors[5]
            ? 4
            : 2,
        key,
      );
    }
    if (key == 'security') {
      log(
        [0, 1, 8, 7][value],
        [
          'Под охраной',
          'Снято с охраны',
          'Тревога',
          'Статус неизвестен',
        ][value],
      );
    }
    if (['fault', 'transFault'].contains(key)) {
      log(
        8,
        '${key == 'fault' ? 'P0300' : 'P0700'} • ${value ? 'Обнаружена' : 'Неактивна'}',
      );
    }
    save();
  }

  void _archive(Command c, String channel) {
    final history = (d['localCommands'] ??= []) as List;
    history.insert(0, <String, dynamic>{
      'op': c.action.name,
      'steps': c.steps,
      'channel': channel,
      'status': c.status.name,
      'sent': c.created.millisecondsSinceEpoch ~/ 1000,
    });
    if (history.length > 500) history.removeLast();
  }

  Future<void> refreshStatus() async {
    final link = cloud, epoch = _epoch, id = moduleId;
    if (isDemo || id == null || pending != null) {
      throw const LinkError('Запрос сейчас недоступен.');
    }
    final connection = ConnectionManager.select(
      ble: nearby ? session.transport : null,
      cloud: link == null || simulatedBoard
          ? null
          : CloudVehicleTransport(
              link,
              () =>
                  !_closed &&
                  _epoch == epoch &&
                  cloud == link &&
                  moduleId == id,
            ),
    );
    if (connection == null) {
      throw const LinkError('Подключите Bluetooth или сервер.');
    }
    final local = connection.transport is BleVehicleTransport;
    final cmd = Command(Op.status, id, DateTime.now());
    pending = cmd;
    notifyListeners();
    try {
      await VehicleCommandService(connection).submit(cmd);
      if (cmd.error != null) throw LinkError(cmd.error!);
      if (cmd.status != Delivery.done || _epoch != epoch || _closed) {
        throw const LinkError('Нет подтверждения.');
      }
    } catch (_) {
      if (![Delivery.rejected, Delivery.expired].contains(cmd.status)) {
        cmd.status = Delivery.unknown;
      }
      rethrow;
    } finally {
      pending = null;
      if (!_closed && epoch == _epoch) {
        if (local) _archive(cmd, 'Bluetooth');
        save();
        if (!local) unawaited(sync());
      }
    }
  }

  Future<String?> send(Op a) async {
    if (pending != null) return 'Команда выполняется';
    if (!isDemo) {
      return v.online
          ? 'Модуль поддерживает только чтение данных.'
          : 'Нет связи с модулем';
    }
    final c = Command(a, v.vehicleId, DateTime.now());
    pending = c;
    try {
      await _demoCommands.submit(c);
      _archive(c, 'Демо');
      return c.error;
    } finally {
      pending = null;
      save();
    }
  }

  void _frame(Peripheral p, VehicleState state) {
    if (isDemo) return;
    final wasOnline = v.online;
    final previous = _device;
    preserveLocation(previous, state.data);
    _device = {
      ..._preserved(),
      'address': p.address,
      'moduleName': p.name,
      'moduleId': state.vehicleId,
      ...state.data,
    };
    if (!simulatedBoard && cloud == null && previous['moduleId'] == null) {
      unawaited(_restoreCloud());
    }
    if (!wasOnline) {
      log(14, 'Подключён модуль ${state.vehicleId}');
    } else {
      if (v.security != Security.unknown &&
          previous['security'] != Security.unknown.index &&
          previous['security'] != _device['security']) {
        final type = [0, 1, 8][v.security.index];
        log(type, events[type]);
      }
      for (final key in v.opened) {
        if (previous[key] == false) {
          log(
            key == doors[4]
                ? 3
                : key == doors[5]
                ? 4
                : 2,
            key,
          );
        }
      }
      save();
    }
  }

  void _lost() {
    if (isDemo) return;
    _device['online'] = false;
    log(13, 'Соединение с модулем завершено');
    if (session.error != null) _reconnect();
    unawaited(sync());
  }

  Future<void> switchMode(bool demo) async {
    if (pending != null || isDemo == demo || session.busy) return;
    _stop();
    if (!isDemo) await session.close();
    _device['online'] = false;
    session.devices.clear();
    session.error = null;
    _isDemo = demo;
    start();
    save();
  }

  Future<void> forget() async {
    if (isDemo || session.busy) return;
    final id = moduleId;
    if (pushEnabled) await setPush(false);
    if (id != null && RegExp(r'^nova-[0-9a-f]{12}$').hasMatch(id)) {
      await NovaCloud.forget(id);
    }
    _stop();
    await session.close();
    session.devices.clear();
    if (id != null) {
      await repo?.clearVoltage('bench:$id');
      await repo?.clearVoltage('device:$id');
    }
    _device = _newDevice(_device);
    save();
  }

  Future<void> connect(Peripheral p) async {
    if (isDemo ||
        pending != null ||
        savedAddress != null && savedAddress != p.address) {
      return;
    }
    await session.connect(p, moduleId);
  }

  void resume() {
    foreground = true;
    if (isDemo) {
      _tick();
    } else if (viaCloud) {
      unawaited(sync());
    } else if (v.online &&
        DateTime.now().difference(v.lastUpdated!).inSeconds >= 10) {
      unawaited(session.close(reason: 'Данные устарели. Подключитесь снова.'));
    }
  }

  void scenario(int i) {
    if (!isDemo || pending != null) return;
    d.addAll({
      ...VehicleState.defaults(),
      'end': null,
      'start': null,
      'cool': false,
      'fail': false,
      'reason': null,
    });
    if ([1, 3, 11, 12].contains(i)) {
      mock.engine(true, driver: i == 11, seconds: i == 12 ? 5 : null);
    }
    if (i == 1 || i == 3) d.addAll({'temp': 54, 'inside': 6});
    if (i == 2 || i == 3) d['security'] = 1;
    switch (i) {
      case 3:
        set(doors.first, true);
      case 4:
        set(doors[4], true);
      case 5:
        set(doors[5], true);
      case 6:
        set('fuel', 4);
      case 7:
        set('volts', 10.9);
      case 8:
        set('online', false);
      case 9:
        set('security', 2);
      case 10:
        d.addAll({
          'fail': true,
          'engine': 6,
          'reason': 'Сигнализация отклонила команду',
        });
      case 11:
        d.addAll({
          'speed': 54,
          'rpm': 2100,
          'gear': 'D',
          'currentGear': 3,
          'brake': false,
        });
      default:
        break;
    }
    save();
  }
}

final tabIndexProvider = StateProvider<int>((ref) => 0);
