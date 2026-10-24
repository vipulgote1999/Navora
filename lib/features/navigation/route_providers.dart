import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;
import 'package:latlong2/latlong.dart';
import 'package:navora/core/links/link_parser.dart';
import 'package:navora/features/home/providers/map_ui_providers.dart';
import 'package:navora/features/trips/data/demo_bhosari_route.dart';
import 'package:navora/features/trips/data/demo_convoy_repository.dart';
import 'package:navora/features/trips/providers/trip_providers.dart';

import 'avoid_options.dart';
import 'drive_simulator.dart';
import 'route_models.dart';
import 'routing_repository.dart';

/// On-device mock drive (see `drive_simulator.dart`). Same instance per
/// container so UI toggles and tests share run state.
final driveSimulatorProvider = Provider<DriveSimulator>((ref) {
  return DriveSimulator();
});

/// True while the mock drive is writing synthetic fixes.
final simulatingProvider = StateProvider<bool>((ref) => false);

/// HTTP routing engine. Override in tests with a fake client-backed repo.
final routingRepositoryProvider = Provider<RoutingRepository>((ref) {
  return RoutingRepository();
});

/// Route origin (usually the last GPS fix). Null = no route requested.
final routeOriginProvider = StateProvider<LatLng?>((ref) => null);

/// Route destination (search pin or trip area). Null = no route requested.
final routeDestinationProvider = StateProvider<LatLng?>((ref) => null);

/// True while the user is in guided navigation (follow-me + reroute).
final navigatingProvider = StateProvider<bool>((ref) => false);

/// Index into [routesProvider] selected by the user (Maps gray-line pick
/// via route-option cards). Clamped on every [routesProvider] emission (see
/// the listener there) and by every reader; reset on new endpoints.
final selectedRouteIndexProvider = StateProvider<int>((ref) => 0);

/// Last auto-reroute time. Guards the deviation listener so a drifting
/// GPS fix triggers at most one refetch per 10s, never a fetch loop.
final lastRerouteAtProvider = StateProvider<DateTime?>((ref) => null);

/// Transient banner for the route card (`Arrived at destination ✓`).
/// Set by the position listener, cleared on Start/Clear/new endpoints.
final routeNoticeProvider = StateProvider<String?>((ref) => null);

/// Destination for which arrival was already asked about. Guards the
/// arrival confirmation so `Keep going` isn't re-prompted on every fix;
/// any new destination re-arms automatically.
final arrivalAskedForProvider = StateProvider<LatLng?>((ref) => null);

/// Active travel mode for the route card tabs (Task 5). Drive/bike/foot
/// only — transit is out of scope (no free GTFS wiring).
///
/// Changes here re-run [routesProvider] (the single source for the map +
/// guidance) but NOT [modeEtasProvider], which caches one request per mode.
final routeModeProvider = StateProvider<RouteMode>((ref) => RouteMode.drive);

/// Avoid prefs for the drive route (W2-3).
///
/// When any is true the route request switches to the free keyless Valhalla
/// endpoint with explicit `costing_options.auto` 0|1 values (probed HTTP
/// 200); with none active the existing OSRM path is unchanged. Bike/foot
/// avoid is unsupported (OSRM rejects `exclude` — probed 400) and the UI
/// disables those toggles with an honest reason.
final avoidTollsProvider = StateProvider<bool>((ref) => false);
final avoidHighwaysProvider = StateProvider<bool>((ref) => false);
final avoidFerriesProvider = StateProvider<bool>((ref) => false);

/// Active avoid selection consumed by [routesProvider].
final avoidOptionsProvider = Provider<AvoidOptions>((ref) {
  return AvoidOptions(
    toll: ref.watch(avoidTollsProvider),
    motorway: ref.watch(avoidHighwaysProvider),
    ferry: ref.watch(avoidFerriesProvider),
  );
});

/// Whether avoid options can be honoured for [mode].
///
/// Only drive: the free OSRM bike/foot profiles expose no avoid classes
/// (probed HTTP 400), so those modes keep the honest disabled state.
bool avoidOptionsSupportedForMode(RouteMode mode) => mode == RouteMode.drive;

