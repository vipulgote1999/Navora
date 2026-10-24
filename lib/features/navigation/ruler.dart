import 'dart:math' as math;

import 'package:latlong2/latlong.dart';

/// Mean Earth radius (IUGG) in metres — the haversine constant.
const double earthRadiusM = 6371008.8;

/// Great-circle distance between [a] and [b] in metres (haversine).
///
/// Pure and dependency-light so the ruler is testable without the map (OM
/// Ruler parity). Matches latlong2's [Distance] model — never a second map
/// projection.
double rulerDistanceM(LatLng a, LatLng b) {
  final lat1 = a.latitude * math.pi / 180;
  final lat2 = b.latitude * math.pi / 180;
  final dLat = lat2 - lat1;
  final dLng = (b.longitude - a.longitude) * math.pi / 180;
  final h = math.sin(dLat / 2) * math.sin(dLat / 2) +
      math.cos(lat1) * math.cos(lat2) * math.sin(dLng / 2) * math.sin(dLng / 2);
  return 2 * earthRadiusM * math.asin(math.min(1, math.sqrt(h)));
}

/// Initial compass bearing from [a] to [b], 0..360 degrees.
double rulerBearingDeg(LatLng a, LatLng b) {
  final lat1 = a.latitude * math.pi / 180;
  final lat2 = b.latitude * math.pi / 180;
  final dLng = (b.longitude - a.longitude) * math.pi / 180;
  final y = math.sin(dLng) * math.cos(lat2);
  final x = math.cos(lat1) * math.sin(lat2) -
      math.sin(lat1) * math.cos(lat2) * math.cos(dLng);
  final deg = math.atan2(y, x) * 180 / math.pi;
  return (deg + 360) % 360;
}

/// Great-circle midpoint between [a] and [b].
LatLng rulerMidpoint(LatLng a, LatLng b) {
  final lat1 = a.latitude * math.pi / 180;
  final lat2 = b.latitude * math.pi / 180;
  final dLng = (b.longitude - a.longitude) * math.pi / 180;
  final bx = math.cos(lat2) * math.cos(dLng);
  final by = math.cos(lat2) * math.sin(dLng);
  final lat = math.atan2(
    math.sin(lat1) + math.sin(lat2),
    math.sqrt((math.cos(lat1) + bx) * (math.cos(lat1) + bx) + by * by),
  );
  final lng =
      a.longitude * math.pi / 180 + math.atan2(by, math.cos(lat1) + bx);
  return LatLng(lat * 180 / math.pi, lng * 180 / math.pi);
}

/// Hides hostile/absent values behind an honest readout instead of NaN.
String formatRulerDistance(double meters) {
  if (!meters.isFinite || meters <= 0) return '0 m';
  if (meters < 1000) return '${meters.round()} m';
  return '${(meters / 1000).toStringAsFixed(2)} km';
}

/// A measured segment between two tapped ruler points.
class RulerMeasurement {
  final LatLng a;
  final LatLng b;

  const RulerMeasurement({required this.a, required this.b});

  double get distanceM => rulerDistanceM(a, b);
  double get bearingDeg => rulerBearingDeg(a, b);
  LatLng get midpoint => rulerMidpoint(a, b);

  /// Human readout shown on the map label / ruler bar.
  String get label => formatRulerDistance(distanceM);

  /// Measurement for tapped [points]; null until exactly two points exist.
  static RulerMeasurement? fromPoints(List<LatLng> points) {
    if (points.length < 2) return null;
    return RulerMeasurement(a: points[0], b: points[1]);
  }
}
