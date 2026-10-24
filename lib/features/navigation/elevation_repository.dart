import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

import 'package:navora/features/navigation/elevation_profile.dart';
import 'package:navora/features/navigation/route_providers.dart';
import 'package:navora/shared/services/telemetry.dart';

/// Elevation lookup seam (OpenTopoData in production; a fake in tests).
///
/// Returns one entry per input point, `null` where the dataset has no value.
/// Implementations never throw: failures degrade to nulls so the UI hides the
/// elevation section honestly (charter §3.3).
abstract class ElevationLookup {
  Future<List<double?>> elevationsFor(List<LatLng> points);
}

/// Keyless OpenTopoData SRTM30m lookup (free, no API key).
///
/// Public limits (probed 2026-10-24: HTTP 200 in 0.44 s): at most 100
/// locations per request, roughly 1 req/s and ~100 req/day per IP. One route
/// therefore costs exactly one request (the repository samples it), and the
/// result is cached for [elevationCacheTtl] so sheet rebuilds never re-query.
class OpenTopoDataElevationLookup implements ElevationLookup {
  OpenTopoDataElevationLookup({this.client});

  static const String host = 'api.opentopodata.org';
  static const String datasetPath = '/v1/srtm30m';
  static const String userAgent = 'Navora/1.0 (elevation)';
  static const Duration requestTimeout = Duration(seconds: 8);

  /// Injectable HTTP client (tests pass a MockClient; null = own client).
  final http.Client? client;

  @override
  Future<List<double?>> elevationsFor(List<LatLng> points) async {
    if (points.isEmpty) return const <double?>[];
    final limited = points.take(maxElevationSamples).toList(growable: false);
    List<double?> none() => List<double?>.filled(limited.length, null);

    final ownsClient = client == null;
    final httpClient = client ?? http.Client();
    try {
      final locations = limited
          .map((point) =>
              '${point.latitude.toStringAsFixed(6)},'
              '${point.longitude.toStringAsFixed(6)}')
          .join('|');
      final uri = Uri.https(host, datasetPath, {'locations': locations});
      final response = await httpClient
          .get(uri, headers: const {'User-Agent': userAgent})
          .timeout(requestTimeout);
      if (response.statusCode != 200) {
        _telemetry(false, limited.length, {'status': response.statusCode});
        return none();
      }
      final decoded = jsonDecode(response.body);
      if (decoded is! Map || decoded['status'] != 'OK') {
        _telemetry(false, limited.length);
        return none();
      }
      final results = decoded['results'];
      if (results is! List) {
        _telemetry(false, limited.length);
        return none();
      }
      final elevations = <double?>[];
      for (var i = 0; i < limited.length; i++) {
        final dynamic entry = i < results.length ? results[i] : null;
        final dynamic value =
            entry is Map ? entry['elevation'] : null;
        final elevation = value is num ? value.toDouble() : null;
        elevations.add(
            elevation != null && elevation.isFinite ? elevation : null);
      }
      _telemetry(true, limited.length);
      return elevations;
    } catch (_) {
      _telemetry(false, limited.length);
      return none();
    } finally {
      if (ownsClient) httpClient.close();
    }
  }

  static void _telemetry(bool ok, int count,
      [Map<String, Object?> extra = const {}]) {
    Telemetry.event('elevation_fetch', <String, Object?>{
      'ok': ok,
      'count': count,
      ...extra,
    });
  }
}

/// Stable identity of a route for elevation caching: vertex count + anchor
/// coordinates (hashing every vertex of a 2k-point polyline per sheet rebuild
/// would defeat the cache). A refetch changes at least the anchors/count.
String elevationRouteSignature(List<LatLng> points) {
  if (points.isEmpty) return 'empty';
  String at(LatLng point) =>
      '${point.latitude.toStringAsFixed(5)},'
      '${point.longitude.toStringAsFixed(5)}';
  return '${points.length}:'
      '${at(points.first)}:'
      '${at(points[points.length ~/ 2])}:'
      '${at(points.last)}';
}

class _CachedElevation {
  const _CachedElevation(this.profile, this.at);

  final ElevationProfile? profile;
  final DateTime at;
}

/// One-request-per-route elevation orchestration.
///
/// Samples the route to <=100 points, issues ONE lookup, pairs elevations with
/// cumulative route distances and caches the profile (including an honest
/// null) for [cacheTtl]. Concurrent calls for the same route share the
/// in-flight request, so a sheet rebuild can never double-spend the ~100/day
/// public quota. Never throws.
class ElevationRepository {
  ElevationRepository({
    required this.lookup,
    DateTime Function()? clock,
    this.cacheTtl = elevationCacheTtl,
  }) : _clock = clock ?? DateTime.now;

  final ElevationLookup lookup;
  final DateTime Function() _clock;
  final Duration cacheTtl;
  final Map<String, _CachedElevation> _cache = {};
  final Map<String, Future<ElevationProfile?>> _inFlight = {};

  /// Profile for [points], cached per [signature] (defaults to
  /// [elevationRouteSignature]). Null when the route is degenerate (fewer than
  /// two vertices), the lookup fails/returns nothing, or fewer than two usable
  /// samples remain — the itinerary hides the section in all those cases.
  Future<ElevationProfile?> profileForRoute({
    required List<LatLng> points,
    String? signature,
  }) {
    if (points.length < 2) return Future<ElevationProfile?>.value(null);
    final key = signature ?? elevationRouteSignature(points);
    final now = _clock();
    final cached = _cache[key];
    if (cached != null && now.difference(cached.at) < cacheTtl) {
      return Future<ElevationProfile?>.value(cached.profile);
    }
    final pending = _inFlight[key];
    if (pending != null) return pending;
    final future = _load(points).then((profile) {
      _cache[key] = _CachedElevation(profile, _clock());
      return profile;
    });
    _inFlight[key] = future;
    return future.whenComplete(() {
      _inFlight.remove(key);
    });
  }

  Future<ElevationProfile?> _load(List<LatLng> points) async {
    final sampled = samplePolyline(points);
    if (sampled.length < 2) return null;
    final distances = cumulativeDistancesM(sampled);
    List<double?> elevations;
    try {
      elevations = await lookup.elevationsFor(sampled);
    } catch (_) {
      return null;
    }
    final samples = <ElevationSample>[];
    for (var i = 0; i < sampled.length; i++) {
      final elevation = i < elevations.length ? elevations[i] : null;
      if (elevation == null || !elevation.isFinite) continue;
      samples.add(
        ElevationSample(distanceM: distances[i], elevationM: elevation),
      );
    }
    return buildElevationProfile(samples);
  }
}

/// Lookup seam provider (tests override it with a fake — no network).
final elevationLookupProvider = Provider<ElevationLookup>((ref) {
  return OpenTopoDataElevationLookup();
});

/// Repository with the 10-minute per-route cache.
final elevationRepositoryProvider = Provider<ElevationRepository>((ref) {
  return ElevationRepository(lookup: ref.watch(elevationLookupProvider));
});

/// Elevation profile for the currently selected route.
///
/// Waits for [routeProvider] (the same selection the map/guidance use), then
/// asks the cached repository. Null while loading, when no route is selected,
/// or when elevations are unavailable — the itinerary section hides.
final activeElevationProfileProvider =
    FutureProvider<ElevationProfile?>((ref) async {
  final route = await ref.watch(routeProvider.future);
  if (route == null || route.points.length < 2) return null;
  return ref.watch(elevationRepositoryProvider).profileForRoute(
        points: route.points,
      );
});
