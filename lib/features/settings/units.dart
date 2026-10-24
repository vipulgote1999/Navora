/// Distance/speed formatting with a selectable unit system.
///
/// Single source of truth for every distance label the UI shows: the route
/// formatters in `route_models.dart` and the straight-line ETA label delegate
/// here, so metric/imperial can never drift between the map pill, the route
/// sheet and the settings screen (audit §6.4 - no second formatter).
library;

/// Measurement system used across the app.
enum UnitSystem { metric, imperial }

/// Formats distances/speeds for one [UnitSystem].
class DistanceFormatter {
  const DistanceFormatter(this.unitSystem);

  /// Metric preset (`350 m`, `1.2 km`, `42 km/h`).
  static const DistanceFormatter metric = DistanceFormatter(UnitSystem.metric);

  /// Imperial preset (`1,150 ft`, `0.7 mi`, `26 mph`).
  static const DistanceFormatter imperial =
      DistanceFormatter(UnitSystem.imperial);

  final UnitSystem unitSystem;

  static const double _metresPerMile = 1609.344;
  static const double _feetPerMetre = 3.280839895013123;
  static const double _mpsToKmh = 3.6;
  static const double _mpsToMph = 2.2369362920544025;

  /// Short distance label.
  ///
  /// Metric: metres below 1 km (`350 m`), else one decimal km (`1.2 km`).
  /// Imperial: feet below 0.1 mile (`525 ft`), else one decimal mile
  /// (`0.6 mi`).
  String formatDistance(double meters) {
    if (unitSystem == UnitSystem.metric) {
      if (meters < 1000) return '${meters.round()} m';
      return '${(meters / 1000).toStringAsFixed(1)} km';
    }
    final miles = meters / _metresPerMile;
    if (miles < 0.1) return '${(meters * _feetPerMetre).round()} ft';
    return '${miles.toStringAsFixed(1)} mi';
  }

  /// Kilometres-or-miles label for route headers (`2.3 km` / `1.4 mi`).
  ///
  /// Always uses the large unit so the route card wording is stable (the
  /// historical metric output was `${km.toStringAsFixed(1)} km`).
  String formatKilometres(double meters) {
    if (unitSystem == UnitSystem.metric) {
      return '${(meters / 1000).toStringAsFixed(1)} km';
    }
    return '${(meters / _metresPerMile).toStringAsFixed(1)} mi';
  }

  /// Speed label from metres per second (`36 km/h` / `22 mph`).
  String formatSpeed(double metersPerSecond) {
    if (unitSystem == UnitSystem.metric) {
      return '${(metersPerSecond * _mpsToKmh).round()} km/h';
    }
    return '${(metersPerSecond * _mpsToMph).round()} mph';
  }

  /// Numeric speed value only (semantics labels add their own unit words).
  String formatSpeedValue(double metersPerSecond) {
    if (unitSystem == UnitSystem.metric) {
      return '${(metersPerSecond * _mpsToKmh).round()}';
    }
    return '${(metersPerSecond * _mpsToMph).round()}';
  }

  /// Route header label: `2.3 km · ~5 min` / `1.4 mi · ~5 min`.
  String formatRouteLabel(double distanceM, double durationS) {
    final mins = (durationS / 60).round();
    return '${formatKilometres(distanceM)} · ~$mins min';
  }

  /// Bare distance unit (`km` / `mi`).
  String get distanceUnitLabel =>
      unitSystem == UnitSystem.metric ? 'km' : 'mi';

  /// Bare speed unit (`km/h` / `mph`).
  String get speedUnitLabel =>
      unitSystem == UnitSystem.metric ? 'km/h' : 'mph';
}
