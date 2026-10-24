import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:navora/features/sensors/compass_fusion.dart';
import 'package:navora/features/sensors/sensor_models.dart';

/// Synthetic vectors: world frame is X=east, Y=north, Z=up.
/// Earth field B = (0, Bh, -Bv) (north + down); the accelerometer reports the
/// specific force of each device axis against "up" (flat face-up => 9.81 on z).
///
/// Device orientation for heading h (clockwise from north) with the top tilted
/// up by pitch p: device axes in world coordinates are
///   x = (cos h, -sin h, 0)
///   y = cos p * (sin h, cos h, 0) + sin p * (0, 0, 1)
///   z = -sin p * (sin h, cos h, 0) + cos p * (0, 0, 1)
/// Each reading below is axis · worldVector.
const double _bh = 20; // horizontal field strength (uT)
const double _bv = 40; // vertical field strength (uT, pointing down)

({double ax, double ay, double az, double mx, double my, double mz}) synthetic({
  required double headingDeg,
  required double pitchDeg,
  double gravity = 9.81,
}) {
  final h = headingDeg * math.pi / 180;
  final p = pitchDeg * math.pi / 180;
  final xw = [math.cos(h), -math.sin(h), 0.0];
  final yw = [
    math.sin(h) * math.cos(p),
    math.cos(h) * math.cos(p),
    math.sin(p),
  ];
  final zw = [
    -math.sin(h) * math.sin(p),
    -math.cos(h) * math.sin(p),
    math.cos(p),
  ];
  double dot(List<double> a, List<double> b) =>
      a[0] * b[0] + a[1] * b[1] + a[2] * b[2];
  const bWorld = [0.0, _bh, -_bv];
  return (
    ax: gravity * xw[2],
    ay: gravity * yw[2],
    az: gravity * zw[2],
    mx: dot(xw, bWorld),
    my: dot(yw, bWorld),
    mz: dot(zw, bWorld),
  );
}

