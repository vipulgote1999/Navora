/// Sensor-layer value types shared by the compass, motion and barometer
/// sources (sensor parity work, 2026-10-24).
///
/// Pure data: no platform imports, so unit tests can build readings without
/// a device. Headings are degrees clockwise from the reference noted per
/// field; `null` always means "unknown" and must never be rendered as a
/// fabricated value (charter §3.2).
library;

/// Compass accuracy, mirroring the Android `SensorManager` accuracy constants
/// (0 unreliable, 1 low, 2 medium, 3 high) so a platform bridge can map 1:1.
enum CompassAccuracy {
  unreliable,
  low,
  medium,
  high;

  /// Parses the Android accuracy integer; unknown inputs degrade to
  /// [CompassAccuracy.unreliable] rather than throwing.
  static CompassAccuracy fromAndroid(int? value) => switch (value ?? 0) {
        >= 3 => CompassAccuracy.high,
        2 => CompassAccuracy.medium,
        1 => CompassAccuracy.low,
        _ => CompassAccuracy.unreliable,
      };
}

/// One magnetic-north compass sample.
///
/// [headingDeg] is the clockwise angle from **magnetic north** (the rotation
/// vector / magnetometer reference), 0-360. It is deliberately not "true
/// north": the heading blender learns the magnetic declination when a GPS
/// course is available and applies it before the value reaches the map.
class CompassReading {
  const CompassReading({
    required this.headingDeg,
    required this.at,
    this.accuracy = CompassAccuracy.high,
  });

  /// Clockwise degrees from magnetic north, normalised to [0, 360).
  final double headingDeg;

  /// Sample time (injectable clock in tests).
  final DateTime at;

  /// Sensor accuracy reported by the platform (calibration hint).
  final CompassAccuracy accuracy;

  CompassReading copyWith({double? headingDeg, CompassAccuracy? accuracy}) =>
      CompassReading(
        headingDeg: headingDeg ?? this.headingDeg,
        at: at,
        accuracy: accuracy ?? this.accuracy,
      );

  @override
  String toString() =>
      'CompassReading(${headingDeg.toStringAsFixed(1)}°, ${accuracy.name})';
}

/// Coarse motion state derived from the accelerometer.
///
/// Used to decide *which* heading source is trustworthy: while stationary the
/// GPS course is meaningless (and random), so the compass wins; while moving
/// the GPS course is true-north and precise, so it wins and calibrates the
/// compass offset.
enum MotionState { unknown, stationary, moving }

/// One barometric pressure sample.
///
/// [pressureHpa] is the raw sensor value. [altitudeM] is the pressure-derived
/// *relative* altitude when a baseline has been established, otherwise null —
/// a raw pressure without a reference is not an altitude, and inventing one
/// would be fabricated data.
class BarometerReading {
  const BarometerReading({
    required this.pressureHpa,
    required this.at,
    this.altitudeM,
  });

  final double pressureHpa;
  final DateTime at;
  final double? altitudeM;

  @override
  String toString() =>
      'BarometerReading(${pressureHpa.toStringAsFixed(1)} hPa, alt=$altitudeM)';
}

/// One user-acceleration sample magnitude (gravity removed), m/s².
class MotionReading {
  const MotionReading({required this.accelMagnitudeMps2, required this.at});

  final double accelMagnitudeMps2;
  final DateTime at;
}

/// Which sensors this device actually exposes.
///
/// Honest capability report for the UI: when a sensor is missing the feature
/// hides (or falls back to GPS) instead of pretending to work.
class SensorAvailability {
  const SensorAvailability({
    this.compass = false,
    this.gyroscope = false,
    this.accelerometer = false,
    this.barometer = false,
  });

  final bool compass;
  final bool gyroscope;
  final bool accelerometer;
  final bool barometer;

  bool get any => compass || gyroscope || accelerometer || barometer;

  @override
  String toString() =>
      'SensorAvailability(compass=$compass, gyro=$gyroscope, '
      'accel=$accelerometer, baro=$barometer)';
}
