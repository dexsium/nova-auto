import 'dart:convert';
import 'dart:io';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:sqflite/sqflite.dart';
import '../domain/vehicle.dart';

class VehicleRepository {
  final Database db;
  VehicleRepository(this.db);
  static const createVoltage =
      'CREATE TABLE IF NOT EXISTS voltage (unit TEXT,slot INTEGER,lo REAL,hi REAL,total REAL,n INTEGER,PRIMARY KEY(unit,slot))';
  static const insertVoltage =
      'INSERT INTO voltage VALUES(?,?,?,?,?,1) ON CONFLICT(unit,slot) DO UPDATE SET lo=min(lo,excluded.lo),hi=max(hi,excluded.hi),total=total+excluded.total,n=n+1';
  static const queryVoltage =
      'SELECT (slot/?)*? AS time, min(lo) AS lo,max(hi) AS hi,sum(total)/sum(n) AS avg,sum(n) AS n FROM voltage WHERE unit=? AND slot>=? GROUP BY 1 ORDER BY 1';
  static Future<VehicleRepository> open() async => VehicleRepository(
    await openDatabase(
      'nova.db',
      version: 2,
      onCreate: (db, _) async {
        await db.execute('CREATE TABLE demo(id INTEGER PRIMARY KEY,body TEXT)');
        await db.execute(createVoltage);
      },
      onUpgrade: (db, old, version) => db.execute(createVoltage),
    ),
  );
  int? _purged;
  Future<void> record(String unit, int time, num v) async {
    final slot = time ~/ 300 * 300;
    if (_purged != slot) {
      _purged = slot;
      await db.delete(
        'voltage',
        where: 'slot<?',
        whereArgs: [slot - 30 * 86400],
      );
    }
    await db.rawInsert(insertVoltage, [unit, slot, v, v, v]);
  }

  Future<List<Json>> voltage(String unit, int days) {
    final width = days == 1
        ? 300
        : days == 7
        ? 1800
        : 7200;
    return db.rawQuery(queryVoltage, [
      width,
      width,
      unit,
      DateTime.now().millisecondsSinceEpoch ~/ 1000 - days * 86400 - 299,
    ]);
  }

  Future<void> clearVoltage(String unit) async {
    await db.delete('voltage', where: 'unit=?', whereArgs: [unit]);
  }

  Future<Json?> load() async {
    final rows = await db.query('demo');
    return rows.isEmpty ? null : jsonDecode(rows.first['body'] as String);
  }

  Future<void> save(Json state) async {
    await db.insert('demo', {
      'id': 1,
      'body': jsonEncode(state),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }
}

class NotificationService {
  final plugin = FlutterLocalNotificationsPlugin();
  Future<void> init() async {
    await plugin.initialize(
      const InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher'),
        iOS: DarwinInitializationSettings(
          requestAlertPermission: false,
          requestBadgePermission: false,
          requestSoundPermission: false,
        ),
      ),
    );
  }

  Future<bool> request() async {
    if (Platform.isIOS) {
      return await plugin
              .resolvePlatformSpecificImplementation<
                IOSFlutterLocalNotificationsPlugin
              >()
              ?.requestPermissions(alert: true, badge: true, sound: true) ??
          false;
    }
    return await plugin
            .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin
            >()
            ?.requestNotificationsPermission() ??
        false;
  }

  Future<void> send(int id, String body, {required bool demo}) => plugin.show(
    id,
    demo ? 'Nova Auto · Демо' : 'Nova Auto',
    body,
    const NotificationDetails(
      android: AndroidNotificationDetails(
        'car',
        'Автомобиль',
        importance: Importance.high,
      ),
      iOS: DarwinNotificationDetails(),
    ),
  );
}

abstract interface class VehicleTransport {
  Future<VehicleState> read();
  Future<void> execute(Command command);
}

class ConnectionManager {
  final VehicleTransport transport;
  ConnectionManager(this.transport);
  static ConnectionManager? select({
    VehicleTransport? ble,
    VehicleTransport? cloud,
  }) {
    final selected = ble ?? cloud;
    return selected == null ? null : ConnectionManager(selected);
  }
}

class VehicleCommandService {
  final ConnectionManager connection;
  bool busy = false;
  VehicleCommandService(this.connection);
  Future<void> submit(Command c) async {
    if (busy) throw StateError('Команда уже выполняется');
    busy = true;
    try {
      await connection.transport.execute(c);
    } finally {
      busy = false;
    }
  }
}