/// Intermediate stops, inserted between origin and destination.
///
/// Capped at [maxWaypoints] (5) - one request per edit keeps the free
/// OSRM/Valhalla hosts within fair use regardless of stop count.
/// Written by the sheet's `Add stops` / stop-editing controls; cleared by
/// [setRouteEndpoints]/[clearRoute] (new endpoints invalidate old stops).
final waypointsProvider = StateProvider<List<LatLng>>((ref) => const []);

/// Maximum intermediate stops ([waypointsProvider]).
///
/// Organic Maps supports multiple route points; 5 keeps every request one
/// single OSRM/Valhalla call (fair-use: no fan-out per stop).
const maxWaypoints = 5;

/// Appends [stop] to [waypointsProvider] (max [maxWaypoints]; extra taps
/// hold). Resets the selected alternate (a waypoint refetch can return
/// fewer alternates — same reset as [setRouteEndpoints]).
void addWaypoint(WidgetRef ref, LatLng stop) => addWaypointFrom(ref.read, stop);

/// [addWaypoint] for non-widget callers/tests.
void addWaypointFrom(ProviderReader read, LatLng stop) {
  final current = read(waypointsProvider);
  if (current.length >= maxWaypoints) return;
  if (!isValidRoutePoint(stop)) return;
  read(waypointsProvider.notifier).state = [...current, stop];
  read(selectedRouteIndexProvider.notifier).state = 0;
}

/// Replaces the stop at [index] with [stop] (clamped; never throws).
void replaceWaypoint(WidgetRef ref, int index, LatLng stop) =>
    replaceWaypointFrom(ref.read, index, stop);

/// [replaceWaypoint] for non-widget callers/tests.
void replaceWaypointFrom(ProviderReader read, int index, LatLng stop) {
  final current = read(waypointsProvider);
  if (current.isEmpty || !isValidRoutePoint(stop)) return;
  final clamped = index.clamp(0, current.length - 1);
  read(waypointsProvider.notifier).state = [
    for (var i = 0; i < current.length; i++) i == clamped ? stop : current[i],
  ];
  read(selectedRouteIndexProvider.notifier).state = 0;
}

/// Moves the stop at [from] to position [to] (both clamped; never throws).
void moveWaypoint(WidgetRef ref, int from, int to) =>
    moveWaypointFrom(ref.read, from, to);

/// [moveWaypoint] for non-widget callers/tests.
void moveWaypointFrom(ProviderReader read, int from, int to) {
  final current = read(waypointsProvider);
  if (current.length < 2) return;
  final source = from.clamp(0, current.length - 1);
  final target = to.clamp(0, current.length - 1);
  if (source == target) return;
  final next = [...current];
  final stop = next.removeAt(source);
  next.insert(target, stop);
  read(waypointsProvider.notifier).state = next;
  read(selectedRouteIndexProvider.notifier).state = 0;
}

/// Removes the stop at [index] (clamped like [selectedRouteIndexProvider]
/// readers: a reroute can shrink the list under a stale index). No-op
/// when empty; resets the selected alternate. Never throws.
void removeWaypoint(WidgetRef ref, int index) =>
    removeWaypointFrom(ref.read, index);

/// [removeWaypoint] for non-widget callers/tests.
void removeWaypointFrom(ProviderReader read, int index) {
  final current = read(waypointsProvider);
  if (current.isEmpty) return;
  final clamped = index.clamp(0, current.length - 1);
  read(waypointsProvider.notifier).state = [
    for (var i = 0; i < current.length; i++)
      if (i != clamped) current[i],
  ];
  read(selectedRouteIndexProvider.notifier).state = 0;
}

