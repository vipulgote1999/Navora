import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navora/features/sensors/compass_fusion.dart';
import 'package:navora/features/sensors/sensor_models.dart';
import 'package:navora/features/sensors/sensor_providers.dart';

/// W3 sensor parity (RE report 07): display-rotation correction and the
/// one-shot calibration hint. Organic Maps/Smoke parity: device-frame azimuth
/// must be corrected by the display rotation, and the calibration prompt is
/// gated on guiding + real low accuracy + once per session.
void main() {
  group('display rotation correction', () {
    test('quarter turns add 90° each and wrap', () {
      expect(correctCompassAzimuthForDisplayRotation(0, 0), closeTo(0, 0.001));
      expect(
        correctCompassAzimuthForDisplayRotation(0, 1),
        closeTo(90, 0.001),
      );
      expect(
        correctCompassAzimuthForDisplayRotation(10, 3),
        closeTo(280, 0.001),
      );
      expect(
        correctCompassAzimuthForDisplayRotation(350, 1),
        closeTo(80, 0.001),
      );
    });

    test('negative/overflowing indices normalise to 0..3', () {
      expect(
        correctCompassAzimuthForDisplayRotation(10, 4),
        closeTo(10, 0.001),
      );
      expect(
        correctCompassAzimuthForDisplayRotation(10, -1),
        closeTo(280, 0.001),
      );
    });

    test('non-finite azimuth degrades to 0 instead of NaN', () {
      expect(
        correctCompassAzimuthForDisplayRotation(double.nan, 1),
        closeTo(0, 0.001),
      );
    });

    test('the display rotation provider defaults to portrait (0)', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      expect(container.read(displayRotationQuarterTurnsProvider), 0);
    });
  });

  group('compass calibration prompt', () {
    test('only while guiding, only when actually inaccurate, only once', () {
      expect(
        shouldPromptCompassCalibration(
          navigating: false,
          needsCalibration: true,
          alreadyPrompted: false,
        ),
        isFalse,
      );
      expect(
        shouldPromptCompassCalibration(
          navigating: true,
          needsCalibration: false,
          alreadyPrompted: false,
        ),
        isFalse,
      );
      expect(
        shouldPromptCompassCalibration(
          navigating: true,
          needsCalibration: true,
          alreadyPrompted: false,
        ),
        isTrue,
      );
      expect(
        shouldPromptCompassCalibration(
          navigating: true,
          needsCalibration: true,
          alreadyPrompted: true,
        ),
        isFalse,
      );
    });

    test('compass accuracy maps honestly into the calibration gate', () {
      expect(CompassAccuracy.fromAndroid(0), CompassAccuracy.unreliable);
      expect(CompassAccuracy.fromAndroid(1), CompassAccuracy.low);
      expect(CompassAccuracy.fromAndroid(2), CompassAccuracy.medium);
      expect(CompassAccuracy.fromAndroid(3), CompassAccuracy.high);
    });
  });
}