void main() {
  group('angle helpers', () {
    test('normalizeHeadingDeg wraps into [0, 360)', () {
      expect(normalizeHeadingDeg(0), 0);
      expect(normalizeHeadingDeg(360), 0);
      expect(normalizeHeadingDeg(370), closeTo(10, 1e-9));
      expect(normalizeHeadingDeg(-10), closeTo(350, 1e-9));
      expect(normalizeHeadingDeg(725), closeTo(5, 1e-9));
    });

    test('headingDeltaDeg is the short signed way round', () {
      expect(headingDeltaDeg(350, 10), closeTo(20, 1e-9));
      expect(headingDeltaDeg(10, 350), closeTo(-20, 1e-9));
      expect(headingDeltaDeg(0, 90), closeTo(90, 1e-9));
      expect(headingDeltaDeg(0, 270), closeTo(-90, 1e-9));
      expect(headingDeltaDeg(10, 10), 0);
    });

    test('lerpHeadingDeg interpolates the short way', () {
      expect(lerpHeadingDeg(350, 10, 0.5), closeTo(0, 1e-9));
      expect(lerpHeadingDeg(10, 350, 0.5), closeTo(0, 1e-9));
      expect(lerpHeadingDeg(0, 90, 0.25), closeTo(22.5, 1e-9));
    });

    test('circularEmaDeg smooths across the 0/360 seam and never NaNs', () {
      expect(circularEmaDeg(null, 350), closeTo(350, 1e-9));
      expect(circularEmaDeg(350, 10, alpha: 0.5), closeTo(0, 1e-9));
      expect(circularEmaDeg(10, 350, alpha: 0.5), closeTo(0, 1e-9));
      expect(circularEmaDeg(100, 200, alpha: 0.25), closeTo(125, 1e-9));
      expect(circularEmaDeg(0, 90, alpha: 2).isNaN, isFalse);
      expect(circularEmaDeg(double.nan, 90), 90);
      expect(circularEmaDeg(90, double.nan), 90);
    });
  });

  group('tiltCompensatedHeadingDeg (AOSP rotation-matrix port)', () {
    test('flat device reports the true heading', () {
      for (final heading in [0.0, 30.0, 90.0, 180.0, 270.0]) {
        final v = synthetic(headingDeg: heading, pitchDeg: 0);
        final result = tiltCompensatedHeadingDeg(
          ax: v.ax,
          ay: v.ay,
          az: v.az,
          mx: v.mx,
          my: v.my,
          mz: v.mz,
        );
        expect(result, isNotNull);
        expect(
          headingDeltaDeg(heading, result!),
          closeTo(0, 0.5),
          reason: 'flat heading $heading',
        );
      }
    });

    test('tilted device stays correct where the naive formula drifts', () {
      const heading = 30.0;
      const pitch = 60.0;
      final v = synthetic(headingDeg: heading, pitchDeg: pitch);
      final compensated = tiltCompensatedHeadingDeg(
        ax: v.ax,
        ay: v.ay,
        az: v.az,
        mx: v.mx,
        my: v.my,
        mz: v.mz,
      );
      expect(compensated, isNotNull);
      expect(headingDeltaDeg(heading, compensated!), closeTo(0, 0.5));

      // Naive atan2(-mx, my) ignores tilt and drifts badly at pitch 60.
      final naive = normalizeHeadingDeg(
        math.atan2(-v.mx, v.my) * 180 / math.pi,
      );
      expect(headingDeltaDeg(heading, naive).abs(), greaterThan(10));
    });

    test('tilt around the top axis (roll) is compensated too', () {
      // Same synthetic model with pitch applied about the device x axis is the
      // "device held up" case; a second tilt sign must not flip the heading.
      final v = synthetic(headingDeg: 210, pitchDeg: -45);
      final result = tiltCompensatedHeadingDeg(
        ax: v.ax,
        ay: v.ay,
        az: v.az,
        mx: v.mx,
        my: v.my,
        mz: v.mz,
      );
      expect(result, isNotNull);
      expect(headingDeltaDeg(210, result!), closeTo(0, 0.5));
    });

    test('degenerate inputs return null (never NaN)', () {
      expect(
        tiltCompensatedHeadingDeg(ax: 0, ay: 0, az: 0, mx: 0, my: 20, mz: 0),
        isNull,
      );
      expect(
        tiltCompensatedHeadingDeg(ax: 0, ay: 0, az: 9.81, mx: 0, my: 0, mz: 0),
        isNull,
      );
      expect(
        tiltCompensatedHeadingDeg(
            ax: double.nan, ay: 0, az: 9.81, mx: 0, my: 20, mz: 0),
        isNull,
      );
      expect(
        tiltCompensatedHeadingDeg(
            ax: 0, ay: 0, az: 9.81, mx: double.infinity, my: 20, mz: 0),
        isNull,
      );
      // Magnetic vector parallel to gravity cannot define a heading.
      expect(
        tiltCompensatedHeadingDeg(ax: 0, ay: 0, az: 9.81, mx: 0, my: 0, mz: 40),
        isNull,
      );
    });
  });

  group('HeadingBlender', () {
    HeadingBlendResult move(
      HeadingBlender blender, {
      double? sensor = 100,
      double? gps = 109,
      double speed = 12,
    }) =>
        blender.update(
          sensorMagHeadingDeg: sensor,
          gpsCourseTrueDeg: gps,
          speedMps: speed,
          motion: MotionState.moving,
        );

    test('moving with a GPS course wins and learns the declination offset',
        () {
      final blender = HeadingBlender();
      final result = move(blender);
      expect(result.headingDeg, isNotNull);
      expect(headingDeltaDeg(109, result.headingDeg!), closeTo(0, 0.5));
      expect(result.learnedOffsetDeg, greaterThan(0));
      expect(result.learnedOffsetDeg, lessThanOrEqualTo(9));
    });

    test('offset converges toward the declination over repeated fixes', () {
      final blender = HeadingBlender();
      var result = move(blender);
      for (var i = 0; i < 200; i++) {
        result = move(blender);
      }
      expect(result.learnedOffsetDeg, closeTo(9, 0.5));
    });

    test('stationary uses compass plus the learned offset (not GPS course)',
        () {
      final blender = HeadingBlender();
      for (var i = 0; i < 200; i++) {
        move(blender);
      }
      final stationary = blender.update(
        sensorMagHeadingDeg: 100,
        // A stale/jittery GPS course must NOT win while stopped.
        gpsCourseTrueDeg: 250,
        speedMps: 0.2,
        motion: MotionState.stationary,
      );
      expect(stationary.headingDeg, isNotNull);
      expect(headingDeltaDeg(109, stationary.headingDeg!), closeTo(0, 2));
    });

    test('slow speed below the moving threshold prefers the compass', () {
      final blender = HeadingBlender();
      final result = blender.update(
        sensorMagHeadingDeg: 40,
        gpsCourseTrueDeg: 300,
        speedMps: 1.2,
        motion: MotionState.stationary,
      );
      expect(result.headingDeg, isNotNull);
      expect(headingDeltaDeg(40, result.headingDeg!), closeTo(0, 5));
    });

    test('absurd sensor/GPS disagreement does not poison the offset', () {
      final blender = HeadingBlender(maxLearnableOffsetDeg: 45);
      move(blender, sensor: 10, gps: 190);
      expect(blender.learnedOffsetDeg, 0);
      // GPS still wins as the output; only learning is rejected.
      final next = move(blender, sensor: 10, gps: 190);
      expect(headingDeltaDeg(190, next.headingDeg!), closeTo(0, 5));
    });

    test('learned offset stays wrapped across the 0/360 seam', () {
      final blender = HeadingBlender(offsetAlpha: 1);
      // sensor 355 magnetic, GPS 4 true => +9 declination.
      final result = move(blender, sensor: 355, gps: 4);
      expect(result.learnedOffsetDeg, closeTo(9, 1e-9));
    });

    test('no compass: GPS course wins while moving, null otherwise', () {
      final blender = HeadingBlender();
      final moving = blender.update(
        sensorMagHeadingDeg: null,
        gpsCourseTrueDeg: 222,
        speedMps: 10,
        motion: MotionState.moving,
      );
      expect(headingDeltaDeg(222, moving.headingDeg!), closeTo(0, 0.5));

      final stopped = blender.update(
        sensorMagHeadingDeg: null,
        gpsCourseTrueDeg: null,
        speedMps: 0,
        motion: MotionState.stationary,
      );
      expect(stopped.headingDeg, isNull);
    });

    test('unknown motion behaves like moving when a real course exists', () {
      final blender = HeadingBlender();
      final result = blender.update(
        sensorMagHeadingDeg: 100,
        gpsCourseTrueDeg: 130,
        speedMps: 8,
        motion: MotionState.unknown,
      );
      expect(headingDeltaDeg(130, result.headingDeg!), closeTo(0, 1));
    });

    test('never returns NaN for non-finite inputs', () {
      final blender = HeadingBlender();
      final result = blender.update(
        sensorMagHeadingDeg: double.nan,
        gpsCourseTrueDeg: double.infinity,
        speedMps: double.nan,
        motion: MotionState.unknown,
      );
      expect(result.headingDeg, isNull);
      expect(result.learnedOffsetDeg.isNaN, isFalse);
    });

    test('gyro assist nudges the stationary heading but stays bounded', () {
      final blender = HeadingBlender();
      final result = blender.update(
        sensorMagHeadingDeg: 100,
        gpsCourseTrueDeg: null,
        speedMps: 0,
        motion: MotionState.stationary,
        gyroAssistDeg: 130,
      );
      expect(result.headingDeg, isNotNull);
      final delta = headingDeltaDeg(100, result.headingDeg!).abs();
      expect(delta, greaterThan(0));
      expect(delta, lessThanOrEqualTo(30));
    });
  });

  group('GyroAssist', () {
    test('integrates the gyroscope z rate into a heading step', () {
      final assist = GyroAssist();
      // 1 rad/s * 0.1 s = 0.1 rad = 5.7295 deg; Android +z is out of the
      // screen, so a positive z rotation decreases the clockwise heading.
      final next = assist.integrate(
        headingDeg: 10,
        gyroZRadps: 1,
        dtSec: 0.1,
      );
      expect(next, isNotNull);
      expect(headingDeltaDeg(10, next!), closeTo(-5.7295, 0.02));
    });

    test('clamps drift and rejects bad dt/rate (never NaN)', () {
      final assist = GyroAssist(maxStepDeg: 5);
      expect(
        headingDeltaDeg(
          10,
          assist.integrate(headingDeg: 10, gyroZRadps: 1000, dtSec: 5)!,
        ),
        closeTo(-5, 1e-9),
      );
      expect(
        assist.integrate(headingDeg: 10, gyroZRadps: 1, dtSec: 0),
        isNull,
      );
      expect(
        assist.integrate(headingDeg: 10, gyroZRadps: double.nan, dtSec: 0.1),
        isNull,
      );
      expect(
        assist.integrate(headingDeg: null, gyroZRadps: 1, dtSec: 0.1),
        isNull,
      );
    });
  });

  group('MotionDetector (hysteresis)', () {
    test('starts unknown, then stationary for a still device', () {
      final detector = MotionDetector(minSamples: 3);
      expect(detector.state, MotionState.unknown);
      for (var i = 0; i < 8; i++) {
        detector.add(9.81 + (i.isEven ? 0.01 : -0.01));
      }
      expect(detector.state, MotionState.stationary);
    });

    test('moving for high variance, and hysteresis holds in the middle band',
        () {
      final detector = MotionDetector(windowSize: 6, minSamples: 3);
      for (var i = 0; i < 12; i++) {
        detector.add(9.81 + (i.isEven ? 3.0 : -3.0));
      }
      expect(detector.state, MotionState.moving);
      // Population variance 0.59^2 = 0.348: between the stationary (<0.2) and
      // moving (>0.5) thresholds, so the previous state holds.
      for (var i = 0; i < 12; i++) {
        detector.add(9.81 + (i.isEven ? 0.59 : -0.59));
      }
      expect(detector.state, MotionState.moving);
      for (var i = 0; i < 12; i++) {
        detector.add(9.81 + (i.isEven ? 0.01 : -0.01));
      }
      expect(detector.state, MotionState.stationary);
    });

    test('ignores non-finite accelerometer magnitudes', () {
      final detector = MotionDetector(minSamples: 2);
      detector.add(double.nan);
      detector.add(double.infinity);
      expect(detector.state, MotionState.unknown);
    });
  });
}