/// All routes for [routeOriginProvider] → [routeDestinationProvider] in
/// the active [routeModeProvider], via [waypointsProvider] (max 3),
/// best-first (OSRM `alternatives=true`).
///
/// Empty while either endpoint is unset or the fetch fails (offline,
/// rate-limited, no route) — consumers render the no-route state.
///
/// The single source for the map line, the sheet option cards and guidance;
/// [modeEtasProvider] is the separate per-mode ETA fetch (it must not reuse
/// this value — that was the mode-blind Drive ETA bug).
final routesProvider = FutureProvider<List<TripRoute>>((ref) async {
  final origin = ref.watch(routeOriginProvider);
  final destination = ref.watch(routeDestinationProvider);
  if (origin == null || destination == null) return const [];
  final mode = ref.watch(routeModeProvider);
  final waypoints = ref.watch(waypointsProvider);
  // W2-3: avoid options switch the request to Valhalla (drive only); this
  // provider is the single refetch point, so a toggle costs exactly one
  // request and the index guard below clamps the selection afterwards
  // (audit §6.1/§6.8 - no reroute logic in a widget).
  final avoidOptions = ref.watch(avoidOptionsProvider);
  return ref.watch(routingRepositoryProvider).fetchRoutesWithOptions(
        origin: origin,
        destination: destination,
        mode: mode,
        waypoints: waypoints,
        avoidOptions: avoidOptions,
      );
});

/// The current route request as a shareable [RouteLink], or null when the
/// endpoints are unset.
///
/// Uses the same link format the deep-link parser accepts (W1-5), so a shared
/// route round-trips: origin, destination, up to [maxRouteLinkWaypoints]
/// stops and the travel mode.
RouteLink? currentRouteLink(ProviderReader read) {
  final origin = read(routeOriginProvider);
  final destination = read(routeDestinationProvider);
  if (origin == null || destination == null) return null;
  return RouteLink(
    origin: origin,
    destination: destination,
    waypoints: read(waypointsProvider).take(maxRouteLinkWaypoints).toList(),
    mode: switch (read(routeModeProvider)) {
      RouteMode.drive => LinkTravelMode.drive,
      RouteMode.bike => LinkTravelMode.bike,
      RouteMode.foot => LinkTravelMode.foot,
    },
  );
}

/// Clamps [selectedRouteIndexProvider] on every [routesProvider] emission.
///
/// A refetch can return fewer alternates than the stored index (audit §6.1),
/// so the shared selection itself must stay in range; every reader also
/// clamps defensively. [routeProvider] watches this guard, which means any
/// route consumer arms it — and the "on every emission" hook is a listener
/// (outside build), never a write during build.
final routeIndexGuardProvider = Provider<void>((ref) {
  ref.listen<AsyncValue<List<TripRoute>>>(routesProvider, (_, next) {
    final routes = next.value ?? const <TripRoute>[];
    final maxIndex = routes.isEmpty ? 0 : routes.length - 1;
    final selected = ref.read(selectedRouteIndexProvider);
    final clamped =
        selected < 0 ? 0 : (selected > maxIndex ? maxIndex : selected);
    if (clamped != selected) {
      ref.read(selectedRouteIndexProvider.notifier).state = clamped;
    }
  });
});

/// Stable identity of one route request (endpoints + ordered waypoints).
///
/// Pure: used by [ModeEtaCache] to invalidate cached per-mode ETAs exactly
/// when the requested route changes (mode is deliberately NOT part of it —
/// flipping tabs must not refetch a mode that already resolved).
String routeRequestSignature(
  LatLng origin,
  LatLng destination,
  List<LatLng> waypoints,
) {
  String point(LatLng p) =>
      '${p.latitude.toStringAsFixed(6)},${p.longitude.toStringAsFixed(6)}';
  return [origin, ...waypoints, destination].map(point).join(';');
}

/// Per-mode first-route ETA cache (one request per mode per route request).
///
/// [modeEtasProvider] used to reuse `routesProvider.first` for Drive, which
/// follows the ACTIVE mode — with Bike selected, the Drive tab showed bike's
/// ETA (audit §5.1). Now every mode owns an independent request, cached until
/// the requested route changes, so the tabs cost at most 3 requests per
/// endpoint change and none on a tab flip.
class ModeEtaCache {
  String? _signature;
  final Map<RouteMode, Future<TripRoute?>> _byMode = {};

