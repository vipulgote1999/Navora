import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
import 'package:navora/shared/services/telemetry.dart';

import 'route_models.dart' as tripmodels;

/// Debug-only routing log. Visible via `adb logcat | grep Navora:routing`
/// in debug builds; compiled out of release builds.
void _routeLog(String msg) {
  if (kDebugMode) debugPrint('[Navora:routing] $msg');
}

/// Travel mode for multi-mode routing (Task 5).
///
/// Maps to FOSSGIS OSRM path prefixes (ROUTING_API_RESEARCH.md §5):
/// drive → `/routed-car/`, bike → `/routed-bike/`, foot → `/routed-foot/`.
/// Drive keeps `router.project-osrm.org` behavior (car-only host); bike and
/// foot ride the FOSSGIS host. Transit is out of scope (no free GTFS wiring).
enum RouteMode { drive, bike, foot }

/// FOSSGIS OSRM path prefix for [mode] (exact prefixes from
/// ROUTING_API_RESEARCH.md §5).
String routeModePathPrefix(RouteMode mode) => switch (mode) {
      RouteMode.drive => 'routed-car',
      RouteMode.bike => 'routed-bike',
      RouteMode.foot => 'routed-foot',
    };

/// OSRM `lng,lat;…` coordinate string: [origin], then up to 3 [waypoints]
/// in order, then [destination]. Extra waypoints are dropped (max 3).
String osrmCoords(LatLng origin, List<LatLng> waypoints, LatLng destination) {
  String pt(LatLng p) => '${p.longitude},${p.latitude}';
  return [origin, ...waypoints.take(3), destination].map(pt).join(';');
}

/// Keyless OSRM routing repository (the only live routing path).
///
/// Drive hits `router.project-osrm.org`; bike/foot hit the FOSSGIS host.
/// Every request asks for `alternatives=true` + GeoJSON geometry and degrades
/// to an empty list on any failure (offline, rate limit, no route) — never
/// throws. The legacy Valhalla-primary/OSRM-fallback stack was deleted in
/// W0-1; its pure parser lives in `valhalla_models.dart` for W2-3.
///
/// Intentionally a plain subclassable class so tests can override
/// [fetchRoutesForMode] with a fake.
class RoutingRepository {
  static const String _userAgent = 'Navora/1.0 (routing)';
  static const Duration _timeout = Duration(seconds: 10);

  /// Keyless alternates fetch over OSRM (best-first, up to 3).
  ///
  /// Preserved from Navora in-app routing: requests OSRM
  /// `alternatives=true` so the map draws gray alternates. Empty on
  /// failure; never throws. [client] injectable for tests.
  Future<tripmodels.TripRoute?> fetchRoute({
    required LatLng origin,
    required LatLng destination,
    String profile = 'driving',
    http.Client? client,
  }) async {
    final routes = await fetchRoutes(
      origin: origin,
      destination: destination,
      profile: profile,
      client: client,
    );
    return routes.isEmpty ? null : routes.first;
  }

  Future<List<tripmodels.TripRoute>> fetchRoutes({
    required LatLng origin,
    required LatLng destination,
    String profile = 'driving',
    List<LatLng> waypoints = const [],
    http.Client? client,
  }) async {
    final owned = client == null;
    final httpClient = client ?? http.Client();
    try {
      final coords = osrmCoords(origin, waypoints, destination);
      final uri = Uri.https(
        'router.project-osrm.org',
        '/route/v1/$profile/$coords',
        const {
          'overview': 'full',
          'geometries': 'geojson',
          'steps': 'true',
          'alternatives': 'true',
        },
      );
      return await _fetchOsrmList(uri, httpClient, origin, destination);
    } finally {
      if (owned) httpClient.close();
    }
  }

  /// Multi-mode routing (Task 5): [RouteMode] → engine mapping.
  ///
  /// Drive keeps `router.project-osrm.org` behavior (delegates to
  /// [fetchRoutes], so subclass fakes keep intercepting it); bike and foot
  /// ride the FOSSGIS host with the exact `/routed-bike|/routed-foot/`
  /// prefixes from ROUTING_API_RESEARCH.md §5. [waypoints] (max 3) insert
  /// between origin and destination on every mode. Empty on failure;
  /// never throws. [client] injectable for tests.
  Future<List<tripmodels.TripRoute>> fetchRoutesForMode({
    required LatLng origin,
    required LatLng destination,
    required RouteMode mode,
    List<LatLng> waypoints = const [],
    http.Client? client,
  }) async {
    if (mode == RouteMode.drive) {
      return fetchRoutes(
        origin: origin,
        destination: destination,
        waypoints: waypoints,
        client: client,
      );
    }
    final owned = client == null;
    final httpClient = client ?? http.Client();
    try {
      final coords = osrmCoords(origin, waypoints, destination);
      final uri = Uri.https(
        'routing.openstreetmap.de',
        '/${routeModePathPrefix(mode)}/route/v1/driving/$coords',
        const {
          'overview': 'full',
          'geometries': 'geojson',
          'steps': 'true',
          'alternatives': 'true',
        },
      );
      return await _fetchOsrmList(uri, httpClient, origin, destination);
    } finally {
      if (owned) httpClient.close();
    }
  }

  /// GETs an OSRM `/route/v1` [uri] and parses alternates best-first.
  ///
  /// Shared by [fetchRoutes] and [fetchRoutesForMode] (extend, don't
  /// fork): empty on non-200/malformed/offline — never throws.
  Future<List<tripmodels.TripRoute>> _fetchOsrmList(
    Uri uri,
    http.Client httpClient,
    LatLng origin,
    LatLng destination,
  ) async {
    final stopwatch = Stopwatch()..start();
    void log(bool ok, int count) => Telemetry.event('route_fetch', {
          'ms': stopwatch.elapsedMilliseconds,
          'ok': ok,
          'count': count,
        });
    try {
      final res = await httpClient
          .get(uri, headers: const {'User-Agent': _userAgent})
          .timeout(_timeout);
      if (res.statusCode != 200) {
        _routeLog('fetchRoutes HTTP ${res.statusCode} for $uri');
        log(false, 0);
        return const [];
      }
      final parsed = tripmodels.parseOsrmRoutes(jsonDecode(res.body));
      _routeLog('fetchRoutes ok: ${parsed.length} route(s) for '
          '${origin.latitude},${origin.longitude} → '
          '${destination.latitude},${destination.longitude}');
      log(true, parsed.length);
      return parsed;
    } catch (e) {
      _routeLog('fetchRoutes failed: $e');
      log(false, 0);
      return const [];
    }
  }
}
