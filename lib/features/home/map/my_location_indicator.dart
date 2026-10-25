import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';
import 'package:navora/features/sensors/sensor_models.dart';

/// Google-Maps-style "my location" direction beam (2026-10-25).
///
/// Google replaced the blue-dot arrow with a *shining blue beam* — a
/// flashlight-like cone that points where the phone faces and whose **width
/// encodes compass accuracy** (wider = less calibrated, from Google's own
/// announcement; Geoawesome 2016 write-up; Google Support calibration thread).
/// The beam is driven by the fused sensor heading, so it rotates immediately
/// with the device instead of waiting for a GPS fix.
///
/// Everything here is pure/visual (PNG generation + math): no map controller,
/// so it is unit-testable and deterministic.

/// Base colour (Google Maps blue #4285F4).
const int myLocationBeamArgb = 0xFF4285F4;

/// Beam sweep (degrees) by compass accuracy: a high-accuracy compass draws a
/// narrow, confident beam; a poor/uncalibrated one draws a wide, fuzzy one.
double headingBeamSweepDeg(CompassAccuracy? accuracy) => switch (accuracy) {
      CompassAccuracy.high => 34,
      CompassAccuracy.medium => 56,
      CompassAccuracy.low => 82,
      CompassAccuracy.unreliable => 100,
      null => 56,
    };

/// Runtime image name for [accuracy]'s beam width.
///
/// One image per width bucket: MapLibre style images live on the style, so a
/// width change must select a different installed image rather than mutate one.
String headingBeamImageName(CompassAccuracy? accuracy) =>
    'navora-beam-${headingBeamSweepDeg(accuracy).round()}';

/// Whether the explore-mode beam should render.
///
/// Google shows the beam only on the blue dot (not in turn-by-turn guidance,
/// where the arrow expresses travel direction) and only when a compass
/// direction is actually known. A device without a magnetometer gets the dot
/// and accuracy circle but no invented direction.
bool showHeadingBeam({
  required bool navigating,
  required bool hasHeading,
  required bool compassAvailable,
}) =>
    !navigating && hasHeading && compassAvailable;

/// Beam size (MapLibre `iconSize`) for the current zoom.
///
/// The 256 px beam is anchored at its apex; ~90 px on screen at street zoom
/// and shrinking when zoomed out so it never dominates the map.
double headingBeamIconSize(double zoom) {
  final z = zoom.isFinite ? zoom.clamp(8.0, 22.0).toDouble() : 16.0;
  return (0.16 + (z - 12.0) * 0.055).clamp(0.16, 0.68).toDouble();
}

/// Smoothed heading for the beam/arrow rotation.
///
/// Sensor samples arrive at ~10-20 Hz; a light low-pass avoids a jittery beam
/// without the lag of the camera's slower smoothing. First sample is taken
/// verbatim (no ramp from north).
double nextVisualHeadingDeg({
  required double nextDeg,
  double? previousDeg,
  double alpha = 0.45,
}) {
  if (!nextDeg.isFinite) return previousDeg ?? 0;
  final next = ((nextDeg % 360) + 360) % 360;
  if (previousDeg == null || !previousDeg.isFinite) return next;
  final a = alpha.clamp(0.05, 1.0).toDouble();
  var delta = next - previousDeg;
  if (delta > 180) delta -= 360;
  if (delta < -180) delta += 360;
  return (((previousDeg + delta * a) % 360) + 360) % 360;
}

/// On-screen beam length in logical pixels (Google Maps reads ~4 dot
/// diameters). The controller converts it to metres with the live
/// metres-per-pixel at the current fix.
const double headingBeamLogicalLengthPx = 110;

/// Physical beam length (metres) at [zoom].
///
/// Sized for a constant on-screen beam (~60 logical px): at street zoom
/// (z14, ~9 m per logical px near Pune) that is ~540 m; each zoom step halves
/// it, and it is clamped so it never becomes a sub-pixel sliver or a smear.
double headingBeamLengthM(double zoom) {
  final z = zoom.isFinite ? zoom.clamp(8.0, 22.0).toDouble() : 14.0;
  return (540.0 * math.pow(2.0, 14.0 - z)).clamp(2.0, 8000.0).toDouble();
}

/// Beam polygon ring in geographic coordinates (degrees).
///
/// Apex at [center]; the arc spans [sweepDeg] centred on [headingDeg] at
/// [lengthM]. Rendered as a translucent fill (MapLibre symbol images are
/// collision-tested and get hidden by any overlapping pin at the same fix — a
/// fill has no placement collision, so the beam is always visible).
List<LatLng> headingBeamRing({
  required LatLng center,
  required double headingDeg,
  required double sweepDeg,
  required double lengthM,
  int segments = 14,
}) {
  const distance = Distance();
  final sweep = sweepDeg.clamp(10.0, 120.0).toDouble();
  final length = lengthM.isFinite ? lengthM.clamp(0.5, 5000.0).toDouble() : 60.0;
  final heading = headingDeg.isFinite ? headingDeg : 0.0;
  final n = segments < 2 ? 2 : segments;
  final ring = <LatLng>[center];
  for (var i = 0; i <= n; i++) {
    final bearing = heading - sweep / 2 + sweep * i / n;
    ring.add(distance.offset(center, length, bearing));
  }
  ring.add(center);
  return List<LatLng>.unmodifiable(ring);
}

/// Renders the translucent direction beam as PNG bytes.
///
/// Apex sits at the bottom centre (the blue dot), pointing up; MapLibre
/// `iconAnchor: 'bottom'` pins that apex to the fix. Two gradient wedges give
/// the beam a bright core and a soft outer glow, matching the Google Maps look.
Future<Uint8List> headingBeamPng({
  int size = 256,
  double sweepDeg = 56,
}) async {
  final w = size.toDouble();
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  final apex = ui.Offset(w / 2, w * 0.94);
  final radius = w * 0.88;
  final sweep = sweepDeg.clamp(10.0, 120.0).toDouble() * math.pi / 180;
  final arcRect = ui.Rect.fromCircle(center: apex, radius: radius);
  ui.Path beam(double spread) {
    final h = sweep * spread / 2;
    return ui.Path()
      ..moveTo(apex.dx, apex.dy)
      ..arcTo(arcRect, -math.pi / 2 - h, h * 2, false)
      ..close();
  }

  final base = ui.Color(myLocationBeamArgb);
  // Outer glow: very soft, wide, fades out with distance from the dot.
  canvas.drawPath(
    beam(1.0),
    ui.Paint()
      ..shader = ui.Gradient.radial(
        apex,
        radius,
        [
          base.withValues(alpha: 0.30),
          base.withValues(alpha: 0.10),
          base.withValues(alpha: 0.0),
        ],
        const [0.0, 0.55, 1.0],
      )
      ..maskFilter = ui.MaskFilter.blur(ui.BlurStyle.normal, w * 0.012),
  );
  // Inner core: narrower and brighter close to the dot ("shining" beam).
  canvas.drawPath(
    beam(0.48),
    ui.Paint()
      ..shader = ui.Gradient.radial(
        apex,
        radius * 0.92,
        [
          base.withValues(alpha: 0.34),
          base.withValues(alpha: 0.0),
        ],
        const [0.0, 1.0],
      )
      ..maskFilter = ui.MaskFilter.blur(ui.BlurStyle.normal, w * 0.006),
  );

  final image = await recorder.endRecording().toImage(size, size);
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return bytes!.buffer.asUint8List();
}
