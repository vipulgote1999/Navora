import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
import 'package:navora/shared/services/telemetry.dart';

import 'avoid_options.dart';
import 'route_models.dart' as tripmodels;
import 'valhalla_models.dart';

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

/// True when [point] is safe to send to a routing service.
///
/// Rejects NaN/infinite/out-of-range coordinates (a malformed waypoint must
/// never reach a URL or a request body — W2-3 stop-editing hygiene).
bool isValidRoutePoint(LatLng point) {
  if (!point.latitude.isFinite || !point.longitude.isFinite) return false;
  if (point.latitude < -90 || point.latitude > 90) return false;
  if (point.longitude < -180 || point.longitude > 180) return false;
  return true;
}

/// Drops malformed intermediate stops, preserving order.
List<LatLng> sanitizeRoutePoints(Iterable<LatLng> points) =>
    [for (final point in points) if (isValidRoutePoint(point)) point];

/// OSRM `lng,lat;…` coordinate string: [origin], then up to 3 [waypoints]
/// in order, then [destination]. Extra/malformed waypoints are dropped.
String osrmCoords(LatLng origin, List<LatLng> waypoints, LatLng destination) {
  String pt(LatLng p) => '${p.longitude},${p.latitude}';
  return [origin, ...sanitizeRoutePoints(waypoints).take(3), destination]
      .map(pt)
      .join(';');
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

  /// Free keyless Valhalla endpoint used when avoid options are active.
  static const valhallaRouteHost = 'valhalla1.openstreetmap.de';
  static const valhallaRoutePath = '/route';

  /// Multi-mode routing with avoid options (W2-3).
  ///
  /// - no avoid options, or a non-drive mode: delegates to
  ///   [fetchRoutesForMode], so the existing free OSRM path is unchanged
  ///   (bike/foot never receive invalid Valhalla parameters — OSRM rejects
  ///   `exclude`, probed HTTP 400);
  /// - drive + at least one avoid option: one POST to the free keyless
  ///   Valhalla endpoint with explicit `costing_options.auto` 0|1 values
  ///   (probed HTTP 200). Still one request per refetch (fair use).
  ///
  /// Never throws: any failure degrades to an empty route list.
  Future<List<tripmodels.TripRoute>> fetchRoutesWithOptions({
    required LatLng origin,
    required LatLng destination,
    required RouteMode mode,
    List<LatLng> waypoints = const [],
    AvoidOptions avoidOptions = const AvoidOptions(),
    http.Client? client,
  }) async {
    if (mode != RouteMode.drive || avoidOptions.isEmpty) {
      return fetchRoutesForMode(
        origin: origin,
        destination: destination,
        mode: mode,
        waypoints: waypoints,
        client: client,
      );
    }
    return _fetchAvoidRoutes(
      origin: origin,
      destination: destination,
      waypoints: waypoints,
      avoidOptions: avoidOptions,
      client: client,
    );
  }

  /// POSTs one Valhalla `/route` request and maps the trips onto TripRoutes.
  Future<List<tripmodels.TripRoute>> _fetchAvoidRoutes({
    required LatLng origin,
    required LatLng destination,
    required List<LatLng> waypoints,
    required AvoidOptions avoidOptions,
    http.Client? client,
  }) async {
    final stopwatch = Stopwatch()..start();
    void log(bool ok, int count) => Telemetry.event('route_fetch', {
          'source': 'valhalla',
          'ms': stopwatch.elapsedMilliseconds,
          'ok': ok,
          'count': count,
        });
    if (!isValidRoutePoint(origin) || !isValidRoutePoint(destination)) {
      log(false, 0);
      return const [];
    }
    final stops = sanitizeRoutePoints(waypoints);
    final owned = client == null;
    final httpClient = client ?? http.Client();
    try {
      final body = jsonEncode({
        'locations': [
          for (final point in [origin, ...stops, destination])
            {'lat': point.latitude, 'lon': point.longitude},
        ],
        'costing': 'auto',
        // Two alternates keep parity with the OSRM alternatives=true UX.
        'alternates': 2,
        'costing_options': toValhallaCosting(avoidOptions),
        'directions_options': {'units': 'kilometers'},
      });
      final res = await httpClient
          .post(
            Uri.https(valhallaRouteHost, valhallaRoutePath),
            headers: const {
              'Content-Type': 'application/json',
              'User-Agent': _userAgent,
            },
            body: body,
          )
          .timeout(_timeout);
      if (res.statusCode != 200) {
        _routeLog('valhalla HTTP ${res.statusCode}');
        log(false, 0);
        return const [];
      }
      final decoded = jsonDecode(res.body);
      if (decoded is! Map<String, dynamic>) {
        log(false, 0);
        return const [];
      }
      final routes = <tripmodels.TripRoute>[];
      for (final result in parseValhallaRoutes(decoded)) {
        final route = _toTripRoute(result);
        if (route != null) routes.add(route);
      }
      log(routes.isNotEmpty, routes.length);
      return routes;
    } catch (error) {
      _routeLog('valhalla failed: $error');
      log(false, 0);
      return const [];
    } finally {
      if (owned) httpClient.close();
    }
  }

  /// Maps one Valhalla trip to the app's TripRoute (steps + truthful flags).
  tripmodels.TripRoute? _toTripRoute(RouteResult result) {
    if (result.points.length < 2) return null;
    final steps = <tripmodels.RouteStep>[];
    for (final maneuver in result.maneuvers) {
      final mapped = osrmManeuverFromValhalla(
        maneuver.type,
        maneuver.modifier,
      );
      final location = result.points[
        maneuver.beginShapeIndex.clamp(0, result.points.length - 1)
      ];
      final instruction = maneuver.instruction.trim();
      steps.add(tripmodels.RouteStep(
        instruction: instruction.isEmpty ? 'Continue' : instruction,
        maneuverType: mapped.type,
        modifier: mapped.modifier,
        distanceM: maneuver.distanceM,
        durationS: maneuver.timeS,
        location: location,
      ));
    }
    if (steps.isEmpty) {
      steps.add(tripmodels.RouteStep(
        instruction: 'Head to destination',
        maneuverType: 'depart',
        modifier: '',
        distanceM: result.distanceM,
        durationS: result.durationS,
        location: result.points.first,
      ));
    }
    return tripmodels.TripRoute(
      points: result.points,
      distanceM: result.distanceM,
      durationS: result.durationS,
      steps: steps,
      hasToll: result.hasToll,
      hasHighway: result.hasHighway,
      hasFerry: result.hasFerry,
    );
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
