import 'dart:math' as math;

import 'sensor_models.dart';

/// Pure compass fusion math (no plugins, no I/O) — the testable core of the
/// sensor layer (sensor parity, 2026-10-24).
///
/// Conventions: headings are clockwise degrees from a reference north,
/// normalised to [0, 360). "Magnetic" headings use the magnetometer's
/// magnetic north; the [HeadingBlender] learns the declination offset to true
/// north from GPS course while moving. No function fabricates a value:
/// unknown/degenerate input returns null, and nothing ever returns NaN.

const double _radToDeg = 180.0 / math.pi;

/// Wraps [deg] into [0, 360). Non-finite input degrades to 0 (callers should
/// prefer the null-returning functions when "unknown" matters).
double normalizeHeadingDeg(double deg) {
  if (!deg.isFinite) return 0;
  final wrapped = deg % 360;
  return wrapped < 0 ? wrapped + 360 : wrapped;
}

/// Shortest signed rotation from [fromDeg] to [toDeg], in (-180, 180].
double headingDeltaDeg(double fromDeg, double toDeg) {
  var delta = normalizeHeadingDeg(toDeg) - normalizeHeadingDeg(fromDeg);
  if (delta > 180) delta -= 360;
  if (delta <= -180) delta += 360;
  return delta;
}

/// Interpolates [fromDeg] -> [toDeg] by [t] the short way round.
double lerpHeadingDeg(double fromDeg, double toDeg, double t) {
  final weight = t.isFinite ? t.clamp(0.0, 1.0).toDouble() : 0.0;
  return normalizeHeadingDeg(
    normalizeHeadingDeg(fromDeg) + headingDeltaDeg(fromDeg, toDeg) * weight,
  );
}

/// Wrap-aware exponential moving average of a heading.
///
/// [previousDeg] null (or non-finite) starts from [nextDeg]. A non-finite
/// [nextDeg] keeps the previous value. The result is always normalised and
/// never NaN.
double circularEmaDeg(
  double? previousDeg,
  double nextDeg, {
  double alpha = 0.2,
}) {
  final weight = alpha.isFinite ? alpha.clamp(0.0, 1.0).toDouble() : 0.2;
  if (previousDeg == null || !previousDeg.isFinite) {
    return normalizeHeadingDeg(nextDeg);
  }
  if (!nextDeg.isFinite) return normalizeHeadingDeg(previousDeg);
  return normalizeHeadingDeg(
    previousDeg + headingDeltaDeg(previousDeg, nextDeg) * weight,
  );
}

/// Tilt-compensated magnetic-north heading from raw accelerometer and
/// magnetometer vectors.
///
/// A direct Dart port of the AOSP `SensorManager.getRotationMatrix` +
/// `getOrientation` azimuth math: the magnetometer vector is projected onto
/// the horizontal plane using gravity, so the heading stays correct when the
/// phone is tilted (held up, in a mount, pocket) instead of only when flat.
///
/// Returns 0..360 clockwise from magnetic north, or null when the inputs are
/// non-finite or degenerate (zero gravity, a magnetic vector parallel to
/// gravity — no horizontal component to derive a bearing from).
double? tiltCompensatedHeadingDeg({
  required double ax,
  required double ay,
  required double az,
  required double mx,
  required double my,
  required double mz,
}) {
  if (!ax.isFinite ||
      !ay.isFinite ||
      !az.isFinite ||
      !mx.isFinite ||
      !my.isFinite ||
      !mz.isFinite) {
    return null;
  }
  // H = E x A (east vector in device coordinates).
  var hx = my * az - mz * ay;
  var hy = mz * ax - mx * az;
  var hz = mx * ay - my * ax;
  final normH = math.sqrt(hx * hx + hy * hy + hz * hz);
  if (!normH.isFinite || normH < 0.1) return null;
  final invH = 1 / normH;
  hx *= invH;
  hy *= invH;
  hz *= invH;

  final normA = math.sqrt(ax * ax + ay * ay + az * az);
  if (!normA.isFinite || normA < 0.1) return null;
  final nax = ax / normA;
  final naz = az / normA;

  // M = A x H (north vector in device coordinates). getOrientation only
  // needs R[1] (H.y) and R[4] (M.y) for the azimuth, so M.x/M.z are omitted.
  final mY = naz * hx - nax * hz;

  // getOrientation azimuth = atan2(R[1], R[4]) = atan2(H.y, M.y).
  final azimuth = math.atan2(hy, mY);
  if (!azimuth.isFinite) return null;
  return normalizeHeadingDeg(azimuth * _radToDeg);
}

