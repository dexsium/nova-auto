import 'dart:convert';
import 'dart:io';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:sqflite/sqflite.dart';
import 'package:dio/dio.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import '../domain/vehicle.dart';

class VehicleRepository {
  final Database db;
  VehicleRepository(this.db);
  static Future<VehicleRepository> open() async => VehicleRepository(
    await openDatabase(
      'nova.db',
      version: 1,
      onCreate: (db, _) =>
          db.execute('CREATE TABLE demo(id INTEGER PRIMARY KEY,body TEXT)'),
    ),
  );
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

  Future<void> send(int id, String body) => plugin.show(
    id,
    'Nova Auto · Демо',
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

class CloudVehicleTransport implements VehicleTransport {
  final Dio client;
  final WebSocketChannel channel;
  CloudVehicleTransport(this.client, this.channel);
  Stream<VehicleState> get updates =>
      channel.stream.map((s) => VehicleState(jsonDecode(s)));
  @override
  Future<VehicleState> read() async =>
      VehicleState((await client.get<Json>('/vehicle')).data!);
  @override
  Future<void> execute(Command command) async =>
      throw UnsupportedError('Физические команды отключены');
}

class BleVehicleTransport implements VehicleTransport {
  final Future<Json> Function() readPaired;
  BleVehicleTransport(this.readPaired);
  @override
  Future<VehicleState> read() async => VehicleState(await readPaired());
  @override
  Future<void> execute(Command command) async =>
      throw UnsupportedError('Не настроена привязка ESP32');
}

class ConnectionManager {
  final VehicleTransport transport;
  ConnectionManager(this.transport);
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
