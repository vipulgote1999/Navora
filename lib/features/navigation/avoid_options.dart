/// Avoid-choice options for drive routing (W2-3).
///
/// Free OSRM hosts cannot express avoid preferences (the public and FOSSGIS
/// profiles expose no `exclude` classes — probed HTTP 400), so an active
/// avoid option switches the request to the free keyless Valhalla endpoint
/// (`https://valhalla1.openstreetmap.de/route`), whose `costing_options.auto`
/// accepts `use_tolls` / `use_highways` / `use_ferry` as 0|1 (probed HTTP 200).
///
/// Pure data + request-body mapping: no HTTP here, so the exact payload is
/// unit-testable. Bike/foot are deliberately unsupported (their requests stay
/// on OSRM and never receive invalid parameters); the UI disables those
/// toggles with an honest reason.
library;

/// One avoid selection for a route request.
class AvoidOptions {
  const AvoidOptions({
    this.toll = false,
    this.motorway = false,
    this.ferry = false,
  });

  /// No avoids: the route request stays on the existing OSRM path.
  static const AvoidOptions none = AvoidOptions();

  /// Avoid toll roads (`costing_options.auto.use_tolls = 0`).
  final bool toll;

  /// Avoid highways/motorways (`use_highways = 0`).
  final bool motorway;

  /// Avoid ferries (`use_ferry = 0`).
  final bool ferry;

  bool get isEmpty => !toll && !motorway && !ferry;
  bool get isNotEmpty => !isEmpty;

  /// Number of active avoid options (1-3), used for honest UI copy.
  int get activeCount =>
      (toll ? 1 : 0) + (motorway ? 1 : 0) + (ferry ? 1 : 0);

  AvoidOptions copyWith({bool? toll, bool? motorway, bool? ferry}) =>
      AvoidOptions(
        toll: toll ?? this.toll,
        motorway: motorway ?? this.motorway,
        ferry: ferry ?? this.ferry,
      );

  @override
  bool operator ==(Object other) =>
      other is AvoidOptions &&
      other.toll == toll &&
      other.motorway == motorway &&
      other.ferry == ferry;

  @override
  int get hashCode => Object.hash(toll, motorway, ferry);

  @override
  String toString() =>
      'AvoidOptions(toll: $toll, motorway: $motorway, ferry: $ferry)';
}

/// Valhalla `costing_options` map for the auto costing profile.
///
/// Every key is always present with an explicit 0|1 value (the probed API
/// accepts explicit 1s too, and explicit is what tests can pin).
Map<String, Map<String, int>> toValhallaCosting(AvoidOptions options) => {
      'auto': {
        'use_tolls': options.toll ? 0 : 1,
        'use_highways': options.motorway ? 0 : 1,
        'use_ferry': options.ferry ? 0 : 1,
      },
    };