  /// ETAs for the current request signature, fetching only modes that have
  /// no in-flight/resolved request yet. Never throws: a failed mode is null.
  Future<Map<RouteMode, TripRoute?>> etasFor({
    required RoutingRepository repo,
    required LatLng origin,
    required LatLng destination,
    List<LatLng> waypoints = const [],
  }) async {
    final signature = routeRequestSignature(origin, destination, waypoints);
    if (signature != _signature) {
      _signature = signature;
      _byMode.clear();
    }
    // Kick every mode off before awaiting any of them (discarded futures
    // still run; the previous bug fired bike+foot in parallel and the drive
    // request is independent too).
    final pending = <RouteMode, Future<TripRoute?>>{
      for (final mode in RouteMode.values)
        mode: _byMode.putIfAbsent(
          mode,
          () => _firstRouteFor(
            repo: repo,
            mode: mode,
            origin: origin,
            destination: destination,
            waypoints: waypoints,
          ),
        ),
    };
    final etas = <RouteMode, TripRoute?>{};
    for (final entry in pending.entries) {
      etas[entry.key] = await entry.value;
    }
    return etas;
  }

  /// One independent request per mode; null on empty/failure (never throws).
  Future<TripRoute?> _firstRouteFor({
    required RoutingRepository repo,
    required RouteMode mode,
    required LatLng origin,
    required LatLng destination,
    required List<LatLng> waypoints,
  }) async {
    try {
      final routes = await repo.fetchRoutesForMode(
        origin: origin,
        destination: destination,
        mode: mode,
        waypoints: waypoints,
      );
      return routes.isEmpty ? null : routes.first;
    } catch (_) {
      return null;
    }
  }
}

/// Cache instance shared by [modeEtasProvider] for the app's lifetime.
final modeEtaCacheProvider = Provider<ModeEtaCache>((ref) => ModeEtaCache());

/// Per-mode first-route ETAs for the mode tabs (Task 5).
///
/// Drive/bike/foot each come from their OWN request (cached per mode — see
/// [ModeEtaCache]). Deliberately does NOT watch [routeModeProvider]: the tabs
/// must show independent ETAs and a mode flip must not refetch them.
/// Empty while endpoints are unset; a mode whose request failed is null —
/// its tab falls back to the bare mode name. Never throws.
final modeEtasProvider =
    FutureProvider<Map<RouteMode, TripRoute?>>((ref) async {
  final origin = ref.watch(routeOriginProvider);
  final destination = ref.watch(routeDestinationProvider);
  if (origin == null || destination == null) return const {};
  final waypoints = ref.watch(waypointsProvider);
  return ref.watch(modeEtaCacheProvider).etasFor(
        repo: ref.watch(routingRepositoryProvider),
        origin: origin,
        destination: destination,
        waypoints: waypoints,
      );
});

/// Currently selected route (see [selectedRouteIndexProvider]).
///
/// Null while no routes are loaded — consumers render the no-route state.
/// Kept (rather than reading [routesProvider] everywhere) so the map and
/// sheet share one selection.
final routeProvider = FutureProvider<TripRoute?>((ref) async {
  // Arms the index guard (clamp on every routes emission, audit §6.1).
  ref.watch(routeIndexGuardProvider);
  final routes = await ref.watch(routesProvider.future);
  if (routes.isEmpty) return null;
  final selected = ref.watch(selectedRouteIndexProvider);
  return routes[selected.clamp(0, routes.length - 1)];
});

/// Minimal provider reader shared by widget and non-widget entry points.
///
/// `WidgetRef.read` and `ProviderContainer.read` both match this type, so the
/// Android Auto bridge can reuse the exact same route/demo/exit functions the
/// phone UI calls (single source of truth instead of a second implementation).
typedef ProviderReader = T Function<T>(ProviderListenable<T> provider);

/// Sets both route endpoints in one call (avoids a double-fetch flash).
/// Resets the selected alternate, any transient notice, and stale
/// [waypointsProvider] stops (new endpoints invalidate old stops).
void setRouteEndpoints(WidgetRef ref, LatLng? origin, LatLng? destination) {
  setRouteEndpointsFrom(ref.read, origin, destination);
}

/// [setRouteEndpoints] for non-widget callers (car bridge).
void setRouteEndpointsFrom(
  ProviderReader read,
  LatLng? origin,
  LatLng? destination,
) {
  read(routeOriginProvider.notifier).state = origin;
  read(routeDestinationProvider.notifier).state = destination;
  read(selectedRouteIndexProvider.notifier).state = 0;
  read(waypointsProvider.notifier).state = const [];
  read(routeNoticeProvider.notifier).state = null;
}

