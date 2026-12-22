import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';
import 'data/services.dart';
import 'data/mock.dart';
import 'domain/vehicle.dart';
export 'domain/vehicle.dart';

final provider = ChangeNotifierProvider<VehicleStateController>(
  (ref) => throw StateError('Нет хранилища'),
);

class VehicleStateController extends ChangeNotifier {
  final Json d;
  final VehicleRepository? repo;
  final NotificationService? notifications;
  late final mock = MockVehicleTransport(d, log, save);
  late final commands = VehicleCommandService(ConnectionManager(mock));
  VehicleState get v => VehicleState(d);
  Timer? timer;
  Command? pending;
  VehicleStateController([Json? saved, this.repo, this.notifications])
    : d =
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
    if (saved == null) save();
  }
  void start() {
    mock.tick(DateTime.now());
    timer = Timer.periodic(
      const Duration(seconds: 1),
      (_) => mock.tick(DateTime.now()),
    );
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  void save() {
    if (v.online) {
      d['seen'] = DateTime.now().toIso8601String();
      d['updated'] = d['seen'];
    }
    final h = d['history'] as List;
    if (h.last != d['volts']) {
      h.add(d['volts']);
      if (h.length > 100) h.removeAt(0);
    }
    repo?.save(d);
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
      notifications?.send(type, text);
    }
    save();
  }

  LatLng get point => LatLng(d['lat'], d['lon']);
  LatLng? get zone =>
      d['zoneLat'] == null ? null : LatLng(d['zoneLat'], d['zoneLon']);
  bool get within => zone != null && const Distance()(point, zone!) <= 500;
  void set(String key, dynamic value) {
    final was = within;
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
    final c = Command(a, v.vehicleId, DateTime.now());
    pending = c;
    try {
      await commands.submit(c);
      return c.error;
    } finally {
      pending = null;
      save();
    }
  }

  void scenario(int i) {
    if (pending != null) return;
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
