import 'vehicle.dart';
import 'package:latlong2/latlong.dart';

bool validTrip(Json e) {
  bool validNumber(dynamic v) => v is num && v.isFinite && v >= 0;
  DateTime? date(dynamic v) => v is String ? DateTime.tryParse(v) : null;
  final a = date(e['start']), b = date(e['end']);
  return e['trip'] is int &&
      a != null &&
      b != null &&
      !b.isBefore(a) &&
      e['seconds'] is int &&
      [
        'seconds',
        'stopped',
        'km',
        'avg',
        'peak',
      ].every((k) => validNumber(e[k])) &&
      (e['litres'] == null || validNumber(e['litres']));
}

List<LatLng> previewPoints(Json row) {
  final raw = row['preview'];
  if (raw is! List) return [];
  return [
    for (final p in raw.take(24))
      if (p is List &&
          p.length == 2 &&
          p.first is num &&
          p.last is num &&
          (p.first as num).abs() <= 90 &&
          (p.last as num).abs() <= 180)
        LatLng(p.first.toDouble(), p.last.toDouble()),
  ];
}

class TripStats {
  final List<Json> trips;
  TripStats(this.trips);
  num get km => trips.fold<num>(0, (n, t) => n + t['km']);
  int get moving => trips.fold<int>(
    0,
    (n, t) =>
        n +
        ((t['seconds'] as int) - (t['stopped'] as num).round()).clamp(
          0,
          t['seconds'] as int,
        ),
  );
  num? get litres => trips.isEmpty || trips.any((e) => e['litres'] == null)
      ? null
      : trips.fold<num>(0, (n, t) => n + t['litres']);
  num? cost(num? price) =>
      price == null || price <= 0 || litres == null ? null : litres! * price;
}

List<Json> filterTrips(List<Json> rows, DateTime? start, DateTime? end) {
  final until = end == null ? null : DateTime(end.year, end.month, end.day + 1);
  return rows.where((row) {
    if (!validTrip(row)) return false;
    final date = DateTime.parse(row['start']).toLocal();
    return (start == null || !date.isBefore(start)) &&
        (until == null || date.isBefore(until));
  }).toList()..sort((a, b) => b['start'].compareTo(a['start']));
}
