import 'dart:math' as math;

import 'package:latlong2/latlong.dart';
import 'package:navora/features/navigation/route_models.dart';

/// Pure trip-progress math for the phone guidance bar and the car snapshot.
///
/// No I/O, no Flutter imports: the map, the nav banner and the car bridge all
/// derive progress from this one function so phone and car can never drift
/// (audit guards 1/2/12: shared state, no second implementation).
///
/// The nearest point on the route polyline is found by projecting the fix onto
/// every segment in a local planar frame (city-scale routes; the frame is
/// pinned at the route start so distances stay small). Off-route fixes snap to
/// the nearest segment; the result is always clamped to 0..1 and is never NaN.

/// Meters per degree of latitude (WGS84 mean, accurate enough for city routes).
const double _metersPerDegreeLat = 110574.0;

/// Meters per degree of longitude at the equator.
const double _metersPerDegreeLng = 111320.0;

/// Fraction of [route] completed at [position], clamped to 0..1.
///
/// - 0 at the route's first vertex, 1 at the destination (last vertex);
/// - monotonic as the position advances along the polyline;
/// - off-route fixes snap to the nearest segment midpoint projection;
/// - degenerate routes (empty, single vertex, zero length) and non-finite
///   positions return 0 instead of NaN/negative values.
double tripProgress(TripRoute route, LatLng position) {
  final points = route.points;
  if (points.length < 2) return 0.0;
  if (!position.latitude.isFinite || !position.longitude.isFinite) return 0.0;

  // Local planar frame pinned at the route start (small numbers, no
  // wrap-around surprises for city-scale routes).
  final reference = points.first;
  final cosLat = math
      .cos(reference.latitude * math.pi / 180)
      .abs()
      .clamp(1e-6, 1.0);
  final metersPerDegreeLng = _metersPerDegreeLng * cosLat;

  double x(LatLng point) =>
      (point.longitude - reference.longitude) * metersPerDegreeLng;
  double y(LatLng point) =>
      (point.latitude - reference.latitude) * _metersPerDegreeLat;

  final projected = <({double x, double y})>[
    for (final point in points) (x: x(point), y: y(point)),
  ];

  // Cumulative polyline length; the last entry is the total route length.
  final cumulative = <double>[0];
  for (var i = 1; i < projected.length; i++) {
    final dx = projected[i].x - projected[i - 1].x;
    final dy = projected[i].y - projected[i - 1].y;
    cumulative.add(cumulative.last + math.sqrt(dx * dx + dy * dy));
  }
  final total = cumulative.last;
  if (!total.isFinite || total <= 0) return 0.0;

  final target = (x: x(position), y: y(position));
  var bestDistanceSq = double.infinity;
  var bestAlongM = 0.0;
  for (var i = 0; i < projected.length - 1; i++) {
    final a = projected[i];
    final b = projected[i + 1];
    final dx = b.x - a.x;
    final dy = b.y - a.y;
    final lengthSq = dx * dx + dy * dy;
    var t = 0.0;
    if (lengthSq > 0) {
      t = ((target.x - a.x) * dx + (target.y - a.y) * dy) / lengthSq;
      t = t.clamp(0.0, 1.0);
    }
    final projectedX = a.x + dx * t;
    final projectedY = a.y + dy * t;
    final distanceSq = math.pow(target.x - projectedX, 2) +
        math.pow(target.y - projectedY, 2);
    if (distanceSq < bestDistanceSq) {
      bestDistanceSq = distanceSq.toDouble();
      bestAlongM = cumulative[i] + math.sqrt(lengthSq) * t;
    }
  }

  return (bestAlongM / total).clamp(0.0, 1.0);
}

/// Integer completion for the car snapshot: 0..100, honest 0 for non-finite
/// input (the car must never render NaN; audit guard 12).
int routeCompletionPercent(double progress) {
  if (!progress.isFinite) return 0;
  return (progress.clamp(0.0, 1.0) * 100).round();
}
