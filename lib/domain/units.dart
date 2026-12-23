import 'vehicle.dart';

class Units {
  final bool miles, fahrenheit, gallons;
  Units(Json settings)
    : miles = settings['miles'] == true,
      fahrenheit = settings['fahrenheit'] == true,
      gallons = settings['gallons'] == true;

  String _format(num n, int digits) =>
      n.toStringAsFixed(digits).replaceAll('.', ',');
  String distance(num? km, {int digits = 0, bool grouped = false}) {
    if (km == null) return '—';
    var s = _format(miles ? km / 1.609344 : km, digits);
    if (grouped) {
      s = s.replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+$)'), (m) => '${m[1]} ');
    }
    return '$s ${miles ? 'ми' : 'км'}';
  }

  String speed(num? kmh) => kmh == null ? '—' : '${distance(kmh)}/ч';
  String temperature(num? c, {bool signed = false}) {
    if (c == null) return '—';
    final value = (fahrenheit ? c * 1.8 + 32 : c).round();
    return '${signed && value > 0 ? '+' : ''}$value °${fahrenheit ? 'F' : 'C'}';
  }

  String fuel(num? l, {bool compact = false}) => l == null
      ? '—'
      : gallons
      ? '${_format(l / 3.785411784, 1)} гал США'
      : '${_format(l, compact && l == l.round() ? 0 : 1)} л';
  String consumption(num km, num? l) {
    if (l == null || km <= 0) return '—';
    return '${fuel(l * 100 * (miles ? 1.609344 : 1) / km)}/100 ${miles ? 'ми' : 'км'}';
  }
}
