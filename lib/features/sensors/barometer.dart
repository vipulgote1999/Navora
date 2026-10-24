import 'dart:math' as math;

/// Standard sea-level pressure (hPa) — the ICAO barometric formula reference.
const double standardSeaLevelPressureHpa = 1013.25;

/// Minimum change (metres) counted as real ascent/descent; smaller barometer
/// noise is ignored so a stationary phone does not accumulate fake gain.
///
/// Shared by [RelativeAltitudeTracker] and the track stats computation so the
/// recorded points and GPX ascent/descent agree.
const double elevationNoiseThresholdM = 3.0;

/// Default EMA weight for barometer smoothing (0 < alpha <= 1).
const double defaultBarometerEmaAlpha = 0.2;

/// Converts a pressure reading to a height using the standard atmosphere:
/// `h = 44330 * (1 - (p / p0)^(1/5.255))`.
///
/// This is an *absolute* altitude only if [seaLevelPressureHpa] really is the
/// local sea-level pressure; with the standard constant it is at best
/// approximate, which is why the tracker treats it as a relative reference.
/// Hostile values (NaN, <= 0) return 0 instead of NaN/infinity.
double pressureToAltitudeM(
  double pressureHpa, {
  double seaLevelPressureHpa = standardSeaLevelPressureHpa,
}) {
  if (!pressureHpa.isFinite ||
      pressureHpa <= 0 ||
      !seaLevelPressureHpa.isFinite ||
      seaLevelPressureHpa <= 0) {
    return 0;
  }
  final ratio = pressureHpa / seaLevelPressureHpa;
  return 44330.0 * (1 - math.pow(ratio, 1 / 5.255).toDouble());
}

/// Exponential moving average smoother (seed = first sample).
class EmaSmoother {
  EmaSmoother({this.alpha = defaultBarometerEmaAlpha}) {
    if (!alpha.isFinite || alpha <= 0 || alpha > 1) {
      throw ArgumentError.value(alpha, 'alpha', 'must be in (0, 1]');
    }
  }

  /// Weight of the newest sample (1 = no smoothing, 0 = frozen).
  final double alpha;

  double? _value;

  /// Latest smoothed value, null before the first sample.
  double? get value => _value;

  /// Adds [sample] and returns the smoothed value.
  double add(double sample) {
    if (!sample.isFinite) return _value ?? 0;
    final previous = _value;
    final next = previous == null ? sample : previous + alpha * (sample - previous);
    _value = next;
    return next;
  }

  void reset() => _value = null;
}

/// Tracks barometric altitude relative to a calibrated pressure baseline and,
/// when a GPS altitude was valid at calibration, an *absolute* altitude.
///
/// Honesty rule (charter §3.2): absolute altitude is only ever
/// `gpsBaseline + (relativeNow - relativeAtBaseline)`. Without a GPS baseline
/// [addPressure] returns null — a pressure reading alone is not an altitude,
/// and inventing one would be fabricated data. Ascent/descent accumulate from
/// the smoothed samples with [noiseThresholdM] so sensor noise does not add
/// fake elevation gain.
class RelativeAltitudeTracker {
  RelativeAltitudeTracker({
    double smoothingAlpha = defaultBarometerEmaAlpha,
    this.noiseThresholdM = elevationNoiseThresholdM,
  }) : _smoother = EmaSmoother(alpha: smoothingAlpha);

  final EmaSmoother _smoother;

  /// Minimum smoothed change that counts as ascent/descent.
  final double noiseThresholdM;

  double? _baselineAltitudeM;
  double? _gpsBaselineM;
  double? _gpsBaselineRelativeM;
  double? _referenceAltitudeM;
  double _ascentM = 0;
  double _descentM = 0;

  bool get isCalibrated => _baselineAltitudeM != null;

  /// True once a valid GPS altitude fixed the absolute reference.
  bool get hasAbsoluteBaseline =>
      _gpsBaselineM != null && _gpsBaselineRelativeM != null;

  /// Smoothed altitude relative to the calibration pressure, null until
  /// calibrated and sampled.
  double? get relativeAltitudeM => _smoother.value;

  /// Absolute altitude (GPS baseline + relative delta), or null when no valid
  /// GPS baseline exists — never fabricated.
  double? get absoluteAltitudeM {
    if (!hasAbsoluteBaseline) return null;
    final relative = _smoother.value;
    if (relative == null) return _gpsBaselineM;
    return _gpsBaselineM! + (relative - _gpsBaselineRelativeM!);
  }

  double get ascentM => _ascentM;
  double get descentM => _descentM;

  /// Fixes the pressure (and optionally GPS altitude) baseline.
  ///
  /// A non-finite [gpsAltitudeM] is ignored (treated as unknown).
  void calibrate(double pressureHpa, {double? gpsAltitudeM}) {
    if (!pressureHpa.isFinite || pressureHpa <= 0) return;
    reset();
    _baselineAltitudeM = pressureToAltitudeM(pressureHpa);
    // Calibration pressure is the relative zero: the first post-calibration
    // sample is already a delta from it, so noise right after calibration is
    // gated correctly.
    _referenceAltitudeM = 0;
    if (gpsAltitudeM != null && gpsAltitudeM.isFinite) {
      _gpsBaselineM = gpsAltitudeM;
      _gpsBaselineRelativeM = 0;
    }
  }

  /// Attaches a GPS baseline later, using the current relative altitude as the
  /// absolute reference point. Everything before this moment stays unknown
  /// (it was never absolute), everything after is GPS-anchored.
  void attachGpsBaseline(double gpsAltitudeM) {
    if (!isCalibrated || !gpsAltitudeM.isFinite) return;
    _gpsBaselineM = gpsAltitudeM;
    _gpsBaselineRelativeM = _smoother.value ?? 0;
  }

  /// Feeds a pressure sample. Returns the absolute altitude (null while no
  /// GPS baseline exists).
  double? addPressure(double pressureHpa) {
    final baseline = _baselineAltitudeM;
    if (baseline == null || !pressureHpa.isFinite || pressureHpa <= 0) {
      return absoluteAltitudeM;
    }
    final relativeRaw = pressureToAltitudeM(pressureHpa) - baseline;
    final smoothed = _smoother.add(relativeRaw);

    final reference = _referenceAltitudeM;
    if (reference == null) {
      _referenceAltitudeM = smoothed;
    } else {
      final delta = smoothed - reference;
      if (delta >= noiseThresholdM) {
        _ascentM += delta;
        _referenceAltitudeM = smoothed;
      } else if (delta <= -noiseThresholdM) {
        _descentM += -delta;
        _referenceAltitudeM = smoothed;
      }
    }
    return absoluteAltitudeM;
  }

  /// Clears baseline, absolute reference and ascent/descent.
  void reset() {
    _smoother.reset();
    _baselineAltitudeM = null;
    _gpsBaselineM = null;
    _gpsBaselineRelativeM = null;
    _referenceAltitudeM = null;
    _ascentM = 0;
    _descentM = 0;
  }
}