/// Result of one heading blend step.
class HeadingBlendResult {
  const HeadingBlendResult({
    required this.headingDeg,
    required this.learnedOffsetDeg,
  });

  /// True-north heading for the map (clockwise degrees), or null when neither
  /// source could provide one.
  final double? headingDeg;

  /// Current learned magnetic-declination estimate (true - magnetic), in
  /// (-180, 180].
  final double learnedOffsetDeg;
}

/// Blends the magnetic compass with the GPS course into a true-north heading.
///
/// Rules (task W-sensors):
/// * moving (speed >= [movingSpeedMps] and a GPS course exists) -> the
///   smoothed GPS course wins; the magnetic declination offset is learned as
///   a circular EMA of (gpsCourse - sensorHeading), rejecting absurd jumps;
/// * stationary/slow -> sensorHeading + learnedOffset (smoothed);
/// * no compass -> the GPS course if available, otherwise null;
/// * never NaN, never fabricated: null means "heading unknown".
class HeadingBlender {
  HeadingBlender({
    this.gpsAlpha = 0.25,
    this.offsetAlpha = 0.08,
    this.stationaryAlpha = 0.35,
    this.gyroAssistWeight = 0.5,
    this.movingSpeedMps = 1.5,
    this.maxLearnableOffsetDeg = 45,
    this.maxOffsetDeg = 45,
  });

  /// Smoothing of the GPS course while moving.
  final double gpsAlpha;

  /// Learning rate of the declination offset.
  final double offsetAlpha;

  /// Smoothing of the compass heading while stationary.
  final double stationaryAlpha;

  /// How much a gyro prediction may pull the stationary heading (0..1).
  final double gyroAssistWeight;

  /// Speed at/above which the GPS course is trusted over the compass.
  final double movingSpeedMps;

  /// A sensor/GPS disagreement beyond this is not learned (sensor likely
  /// wrong/calibrating); the GPS still wins as the output.
  final double maxLearnableOffsetDeg;

  /// Hard bound on the learned offset.
  final double maxOffsetDeg;

  double _offsetDeg = 0;
  double? _smoothedGpsDeg;
  double? _lastOutputDeg;

  /// Current learned declination offset (true - magnetic), degrees.
  double get learnedOffsetDeg => _offsetDeg;

  void reset() {
    _offsetDeg = 0;
    _smoothedGpsDeg = null;
    _lastOutputDeg = null;
  }

  /// Stationary-only update used at sensor rate (between GPS fixes).
  ///
  /// Applies the learned declination to a magnetic-north compass sample and
  /// smooths it. Returns null when there is no usable compass sample; the
  /// caller must then leave the map heading untouched (never fabricate north).
  /// Deliberately does not learn anything: only a GPS course can calibrate
  /// the offset, and there is none at sensor rate.
  double? stationaryHeadingDeg(double? sensorMagHeadingDeg) {
    if (sensorMagHeadingDeg == null || !sensorMagHeadingDeg.isFinite) {
      return null;
    }
    final result = update(
      sensorMagHeadingDeg: sensorMagHeadingDeg,
      gpsCourseTrueDeg: null,
      speedMps: 0,
      motion: MotionState.stationary,
    );
    return result.headingDeg;
  }

