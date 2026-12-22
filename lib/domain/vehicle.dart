typedef Json = Map<String, dynamic>;

enum Engine {
  off,
  sending,
  starting,
  running,
  warming,
  stopping,
  error,
  unknown,
}

enum Start { remote, driver, unknown }

enum Security { armed, open, alarm, unknown }

enum Op { arm, disarm, start, stop, extend, status, gps, diagnostics, trunk }

enum Delivery {
  created,
  sending,
  delivered,
  executing,
  done,
  rejected,
  expired,
  unknown,
}

class Command {
  static int sequence = 0;
  final Op action;
  final String vehicleId;
  final DateTime created;
  late final id = '${created.microsecondsSinceEpoch}-${sequence++}';
  late final expires = created.add(const Duration(seconds: 10));
  Delivery status = Delivery.created;
  DateTime? receipt, result;
  String? error;
  Command(this.action, this.vehicleId, this.created);
}

const doors = [
  'Открыта водительская дверь',
  'Открыта передняя пассажирская дверь',
  'Открыта задняя левая дверь',
  'Открыта задняя правая дверь',
  'Открыт багажник',
  'Открыт капот',
  'Открыта дверь',
];
const events = [
  'Постановка на охрану',
  'Снятие с охраны',
  'Открытие дверей',
  'Открытие багажника',
  'Открытие капота',
  'Удар',
  'Наклон',
  'Перемещение',
  'Тревога',
  'Низкое напряжение АКБ',
  'Низкий уровень топлива',
  'Запуск двигателя',
  'Остановка двигателя',
  'Потеря связи',
  'Восстановление связи',
  'Ошибка запуска',
  'Геозона',
];
const scenarios = [
  'Под охраной',
  'Прогрев под охраной',
  'Снято с охраны',
  'Водительская дверь',
  'Багажник',
  'Капот',
  'Мало топлива',
  'Низкий заряд АКБ',
  'Нет связи',
  'Тревога',
  'Неудачный автозапуск',
  'В движении',
  'Конец прогрева',
];
const profile = {
  'Название': 'LADA Granta',
  'Марка': 'LADA',
  'Модель': 'Granta',
  'Год': '2013',
  'Цвет': 'Серебристый металлик',
  'Номер': '',
  'Двигатель': '1,6 л • 16V • 98 л.с.',
  'АКПП': 'Jatco JF414E • 4',
  'Сигнализация': 'StarLine A91',
  'Кузов': 'Седан ВАЗ-2190',
};

class VehicleCapabilities {
  final Set<String> fields;
  VehicleCapabilities(this.fields);
  bool supports(String field) => fields.contains(field);
}

class Reading<T> {
  final T? value;
  final DateTime? updated;
  final String source;
  final bool supported;
  Reading(this.value, this.updated, this.source, this.supported);
  bool fresh(DateTime now) =>
      updated != null && now.difference(updated!).inSeconds < 60;
}

class VehicleState {
  final Json data;
  VehicleState(this.data);
  static Json defaults() => {
    'id': 'granta-2013',
    'online': true,
    'security': 0,
    'engine': 0,
    'source': 2,
    'fuel': 32,
    'temp': -12,
    'inside': -8,
    'oil': -10,
    'volts': 12.7,
    'speed': 0,
    'rpm': 0,
    'gear': 'P',
    'signal': 4,
    'lat': 54.9848,
    'lon': 73.3682,
    'lights': false,
    'odo': 156284,
    'range': 385,
    'brake': true,
    'sat': 12,
    'heading': 45,
    'accuracy': 7,
    'network': '4G',
    'firmware': 'Demo 1.0',
    'outside': -15,
    'currentGear': 0,
    'fault': false,
    'transFault': false,
    for (final d in doors) d: false,
  };
  String get vehicleId => data['id'];
  bool get online => data['online'] == true;
  Engine get engine => Engine.values[data['engine'] ?? 7];
  Start get start => Start.values[data['source'] ?? 2];
  Security get security => Security.values[data['security'] ?? 3];
  bool get running => [Engine.running, Engine.warming].contains(engine);
  List<String> get opened => doors.where((d) => data[d] == true).toList();
  DateTime? get stopAt => DateTime.tryParse(data['end'] ?? '');
  int remaining(DateTime now) =>
      ((stopAt?.difference(now).inMilliseconds ?? 0) / 1000).ceil().clamp(
        0,
        86400,
      );
  double? fuel(num capacity) => data['fuel'] == null || capacity <= 0
      ? null
      : (data['fuel'] / capacity).clamp(0.0, 1.0).toDouble();
  String? block(Op a) {
    if (!online) return 'Нет связи с автомобилем';
    if (security == Security.unknown ||
        engine == Engine.unknown ||
        data['speed'] != 0 ||
        data['gear'] != 'P') {
      return 'Требуется остановка и положение P';
    }
    if (a == Op.start) {
      if (![Engine.off, Engine.error].contains(engine) ||
          data['brake'] != true ||
          security == Security.alarm) {
        return 'Не выполнены условия запуска';
      }
      if (data[doors[5]] != false) return 'Проверьте капот';
      if ((data['volts'] ?? 0) < 11.5) return 'Недостаточное напряжение АКБ';
    }
    if ([Op.stop, Op.extend].contains(a) &&
        (!running || start != Start.remote)) {
      return 'Нет дистанционного прогрева';
    }
    if (a == Op.arm && opened.isNotEmpty) return opened.first;
    return null;
  }
}
