import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:navora/features/home/providers/map_ui_providers.dart';
import 'package:navora/features/home/tracking/tracking_controller.dart';
import 'package:navora/features/sensors/compass_fusion.dart';
import 'package:navora/features/sensors/sensor_models.dart';
import 'package:navora/features/sensors/sensor_providers.dart';

CompassReading _reading(double heading) => CompassReading(
      headingDeg: heading,
      at: DateTime(2026, 1, 1, 12),
    );

void main() {
  group('resolveHeadingForFix (GPS vs fused compass)', () {
    test('stationary fix uses the compass heading, not the stale GPS course',
        () {
      final blender = HeadingBlender();
      final result = resolveHeadingForFix(
        blender: blender,
        speedMps: 0.2,
        gpsHeadingDeg: 250,
        compassReading: _reading(100),
        motionState: MotionState.stationary,
        lastFix: null,
        fix: const LatLng(18.6545, 73.9412),
      );
      expect(result.headingDeg, isNotNull);
      expect(headingDeltaDeg(100, result.headingDeg!), closeTo(0, 5));
    });

    test('moving fix follows the GPS course (true north)', () {
      final blender = HeadingBlender();
      final result = resolveHeadingForFix(
        blender: blender,
        speedMps: 12,
        gpsHeadingDeg: 20,
        compassReading: _reading(100),
        motionState: MotionState.moving,
        lastFix: const LatLng(18.65, 73.94),
        fix: const LatLng(18.66, 73.95),
      );
      expect(result.headingDeg, isNotNull);
      expect(headingDeltaDeg(20, result.headingDeg!), closeTo(0, 1));
    });

    test('slow fix with no compass and no displacement is honest null', () {
      final blender = HeadingBlender();
      final result = resolveHeadingForFix(
        blender: blender,
        speedMps: 0.1,
        gpsHeadingDeg: 0,
        compassReading: null,
        motionState: MotionState.stationary,
        lastFix: null,
        fix: const LatLng(18.65, 73.94),
      );
      expect(result.headingDeg, isNull);
    });

    test('user step at walking pace blends toward the compass (learned 0)',
        () {
      final blender = HeadingBlender();
      final result = resolveHeadingForFix(
        blender: blender,
        speedMps: 1.2,
        gpsHeadingDeg: 250,
        compassReading: _reading(60),
        motionState: MotionState.moving,
        lastFix: const LatLng(18.6545, 73.9412),
        fix: const LatLng(18.6546, 73.9412),
      );
      expect(result.headingDeg, isNotNull);
      expect(headingDeltaDeg(60, result.headingDeg!), closeTo(0, 6));
    });

    test('moving fix without a device heading falls back to course-made-good',
        () {
      final blender = HeadingBlender();
      final result = resolveHeadingForFix(
        blender: blender,
        speedMps: 12,
        gpsHeadingDeg: null,
        compassReading: null,
        motionState: MotionState.moving,
        lastFix: const LatLng(18.65, 73.94),
        fix: const LatLng(18.66, 73.94), // due north
      );
      expect(result.headingDeg, isNotNull);
      expect(headingDeltaDeg(0, result.headingDeg!), closeTo(0, 3));
    });

    test('fused heading reaches myHeadingDegProvider (the map chevron input)',
        () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      container.read(compassReadingProvider.notifier).state = _reading(100);
      container.read(motionStateProvider.notifier).state =
          MotionState.stationary;

      final fused = resolveHeadingForFix(
        blender: HeadingBlender(),
        speedMps: 0,
        gpsHeadingDeg: null,
        compassReading: container.read(compassReadingProvider),
        motionState: container.read(motionStateProvider),
        lastFix: null,
        fix: const LatLng(18.6545, 73.9412),
      );
      container.read(myHeadingDegProvider.notifier).state = fused.headingDeg;

      // ConvoyMap's blue arrow/chevron reads exactly this provider; while
      // stationary it is now driven by the fused compass (no map change).
      final heading = container.read(myHeadingDegProvider);
      expect(heading, isNotNull);
      expect(headingDeltaDeg(100, heading!), closeTo(0, 1));
    });
  });

  group('gpsAltitudeM (sanity filter)', () {
    test('passes plausible altitudes through unchanged', () {
      expect(gpsAltitudeM(542.5), 542.5);
      expect(gpsAltitudeM(-430), -430); // Dead Sea shore
      expect(gpsAltitudeM(0), 0);
    });

    test('rejects impossible/unknown altitudes instead of fabricating', () {
      expect(gpsAltitudeM(null), isNull);
      expect(gpsAltitudeM(double.nan), isNull);
      expect(gpsAltitudeM(double.infinity), isNull);
      expect(gpsAltitudeM(-1001), isNull);
      expect(gpsAltitudeM(9000.5), isNull);
    });
  });
}
