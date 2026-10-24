import 'package:flutter/widgets.dart';
import 'package:maplibre_gl/maplibre_gl.dart' show LatLng, LatLngBounds;

/// Pure camera-fit math for route framing (W0-1).
///
/// Everything here is deterministic arithmetic on coordinates and viewport
/// geometry — no controller, no platform channel — so the framing behaviour
/// is unit-testable in `flutter test` (a MapLibre platform view cannot pump).
/// [ConvoyMap] feeds the result into `animateCamera`.

/// Smallest lat/lng span (degrees) a fit leaves around a single point, so the
/// returned bounds are never degenerate (Maplibre asserts SW <= NE and a
/// zero-size box would fit at max zoom).
const double _minSpanDeg = 0.001;

/// Gap between the bottom sheet's top edge and a control sitting above it.
const double _recenterGap = 48.0;

/// Highest a bottom-anchored control may sit, as a share of the viewport —
/// keeps it on-screen on short windows.
const double _maxInsetShare = 0.75;

/// Bounds framing [points] inside a viewport with [padding] kept clear.
///
/// Returns null when [points] is empty. Every input point is guaranteed to be
/// inside the result. The returned box is expanded beyond the raw data
/// extremes so the route occupies only the padded (usable) region; the box is
/// also shifted towards the larger padding side, so a tall bottom sheet pushes
/// the framed route up rather than letting it hide behind the sheet.
///
/// Degrades to the raw data extremes when the padding leaves no usable area
/// (e.g. padding larger than the viewport) — framing is always better than
/// null/NaN for a visible route.
LatLngBounds? fitBoundsFor(
  List<LatLng> points, {
  required Size viewport,
  required EdgeInsets padding,
}) {
  if (points.isEmpty) return null;

  var minLat = points.first.latitude;
  var maxLat = points.first.latitude;
  var minLng = points.first.longitude;
  var maxLng = points.first.longitude;
  for (final point in points) {
    if (point.latitude < minLat) minLat = point.latitude;
    if (point.latitude > maxLat) maxLat = point.latitude;
    if (point.longitude < minLng) minLng = point.longitude;
    if (point.longitude > maxLng) maxLng = point.longitude;
  }

  // One point (or a collinear cluster) still needs a real box to frame.
  if (maxLat - minLat < _minSpanDeg) {
    final centre = (minLat + maxLat) / 2;
    minLat = centre - _minSpanDeg / 2;
    maxLat = centre + _minSpanDeg / 2;
  }
  if (maxLng - minLng < _minSpanDeg) {
    final centre = (minLng + maxLng) / 2;
    minLng = centre - _minSpanDeg / 2;
    maxLng = centre + _minSpanDeg / 2;
  }

  final usableWidth = viewport.width - padding.horizontal;
  final usableHeight = viewport.height - padding.vertical;
  final canPad = viewport.width.isFinite &&
      viewport.height.isFinite &&
      viewport.width > 0 &&
      viewport.height > 0 &&
      usableWidth > 0 &&
      usableHeight > 0;
  if (!canPad) {
    return LatLngBounds(
      southwest: LatLng(minLat, minLng),
      northeast: LatLng(maxLat, maxLng),
    );
  }

  // Scale the data span by viewport/usable: the data then fills exactly the
  // padded region, leaving padding on every side.
  final latSpan = (maxLat - minLat) * viewport.height / usableHeight;
  final lngSpan = (maxLng - minLng) * viewport.width / usableWidth;

  // Asymmetric padding moves the region's centre off the viewport centre by
  // half the difference; compensate so the data lands in the usable region.
  final shiftLat =
      (padding.top - padding.bottom) / 2 * latSpan / viewport.height;
  final shiftLng =
      (padding.left - padding.right) / 2 * lngSpan / viewport.width;
  final centreLat = (minLat + maxLat) / 2 - shiftLat;
  final centreLng = (minLng + maxLng) / 2 - shiftLng;

  return LatLngBounds(
    southwest: LatLng(centreLat - latSpan / 2, centreLng - lngSpan / 2),
    northeast: LatLng(centreLat + latSpan / 2, centreLng + lngSpan / 2),
  );
}

/// Bottom offset (logical pixels) for a control that must clear the bottom
/// sheet's peek top edge, e.g. the guidance Re-center pill.
///
/// [sheetPeekFraction] is the sheet's resting height as a share of the
/// viewport (the TripVibeSheet `initialChildSize`: 0.32 while navigating,
/// 0.22 in explore) and [sheetViewportHeight] the viewport height. Replaces
/// the hard-coded `384` offset, which was wrong on every device whose sheet
/// peek or viewport height differed from the one it was measured on.
///
/// Pure: clamps to the 48 dp floor and to 75% of the viewport so the result is
/// always a usable, on-screen offset. Never NaN/infinite.
double recenterBottomInset(double sheetPeekFraction, double sheetViewportHeight) {
  final height =
      sheetViewportHeight.isFinite && sheetViewportHeight > 0
          ? sheetViewportHeight
          : 0.0;
  final fraction = sheetPeekFraction.isFinite
      ? sheetPeekFraction.clamp(0.0, 1.0).toDouble()
      : 0.0;
  final inset = fraction * height + _recenterGap;
  final maxInset = height * _maxInsetShare;
  final upper = maxInset < _recenterGap ? _recenterGap : maxInset;
  return inset.clamp(_recenterGap, upper).toDouble();
}

/// One route-frame request: the bounds to frame plus the exact points they
/// were derived from.
///
/// Recorded by [ConvoyMap] once per route signature into
/// `routeFitProvider`; that provider is also the test seam for the
/// placeholder canvas (no native camera exists in widget tests).
@immutable
class RouteFit {
  const RouteFit({required this.bounds, required this.points});

  /// Geographic box to frame (already padded).
  final LatLngBounds bounds;

  /// Route polyline the box was computed from, in draw order.
  final List<LatLng> points;
}