/// Starts free in-app routing to [destination] over OSRM (no keys).
///
/// Origin is the last GPS fix when known, else the default trip area; the
/// caller may show a notice when true is returned (no fix). Enables follow-me
/// so the camera tracks the user. All navigation stays in-app.
///
/// Shared by the vibe sheet's Navigate/Search controls and the Android Auto
/// `selectSearchResult` command.
bool startRouteTo(ProviderReader read, LatLng destination) {
  final fix = read(myPositionProvider);
  final origin = fix ?? const LatLng(defaultMapCenterLat, defaultMapCenterLng);
  setRouteEndpointsFrom(read, origin, destination);
  read(navigatingProvider.notifier).state = true;
  read(mapFollowModeProvider.notifier).state = FollowMode.me;
  return fix == null;
}

/// Starts the scripted demo convoy to Bhosari (Abhi + Bapu + Me).
///
/// Destination prefers the pinned search result, else the canned Bhosari
/// coordinates. Origin is the last GPS fix when known, else the trip area.
/// Fetches the live route; on failure the canned route backs the pacers so the
/// demo never dies on stage. Me navigates through the normal guidance stack.
///
/// Returns true when the offline (canned) route backs the demo. Single entry
/// point shared by the vibe-sheet demo button and the Android Auto `startDemo`
/// command.
Future<bool> startDemoConvoy(ProviderReader read) async {
  const fallback = LatLng(defaultMapCenterLat, defaultMapCenterLng);
  final focus = read(searchFocusProvider);
  final dest = focus != null
      ? LatLng(focus.lat, focus.lng)
      : demoBhosariDestination;
  final origin = read(myPositionProvider) ?? fallback;
  setRouteEndpointsFrom(read, origin, dest);
  List<LatLng> points = demoBhosariRoute.points;
  var offline = false;
  try {
    final routes = await read(routesProvider.future);
    if (routes.isNotEmpty) {
      final selected = read(selectedRouteIndexProvider);
      points = routes[selected.clamp(0, routes.length - 1)].points;
    } else {
      offline = true;
    }
  } catch (_) {
    offline = true;
  }
  read(demoRepositoryProvider.notifier).state =
      DemoConvoyRepository(tripId: demoTripId, routePoints: points);
  read(selectedTripIdProvider.notifier).state = demoTripId;
  read(navigatingProvider.notifier).state = true;
  read(mapFollowModeProvider.notifier).state = FollowMode.me;
  return offline;
}

/// Swaps origin and destination (Maps swap control) and refetches.
void swapRouteEndpoints(WidgetRef ref) {
  final origin = ref.read(routeOriginProvider);
  final destination = ref.read(routeDestinationProvider);
  setRouteEndpoints(ref, destination, origin);
}

/// Clears the route and exits navigation mode.
void clearRoute(WidgetRef ref) => clearRouteFrom(ref.read);

/// [clearRoute] for non-widget callers (car bridge).
void clearRouteFrom(ProviderReader read) {
  read(navigatingProvider.notifier).state = false;
  read(routeOriginProvider.notifier).state = null;
  read(routeDestinationProvider.notifier).state = null;
  read(waypointsProvider.notifier).state = const [];
}

/// Full navigation exit: stops the mock drive, drops a running demo
/// convoy (override + selection), then clears the route and follow mode.
///
/// Every End/X control must route through here so no demo residue or
/// stray timers survive guidance (audit §6.9 - the car End included).
void exitNavigation(WidgetRef ref) => exitNavigationFrom(ref.read);

/// [exitNavigation] for non-widget callers (Android Auto command dispatcher).
///
/// Thin wrapper over the same body as the widget entry so the two can never
/// drift: the car End must clear exactly what the phone End clears.
void exitNavigationFrom(ProviderReader read) {
  read(driveSimulatorProvider).stop();
  read(simulatingProvider.notifier).state = false;
  // Dispose the demo repo (cancels the pacer timer + closes its stream)
  // before dropping the override so nothing ticks after exit.
  read(demoRepositoryProvider)?.dispose();
  read(demoRepositoryProvider.notifier).state = null;
  read(selectedTripIdProvider.notifier).state = null;
  clearRouteFrom(read);
  read(mapFollowModeProvider.notifier).state = FollowMode.none;
}
