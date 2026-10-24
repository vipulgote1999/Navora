import 'dart:math' as math;

import 'package:latlong2/latlong.dart';

/// Elevation profile for a route (W3-FU-ELEV), keyed to OpenTopoData SRTM30m.
///
/// Pure Dart: the repository fetches elevations, this file turns
/// (distance, elevation) pairs into honest ascent/descent/min/max numbers and
/// samples the route polyline down to the free API's per-request cap. Nothing
/// here invents data — a profile only exists when at least two usable samples
/// do, otherwise it is null and the UI hides the section.

/// OpenTopoData allows at most 100 locations per request (public limit).
const int maxElevationSamples = 100;

/// OpenTopoData public fair-use cache window for one route's elevations.
const Duration elevationCacheTtl = Duration(minutes: 10);

/// One point of the profile: distance along the route + elevation (metres).
class ElevationSample {
  final double distanceM;
  final double elevationM;

  const ElevationSample({required this.distanceM, required this.elevationM});

  @override
  bool operator ==(Object other) =>
      other is ElevationSample &&
      other.distanceM == distanceM &&
      other.elevationM == elevationM;

  @override
  int get hashCode => Object.hash(distanceM, elevationM);

  @override
  String toString() =>
      'ElevationSample(${distanceM.toStringAsFixed(0)} m, '
      '${elevationM.toStringAsFixed(0)} m)';
}

/// A computed elevation profile: ordered samples plus the route's totals.
class ElevationProfile {
  /// Samples sorted by [ElevationSample.distanceM] (at least 2).
  final List<ElevationSample> samples;

  /// Total metres climbed (sum of positive deltas).
  final double ascentM;

  /// Total metres descended (sum of negative deltas, positive number).
  final double descentM;

  final double minElevationM;
  final double maxElevationM;

  const ElevationProfile({
    required this.samples,
    required this.ascentM,
    required this.descentM,
    required this.minElevationM,
    required this.maxElevationM,
  });

  /// Max minus min elevation (plain range, not cumulative gain).
  double get rangeM => maxElevationM - minElevationM;

  /// Straight-line summary used by the itinerary section, e.g.
  /// `40 m ascent · 20 m descent`.
  String get gainLossLabel =>
      '${ascentM.round()} m ascent · ${descentM.round()} m descent';

  /// Elevation range label, e.g. `520–540 m`.
  String get rangeLabel =>
      '${minElevationM.round()}–${maxElevationM.round()} m';
}

/// Builds a profile from raw samples. Returns null when fewer than two usable
/// (finite, non-negative-distance) samples exist — a one-point "profile"
/// would be fabricated detail, so the UI hides it instead.
///
/// Samples are sorted by distance; duplicate distances collapse to the first
/// occurrence (zero-length steps would otherwise add fake gain).
ElevationProfile? buildElevationProfile(List<ElevationSample> samples) {
  final usable = <ElevationSample>[
    for (final sample in samples)
      if (sample.distanceM.isFinite &&
          sample.distanceM >= 0 &&
          sample.elevationM.isFinite)
        sample,
  ]..sort((a, b) => a.distanceM.compareTo(b.distanceM));
  if (usable.length < 2) return null;

  final ordered = <ElevationSample>[];
  for (final sample in usable) {
    if (ordered.isEmpty || sample.distanceM != ordered.last.distanceM) {
      ordered.add(sample);
    }
  }
  if (ordered.length < 2) return null;

  var ascent = 0.0;
  var descent = 0.0;
  var minElevation = ordered.first.elevationM;
  var maxElevation = ordered.first.elevationM;
  for (var i = 1; i < ordered.length; i++) {
    final delta = ordered[i].elevationM - ordered[i - 1].elevationM;
    if (delta > 0) {
      ascent += delta;
    } else if (delta < 0) {
      descent -= delta;
    }
    minElevation = math.min(minElevation, ordered[i].elevationM);
    maxElevation = math.max(maxElevation, ordered[i].elevationM);
  }

  return ElevationProfile(
    samples: List<ElevationSample>.unmodifiable(ordered),
    ascentM: ascent,
    descentM: descent,
    minElevationM: minElevation,
    maxElevationM: maxElevation,
  );
}

/// Samples [points] down to at most [maxPoints] vertices for elevation
/// lookups: consecutive duplicates are dropped first (they would burn API
/// quota), then evenly spaced vertices are picked including both endpoints.
///
/// Pure: returns a new list, never mutates [points].
List<LatLng> samplePolyline(
  List<LatLng> points, {
  int maxPoints = maxElevationSamples,
}) {
  if (maxPoints <= 0) return const <LatLng>[];
  final unique = <LatLng>[];
  for (final point in points) {
    if (unique.isEmpty || point != unique.last) unique.add(point);
  }
  if (unique.isEmpty) return unique;
  if (unique.length <= maxPoints) return unique;
  if (maxPoints == 1) return <LatLng>[unique.first];
  final sampled = <LatLng>[];
  for (var i = 0; i < maxPoints; i++) {
    final index = (i * (unique.length - 1) / (maxPoints - 1)).round();
    final point = unique[index];
    if (sampled.isEmpty || point != sampled.last) sampled.add(point);
  }
  if (sampled.last != unique.last) {
    sampled[sampled.length - 1] = unique.last;
  }
  return sampled;
}

/// Cumulative distance (metres) from the first vertex at every vertex.
///
/// Pure: empty for an empty polyline; index 0 is always 0 and the sequence is
/// non-decreasing.
List<double> cumulativeDistancesM(List<LatLng> points) {
  if (points.isEmpty) return const <double>[];
  const distance = Distance();
  final out = <double>[0];
  for (var i = 1; i < points.length; i++) {
    out.add(out[i - 1] +
        distance.as(LengthUnit.Meter, points[i - 1], points[i]));
  }
  return List<double>.unmodifiable(out);
}
