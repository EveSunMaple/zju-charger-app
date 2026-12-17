import 'dart:math' as math;

import 'geo.dart';

const double _a = 6378245.0;
const double _ee = 0.00669342162296594323;

bool _outsideChina(double lat, double lon) {
  return lon < 72.004 || lon > 137.8347 || lat < 0.8293 || lat > 55.8271;
}

double _transformLat(double x, double y) {
  var result =
      -100 +
      2 * x +
      3 * y +
      0.2 * y * y +
      0.1 * x * y +
      0.2 * math.sqrt(x.abs());
  result +=
      (20 * math.sin(6 * x * math.pi) + 20 * math.sin(2 * x * math.pi)) * 2 / 3;
  result +=
      (20 * math.sin(y * math.pi) + 40 * math.sin(y / 3 * math.pi)) * 2 / 3;
  result +=
      (160 * math.sin(y / 12 * math.pi) + 320 * math.sin(y * math.pi / 30)) *
      2 /
      3;
  return result;
}

double _transformLon(double x, double y) {
  var result =
      300 + x + 2 * y + 0.1 * x * x + 0.1 * x * y + 0.1 * math.sqrt(x.abs());
  result +=
      (20 * math.sin(6 * x * math.pi) + 20 * math.sin(2 * x * math.pi)) * 2 / 3;
  result +=
      (20 * math.sin(x * math.pi) + 40 * math.sin(x / 3 * math.pi)) * 2 / 3;
  result +=
      (150 * math.sin(x / 12 * math.pi) + 300 * math.sin(x / 30 * math.pi)) *
      2 /
      3;
  return result;
}

/// Converts the WGS-84 coordinates returned by phone GPS to GCJ-02.
///
/// The station catalogue and AMap navigation links use GCJ-02 (Gaode)
/// coordinates. Mixing both systems directly shifts distances by hundreds of
/// metres in China, so every live fix goes through this conversion first.
GeoPoint wgs84ToGcj02(double lat, double lon) {
  if (_outsideChina(lat, lon)) return GeoPoint(lat, lon);
  var dLat = _transformLat(lon - 105, lat - 35);
  var dLon = _transformLon(lon - 105, lat - 35);
  final radLat = lat / 180 * math.pi;
  var magic = math.sin(radLat);
  magic = 1 - _ee * magic * magic;
  final sqrtMagic = math.sqrt(magic);
  dLat = (dLat * 180) / ((_a * (1 - _ee)) / (magic * sqrtMagic) * math.pi);
  dLon = (dLon * 180) / (_a / sqrtMagic * math.cos(radLat) * math.pi);
  return GeoPoint(lat + dLat, lon + dLon);
}
