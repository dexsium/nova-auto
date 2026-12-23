import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';
import 'data/services.dart';
import 'data/mock.dart';
import 'data/ble.dart';
import 'data/session.dart';
import 'domain/vehicle.dart';
export 'domain/vehicle.dart';

final provider = ChangeNotifierProvider<VehicleStateController>(
  (ref) => throw StateError('Нет хранилища'),
);

class VehicleStateController extends ChangeNotifier {
  final Json _demo;
  Json _device = {};
  bool _isDemo = true;
  bool get isDemo => _isDemo;
  Json get d => isDemo ? _demo : _device;
  String get badge => isDemo
      ? 'ДЕМО'
      : v.online
      ? 'BLE'
      : 'МОДУЛЬ';
  late final ModuleSession session;
  String? get savedAddress => _device['address'];
  String? get moduleId => _device['moduleId'];
  bool get canControl => isDemo && v.online;
  static const _shared = [
    'pin',
    'bio',
    'notify',
    'price',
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
    _device = _newDevice(_demo);
    session = ModuleSession(
      radio ?? BluetoothRadio(),
      _frame,
      _lost,
      notifyListeners,
    );
    _demo['updated'] ??= DateTime.now().toIso8601String();
  }
  void start() {
    if (!isDemo) return;
    mock.tick(DateTime.now());
    timer = Timer.periodic(
      const Duration(seconds: 1),
      (_) => mock.tick(DateTime.now()),
    );
  }

  @override
  void dispose() {
    timer?.cancel();
    session.dispose();
    super.dispose();
  }

  void save() {
    if (isDemo && v.online) {
      d['seen'] = DateTime.now().toIso8601String();
      d['updated'] = d['seen'];
    }
    final h = d['history'] as List;
    if (d['volts'] != null && (h.isEmpty || h.last != d['volts'])) {
      h.add(d['volts']);
      if (h.length > 100) h.removeAt(0);
    }
    repo?.save(snapshot());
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

  LatLng get point => LatLng(d['lat'], d['lon']);
  LatLng? get zone =>
      d['zoneLat'] == null ? null : LatLng(d['zoneLat'], d['zoneLon']);
  bool get within => zone != null && const Distance()(point, zone!) <= 500;
  void set(String key, dynamic value) {
    if (!isDemo && !_shared.contains(key) && !profile.containsKey(key)) return;
    final was = isDemo && within;
    if (_shared.contains(key) || profile.containsKey(key)) {
      _demo[key] = value;
      _device[key] = value;
    }
    d[key] = value;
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
    _device = {
      ..._newDevice(previous),
      'logs': previous['logs'],
      'history': previous['history'],
      'address': p.address,
      'moduleName': p.name,
      'moduleId': state.vehicleId,
      ...state.data,
    };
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
  }

  Future<void> switchMode(bool demo) async {
    if (pending != null || isDemo == demo || session.busy) return;
    timer?.cancel();
    if (!isDemo) await session.close();
    session.devices.clear();
    session.error = null;
    _isDemo = demo;
    if (demo) start();
    save();
  }

  Future<void> forget() async {
    if (isDemo || session.busy) return;
    await session.close();
    session.devices.clear();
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
    if (isDemo) {
      mock.tick(DateTime.now());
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
