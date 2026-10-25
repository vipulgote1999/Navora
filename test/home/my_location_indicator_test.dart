import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:navora/features/home/map/my_location_indicator.dart';
import 'package:navora/features/sensors/sensor_models.dart';

/// Google-Maps-style blue-dot direction beam (2026-10-25).
///
/// Google replaced the location arrow with a shining beam whose width encodes
/// compass accuracy (see docs/parity/09-location-beam-re.md). These tests pin
/// the pure sizing/rotation policy and prove the beam renders real PNG bytes.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('beam width by compass accuracy', () {
    test('narrower beam means a more accurate compass', () {
      expect(headingBeamSweepDeg(CompassAccuracy.high), lessThan(headingBeamSweepDeg(CompassAccuracy.medium)));
      expect(headingBeamSweepDeg(CompassAccuracy.medium), lessThan(headingBeamSweepDeg(CompassAccuracy.low)));
      expect(headingBeamSweepDeg(CompassAccuracy.low), lessThan(headingBeamSweepDeg(CompassAccuracy.unreliable)));
    });

    test('unknown accuracy falls back to the medium beam', () {
      expect(headingBeamSweepDeg(null), headingBeamSweepDeg(CompassAccuracy.medium));
    });

    test('image names are distinct per width bucket', () {
      final names = {
        for (final a in CompassAccuracy.values) headingBeamImageName(a),
      };
      expect(names.length, CompassAccuracy.values.length);
      expect(headingBeamImageName(null), headingBeamImageName(CompassAccuracy.medium));
    });
  });

  group('beam visibility', () {
    test('shown only in explore mode with a real heading + compass', () {
      expect(
        showHeadingBeam(navigating: false, hasHeading: true, compassAvailable: true),
        isTrue,
      );
      expect(
        showHeadingBeam(navigating: true, hasHeading: true, compassAvailable: true),
        isFalse,
      );
      expect(
        showHeadingBeam(navigating: false, hasHeading: false, compassAvailable: true),
        isFalse,
      );
      expect(
        showHeadingBeam(navigating: false, hasHeading: true, compassAvailable: false),
        isFalse,
      );
    });
  });

  group('beam sizing and rotation', () {
    test('icon size grows with zoom and stays clamped', () {
      expect(headingBeamIconSize(22), greaterThan(headingBeamIconSize(12)));
      expect(headingBeamIconSize(100), lessThanOrEqualTo(0.68));
      expect(headingBeamIconSize(-50), greaterThanOrEqualTo(0.16));
      expect(headingBeamIconSize(double.nan), greaterThan(0));
    });

    test('first heading sample is taken verbatim (no ramp from north)', () {
      expect(nextVisualHeadingDeg(nextDeg: 285), closeTo(285, 0.001));
    });

    test('rotation smooths across the 0/360 seam', () {
      final next = nextVisualHeadingDeg(nextDeg: 10, previousDeg: 350, alpha: 0.5);
      // 20° clockwise from 350 → 360/0, halfway = 0 (not 180).
      expect(next, closeTo(0, 0.001));
    });

    test('non-finite samples never poison the visual heading', () {
      expect(nextVisualHeadingDeg(nextDeg: double.nan, previousDeg: 90), 90);
      expect(nextVisualHeadingDeg(nextDeg: double.infinity, previousDeg: null), 0);
    });
  });

  group('geographic beam (fill-based, no collision)', () {
    test('length shrinks as you zoom in and stays clamped', () {
      expect(headingBeamLengthM(14), greaterThan(headingBeamLengthM(16)));
      expect(headingBeamLengthM(8), greaterThan(headingBeamLengthM(14)));
      expect(headingBeamLengthM(30), greaterThan(0));
      expect(headingBeamLengthM(double.nan), greaterThan(0));
    });

    test('ring starts and ends at the fix (closed polygon)', () {
      const center = LatLng(18.65, 73.94);
      final ring = headingBeamRing(
        center: center,
        headingDeg: 0,
        sweepDeg: 56,
        lengthM: 60,
      );
      expect(ring.first, center);
      expect(ring.last, center);
      expect(ring.length, greaterThan(5));
    });

    test('arc points sit at the requested radius and span the sweep', () {
      const center = LatLng(18.65, 73.94);
      const distance = Distance();
      final ring = headingBeamRing(
        center: center,
        headingDeg: 90,
        sweepDeg: 40,
        lengthM: 60,
        segments: 8,
      );
      // Arc points are ring[1..segments]; each is 60 m from the fix.
      for (var i = 1; i <= 8; i++) {
        final metres = distance.as(LengthUnit.Meter, center, ring[i]);
        expect(metres, closeTo(60, 1.5));
      }
      // Ring = apex + 9 arc points (i = 0..8) + closing apex, so the arc is
      // ring[1..9]: first at 90-20 = 70°, last at 90+20 = 110°.
      final firstBearing = distance.bearing(center, ring[1]);
      final lastBearing = distance.bearing(center, ring[9]);
      expect(firstBearing, closeTo(70, 2));
      expect(lastBearing, closeTo(110, 2));
    });

    test('hostile inputs are clamped, never NaN', () {
      const center = LatLng(18.65, 73.94);
      final ring = headingBeamRing(
        center: center,
        headingDeg: double.nan,
        sweepDeg: 500,
        lengthM: double.infinity,
        segments: 1,
      );
      expect(ring, isNotEmpty);
      for (final p in ring) {
        expect(p.latitude.isFinite, isTrue);
        expect(p.longitude.isFinite, isTrue);
      }
      // Heading fallback 0 with sweep clamped to 120: arc spans -60..+60.
      const distance = Distance();
      final midBearing = distance.bearing(center, ring[2]);
      expect(midBearing, closeTo(0, 2));
    });
  });

  group('beam rendering', () {

    test('produces real PNG bytes', () async {
      final png = await headingBeamPng(size: 128, sweepDeg: 56);
      expect(png.length, greaterThan(200));
      // PNG signature: 89 50 4E 47 0D 0A 1A 0A
      expect(png[0], 0x89);
      expect(png[1], 0x50);
      expect(png[2], 0x4E);
      expect(png[3], 0x47);
    });

    test('wider beams render different pixels', () async {
      final narrow = await headingBeamPng(size: 96, sweepDeg: 34);
      final wide = await headingBeamPng(size: 96, sweepDeg: 100);
      expect(narrow.length, isNot(equals(wide.length)));
    });

    test('hostile sweep values are clamped, never throw', () async {
      final Uint8List png = await headingBeamPng(size: 64, sweepDeg: 500);
      expect(png.length, greaterThan(50));
      final tiny = await headingBeamPng(size: 64, sweepDeg: -10);
      expect(tiny.length, greaterThan(50));
    });
  });
}
