import 'dart:math' as math;

import 'package:latlong2/latlong.dart';

/// Visible camera centre + zoom of the map viewport.
///
/// Written by `ConvoyMap` on camera idle and read by search/category code:
/// Photon/Nominatim results are biased to the camera and filtered to [box]
/// (Photon is not distance-sorted; the client fixes the ordering).
class MapViewport {
  final LatLng center;
  final double zoom;

  const MapViewport({required this.center, required this.zoom});

  ViewportBox get box => viewportBoxFor(center: center, zoom: zoom);
}

/// A rectangular WGS84 viewport box in degrees.
class ViewportBox {
  final double south;
  final double west;
  final double north;
  final double east;

  const ViewportBox({
    required this.south,
    required this.west,
    required this.north,
    required this.east,
  });

  bool contains(double lat, double lng) =>
      lat >= south && lat <= north && lng >= west && lng <= east;
}

/// Web-Mercator metres-per-pixel at [latitude] for `zoom`.
double metersPerPixel(double latitude, double zoom) =>
    156543.03392 *
    math.cos(latitude * math.pi / 180) /
    math.pow(2, zoom).toDouble();

/// Derives the visible degree box around [center] at [zoom].
///
/// [widthPx]/[heightPx] default to a portrait phone viewport (used when the
/// native map size is unavailable, e.g. unit tests). Latitude is clamped to
/// the MapLibre-renderable range.
ViewportBox viewportBoxFor({
  required LatLng center,
  required double zoom,
  double widthPx = 400,
  double heightPx = 800,
}) {
  final mpp = metersPerPixel(center.latitude, zoom);
  const metersPerDegreeLat = 111320.0;
  final halfHeightM = mpp * heightPx / 2;
  final halfWidthM = mpp * widthPx / 2;
  final dLat = halfHeightM / metersPerDegreeLat;
  final cosLat = math.cos(center.latitude * math.pi / 180).abs().clamp(0.01, 1.0);
  final dLng = halfWidthM / (metersPerDegreeLat * cosLat);
  return ViewportBox(
    south: (center.latitude - dLat).clamp(-85.0, 85.0),
    west: center.longitude - dLng,
    north: (center.latitude + dLat).clamp(-85.0, 85.0),
    east: center.longitude + dLng,
  );
}