  HeadingBlendResult update({
    required double? sensorMagHeadingDeg,
    required double? gpsCourseTrueDeg,
    required double speedMps,
    required MotionState motion,
    double? gyroAssistDeg,
  }) {
    final sensor = sensorMagHeadingDeg != null && sensorMagHeadingDeg.isFinite
        ? normalizeHeadingDeg(sensorMagHeadingDeg)
        : null;
    final gps = gpsCourseTrueDeg != null && gpsCourseTrueDeg.isFinite
        ? normalizeHeadingDeg(gpsCourseTrueDeg)
        : null;
    final speed = speedMps.isFinite ? speedMps : 0.0;
    final moving = gps != null && speed >= movingSpeedMps;

    if (moving) {
      _smoothedGpsDeg =
          circularEmaDeg(_smoothedGpsDeg, gps, alpha: gpsAlpha);
      if (sensor != null) {
        final delta = headingDeltaDeg(sensor, gps);
        if (delta.abs() <= maxLearnableOffsetDeg) {
          final learned =
              circularEmaDeg(_offsetDeg, delta, alpha: offsetAlpha);
          _offsetDeg = learned.clamp(-maxOffsetDeg, maxOffsetDeg).toDouble();
        }
      }
      _lastOutputDeg = _smoothedGpsDeg;
      return HeadingBlendResult(
        headingDeg: _lastOutputDeg,
        learnedOffsetDeg: _offsetDeg,
      );
    }

    if (sensor != null) {
      var target = normalizeHeadingDeg(sensor + _offsetDeg);
      if (gyroAssistDeg != null && gyroAssistDeg.isFinite) {
        target = lerpHeadingDeg(
          target,
          gyroAssistDeg,
          gyroAssistWeight.clamp(0.0, 1.0).toDouble(),
        );
      }
      _lastOutputDeg =
          circularEmaDeg(_lastOutputDeg, target, alpha: stationaryAlpha);
      return HeadingBlendResult(
        headingDeg: _lastOutputDeg,
        learnedOffsetDeg: _offsetDeg,
      );
    }

    if (gps != null) {
      _smoothedGpsDeg =
          circularEmaDeg(_smoothedGpsDeg, gps, alpha: gpsAlpha);
      _lastOutputDeg = _smoothedGpsDeg;
      return HeadingBlendResult(
        headingDeg: _lastOutputDeg,
        learnedOffsetDeg: _offsetDeg,
      );
    }

    return HeadingBlendResult(
      headingDeg: null,
      learnedOffsetDeg: _offsetDeg,
    );
  }
}

/// Corrects a device-frame compass azimuth for the current display rotation.
///
/// Compass math (and the AOSP rotation-vector azimuth) is expressed in the
/// device's natural frame; when the screen is rotated the "direction the map
/// is facing" changes. Organic Maps applies these same quarter-turn
/// corrections (π/2, π, 3π/2 — recovered from its smali), OsmAnd does the
/// equivalent; Google Maps self-fuses and corrects internally. [quarterTurns]
/// is the display rotation index (0, 1, 2, 3 = 0°, 90°, 180°, 270°).
double correctCompassAzimuthForDisplayRotation(
  double magneticHeadingDeg,
  int quarterTurns,
) {
  if (!magneticHeadingDeg.isFinite) return 0;
  final turns = ((quarterTurns % 4) + 4) % 4;
  return normalizeHeadingDeg(magneticHeadingDeg + turns * 90.0);
}

/// Whether to show the one-shot "calibrate the compass" hint.
///
/// Mirrors the behaviour observed in Google Maps and Organic Maps (RE report
/// \`07-sensors-re.md\`): both surface calibration when the magnetometer
/// accuracy drops, most importantly while navigating. We prompt once per app
/// session, only during guidance (where a wrong bearing matters), and never
/// block the UI — the banner/speed remain the primary cues.
bool shouldPromptCompassCalibration({
  required bool navigating,
  required bool needsCalibration,
  required bool alreadyPrompted,
}) =>
    navigating && needsCalibration && !alreadyPrompted;

