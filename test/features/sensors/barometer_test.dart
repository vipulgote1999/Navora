import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:navora/features/sensors/barometer.dart';

/// Pressure (hPa) that the standard atmosphere maps to [altitudeM] — lets the
/// tracking tests feed physically consistent samples.
double pressureForAltitude(double altitudeM) =>
    standardSeaLevelPressureHpa *
    math.pow(1 - altitudeM / 44330.0, 5.255).toDouble();

void main() {
  group('pressureToAltitudeM', () {
    test('standard sea-level pressure maps to 0 m', () {
      expect(pressureToAltitudeM(standardSeaLevelPressureHpa), closeTo(0, 0.01));
    });

    test('half-atmosphere pressure maps to the standard atmosphere height', () {
      expect(pressureToAltitudeM(500), closeTo(5574, 6));
    });

    test('lower pressure always means higher altitude', () {
      final low = pressureToAltitudeM(950);
      final high = pressureToAltitudeM(900);
      expect(high, greaterThan(low));
      expect(low, greaterThan(0));
    });

    test('hostile input never yields NaN or infinity', () {
      expect(pressureToAltitudeM(double.nan), 0);
      expect(pressureToAltitudeM(double.infinity), 0);
      expect(pressureToAltitudeM(0), 0);
      expect(pressureToAltitudeM(-4), 0);
      expect(pressureToAltitudeM(1013, seaLevelPressureHpa: double.nan), 0);
    });
  });

  group('EmaSmoother', () {
    test('seeds on the first sample then smooths', () {
      final smoother = EmaSmoother(alpha: 0.5);
      expect(smoother.value, isNull);
      expect(smoother.add(10), 10);
      expect(smoother.add(20), 15);
      expect(smoother.add(0), 7.5);
      expect(smoother.value, 7.5);
    });

    test('alpha must be in (0, 1]', () {
      expect(() => EmaSmoother(alpha: 0), throwsArgumentError);
      expect(() => EmaSmoother(alpha: 1.5), throwsArgumentError);
      expect(EmaSmoother(alpha: 1).add(4), 4);
    });

    test('reset drops the seed', () {
      final smoother = EmaSmoother(alpha: 0.5)..add(10);
      smoother.reset();
      expect(smoother.value, isNull);
      expect(smoother.add(4), 4);
    });
  });

  group('RelativeAltitudeTracker', () {
    test('emits no altitude before calibration and no absolute value without a '
        'GPS baseline (no fabricated data)', () {
      final tracker = RelativeAltitudeTracker();
      expect(tracker.isCalibrated, isFalse);
      expect(tracker.addPressure(1013.25), isNull);
      expect(tracker.relativeAltitudeM, isNull);

      tracker.calibrate(1013.25);
      final absolute = tracker.addPressure(1000);
      expect(tracker.relativeAltitudeM, isNotNull);
      expect(tracker.relativeAltitudeM!, greaterThan(0));
      expect(absolute, isNull);
      expect(tracker.hasAbsoluteBaseline, isFalse);
    });

    test('absolute altitude is GPS baseline + relative altitude', () {
      final tracker = RelativeAltitudeTracker(smoothingAlpha: 1);
      tracker.calibrate(1013.25, gpsAltitudeM: 560);
      expect(tracker.hasAbsoluteBaseline, isTrue);
      // Baseline sample: relative 0 -> absolute is exactly the GPS baseline.
      expect(tracker.addPressure(1013.25), closeTo(560, 0.01));
      final absolute = tracker.addPressure(pressureForAltitude(100));
      expect(absolute, closeTo(660, 2));
    });

    test('a late GPS baseline attaches without inventing earlier altitude', () {
      final tracker = RelativeAltitudeTracker(smoothingAlpha: 1);
      tracker.calibrate(1013.25);
      expect(tracker.addPressure(pressureForAltitude(20)), isNull);
      tracker.attachGpsBaseline(500);
      expect(tracker.hasAbsoluteBaseline, isTrue);
      // Relative altitude at attach time becomes the new absolute zero point.
      expect(tracker.addPressure(pressureForAltitude(20)), closeTo(500, 0.01));
      expect(
        tracker.addPressure(pressureForAltitude(120)),
        closeTo(600, 2),
      );
    });

    test('ascent/descent ignore sub-threshold noise and accumulate real '
        'changes', () {
      final tracker = RelativeAltitudeTracker(smoothingAlpha: 1)
        ..calibrate(1013.25, gpsAltitudeM: 0);
      // +2 (ignored), +4 (ascent 4), +7 (+3), +10 (+3), +7 (descent 3),
      // +5 (-2 ignored).
      for (final altitude in [2.0, 4.0, 7.0, 10.0, 7.0, 5.0]) {
        tracker.addPressure(pressureForAltitude(altitude));
      }
      expect(tracker.ascentM, closeTo(10, 0.5));
      expect(tracker.descentM, closeTo(3, 0.5));
    });

    test('reset clears baseline, absolute and ascent/descent', () {
      final tracker = RelativeAltitudeTracker(smoothingAlpha: 1)
        ..calibrate(1013.25, gpsAltitudeM: 560);
      tracker.addPressure(pressureForAltitude(30));
      tracker.addPressure(pressureForAltitude(40));

      tracker.reset();

      expect(tracker.isCalibrated, isFalse);
      expect(tracker.hasAbsoluteBaseline, isFalse);
      expect(tracker.relativeAltitudeM, isNull);
      expect(tracker.ascentM, 0);
      expect(tracker.descentM, 0);
    });
  });
}
