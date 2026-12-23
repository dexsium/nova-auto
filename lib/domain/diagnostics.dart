import 'dart:convert';
import 'vehicle.dart';

const descriptions = {
  'P0300': 'Пропуски зажигания в нескольких цилиндрах',
  'P0700': 'Блок управления АКПП сообщил об ошибке',
  'P0562': 'Низкое напряжение бортовой сети',
  'P0715': 'Ошибка цепи датчика оборотов входного вала АКПП',
  'P0118': 'Высокий уровень сигнала датчика температуры охлаждающей жидкости',
  'ENGINE': 'Модуль сообщил об ошибке двигателя без кода',
  'AT': 'Модуль сообщил об ошибке АКПП без кода',
};
List<String>? parseCodes(Object? raw) {
  if (raw is! String || raw.length > 191) return null;
  if (raw.isEmpty) return [];
  final codes = raw.split(',');
  return codes.every((s) => RegExp(r'^[PCBU][0-3][0-9A-F]{3}$').hasMatch(s))
      ? codes.toSet().toList()
      : null;
}

void trackFaults(Json d, {required bool demo}) {
  final at = d['updated'];
  if (at is! String || d['online'] != true) return;
  final codes = <String, bool>{};
  final history = (d['faultHistory'] ??= []) as List;
  final dtc = d['codes'];
  if (dtc is List) {
    for (final row in history.whereType<Json>()) {
      if (!['ENGINE', 'AT'].contains(row['code'])) codes[row['code']] = false;
    }
    for (final code in dtc.whereType<String>()) {
      codes[code] = true;
    }
  }
  if (d['fault'] is bool) codes[demo ? 'P0300' : 'ENGINE'] = d['fault'];
  if (d['transFault'] is bool) codes[demo ? 'P0700' : 'AT'] = d['transFault'];
  for (final entry in codes.entries) {
    final open = history
        .whereType<Json>()
        .where((e) => e['code'] == entry.key && e['end'] == null)
        .firstOrNull;
    if (entry.value && open == null) {
      history.insert(0, <String, dynamic>{'code': entry.key, 'start': at});
    } else if (!entry.value &&
        open != null &&
        !DateTime.parse(at).isBefore(DateTime.parse(open['start']))) {
      open['end'] = at;
    }
  }
  while (history.length > 500) {
    final i = history.lastIndexWhere((e) => e['end'] != null);
    if (i < 0) break;
    history.removeAt(i);
  }
}

void preserveLocation(Json old, Json next) {
  if (next['id'] != old['id'] ||
      next['simulation'] != old['simulation'] ||
      old['lat'] == null ||
      old['lon'] == null ||
      next['fix'] == true) {
    return;
  }
  final at = VehicleState(old).reading<num>('lat').updated;
  if (at == null) return;
  final fresh = VehicleState(next).reading<num>('lat').updated;
  if (next['lat'] != null && fresh != null && fresh.isAfter(at)) return;
  final meta = next['metadata'] ??= <String, dynamic>{};
  for (final k in ['lat', 'lon']) {
    next[k] = old[k];
    meta[k] = <String, dynamic>{
      'updated': at.toIso8601String(),
      'source': 'gnss',
      'fresh': false,
      'ttl': 75,
    };
  }
  next['fix'] = false;
  next['gpsAge'] = DateTime.now().difference(at).inSeconds.clamp(0, 4294967295);
}

String diagnosticReport(Json d) {
  final safe = <String, dynamic>{
    'format': 1,
    'created': DateTime.now().toUtc().toIso8601String(),
    'channel': d['transport'],
    'simulation': d['simulation'] == true || d['transport'] == 'demo',
    'readings': {
      for (final k in [
        'volts',
        'backup',
        'temp',
        'oil',
        'intake',
        'throttle',
        'load',
        'rate',
        'dbm',
        'sat',
        'accuracy',
        'gpsAge',
        'rpm',
        'currentGear',
        'speed',
        'humidity',
        'uptime',
      ])
        if (d[k] is num) k: d[k],
    },
    'faults': d['faultHistory'] ?? [],
    'events': [
      for (final e in (d['logs'] as List).whereType<Json>())
        <String, dynamic>{
          'time': e['time'],
          'category':
              e['type'] is int && e['type'] >= 0 && e['type'] < events.length
              ? events[e['type']]
              : 'Модуль',
          if (e['service'] != null &&
              RegExp(r'^[A-Z_]{1,16}$').hasMatch(e['service']))
            'service': e['service'],
          if (e['reason'] != null &&
              RegExp(r'^[a-z_]{1,48}$').hasMatch(e['reason']))
            'reason': e['reason'],
          if (e['durationMs'] is int) 'durationMs': e['durationMs'],
        },
    ],
  };
  return const JsonEncoder.withIndent('  ').convert(safe);
}