/// Integrates the gyroscope z rate between absolute compass samples.
///
/// Android device +z points out of the screen, so a positive z rotation
/// decrements the clockwise heading ([invertZ]). Steps are clamped by
/// [maxRateDegPerSec] and [maxStepDeg] to bound drift; the result is only a
/// short-lived smoothing hint — every magnetometer sample resets the absolute
/// heading, so drift cannot accumulate into the fused heading.
class GyroAssist {
  GyroAssist({
    this.maxRateDegPerSec = 300,
    this.maxStepDeg = 30,
    this.maxDtSec = 0.25,
    this.invertZ = true,
  });

  final double maxRateDegPerSec;
  final double maxStepDeg;
  final double maxDtSec;
  final bool invertZ;

  /// Clears any assist state (the integrator itself is stateless: each step
  /// takes the current absolute heading as its base).
  void reset() {}

  /// Advances [headingDeg] by the gyro rotation; null when the inputs cannot
  /// produce an honest step (missing heading, bad rate/dt).
  double? integrate({
    required double? headingDeg,
    required double? gyroZRadps,
    required double dtSec,
  }) {
    if (headingDeg == null || !headingDeg.isFinite) return null;
    if (gyroZRadps == null || !gyroZRadps.isFinite) return null;
    if (!dtSec.isFinite || dtSec <= 0) return null;
    final dt = dtSec.clamp(0.0, maxDtSec).toDouble();
    final rate = (gyroZRadps * _radToDeg)
        .clamp(-maxRateDegPerSec, maxRateDegPerSec)
        .toDouble();
    var delta = rate * dt;
    if (invertZ) delta = -delta;
    delta = delta.clamp(-maxStepDeg, maxStepDeg).toDouble();
    final next = headingDeg + delta;
    return next.isFinite ? normalizeHeadingDeg(next) : null;
  }
}

/// Accelerometer variance -> [MotionState] with hysteresis.
///
/// The device's accelerometer includes gravity, so a still device reads a
/// near-constant magnitude; user motion shows up as variance. Hysteresis: high
/// variance switches to moving, low variance to stationary, and the
/// in-between band keeps the previous state (no flapping at walking pace).
class MotionDetector {
  MotionDetector({
    this.windowSize = 10,
    this.stationaryVariance = 0.2,
    this.movingVariance = 0.5,
    this.minSamples = 4,
  })  : assert(windowSize >= 2),
        assert(minSamples >= 1);

  final int windowSize;
  final double stationaryVariance;
  final double movingVariance;
  final int minSamples;

  final List<double> _window = <double>[];
  MotionState _state = MotionState.unknown;

  MotionState get state => _state;

  void reset() {
    _window.clear();
    _state = MotionState.unknown;
  }

  /// Adds one accelerometer magnitude (m/s²) and returns the new state.
  MotionState add(double accelMagnitudeMps2) {
    if (!accelMagnitudeMps2.isFinite) return _state;
    _window.add(accelMagnitudeMps2);
    if (_window.length > windowSize) _window.removeAt(0);
    if (_window.length < minSamples) return _state;
    final variance = _variance();
    if (variance >= movingVariance) {
      _state = MotionState.moving;
    } else if (variance <= stationaryVariance) {
      _state = MotionState.stationary;
    }
    // In-between: keep the previous state (hysteresis).
    return _state;
  }

  double _variance() {
    var mean = 0.0;
    for (final value in _window) {
      mean += value;
    }
    mean /= _window.length;
    var sum = 0.0;
    for (final value in _window) {
      final diff = value - mean;
      sum += diff * diff;
    }
    return sum / _window.length;
  }
}
