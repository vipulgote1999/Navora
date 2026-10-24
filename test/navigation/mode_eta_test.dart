import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:navora/features/navigation/route_models.dart';
import 'package:navora/features/navigation/route_providers.dart';
import 'package:navora/features/navigation/routing_repository.dart';

/// Regression proof for the mode-blind Drive ETA bug (audit §5.1):
/// `modeEtasProvider` used to reuse `routesProvider.first`, which follows the
/// ACTIVE mode — with Bike selected the Drive tab showed bike's ETA.
const _origin = LatLng(18.6545, 73.9412);
const _destination = LatLng(18.5204, 73.8567);
const _destination2 = LatLng(18.6000, 73.9000);

/// Per-mode fake durations: drive 10 min, bike 20 min, foot 60 min.
double _durationFor(RouteMode mode) => switch (mode) {
      RouteMode.drive => 600,
      RouteMode.bike => 1200,
      RouteMode.foot => 3600,
    };

TripRoute _routeFor(RouteMode mode) => TripRoute(
      points: const [
        LatLng(18.6545, 73.9412),
        LatLng(18.6000, 73.9000),
        LatLng(18.5204, 73.8567),
      ],
      distanceM: 6000,
      durationS: _durationFor(mode),
      steps: const [],
    );

class _FakeRoutingRepository extends RoutingRepository {
  final Map<RouteMode, int> calls = {};
  final Set<RouteMode> failing = {};

  int get totalCalls => calls.values.fold(0, (a, b) => a + b);

  /// Simulates a refetch returning fewer alternates (clamp regression guard).
  int routeCount = 1;

  @override
  Future<List<TripRoute>> fetchRoutesForMode({
    required LatLng origin,
    required LatLng destination,
    required RouteMode mode,
    List<LatLng> waypoints = const [],
    client,
  }) async {
    calls[mode] = (calls[mode] ?? 0) + 1;
    if (failing.contains(mode)) {
      throw Exception('boom');
    }
    final route = _routeFor(mode);
    return [for (var i = 0; i < routeCount; i++) route];
  }
}

ProviderContainer _containerWithEndpoints(_FakeRoutingRepository repo) {
  final container = ProviderContainer(
    overrides: [routingRepositoryProvider.overrideWithValue(repo)],
  );
  addTearDown(container.dispose);
  container.read(routeOriginProvider.notifier).state = _origin;
  container.read(routeDestinationProvider.notifier).state = _destination;
  return container;
}

void main() {
  test('drive ETA is independent of the active mode (bike active)', () async {
    final repo = _FakeRoutingRepository();
    final container = _containerWithEndpoints(repo);
    container.read(routeModeProvider.notifier).state = RouteMode.bike;

    final routes = await container.read(routesProvider.future);
    expect(routes, isNotEmpty);
    // routesProvider stays the single source for map + guidance and follows
    // the selected mode: bike's 20 min route, not drive's 10 min one.
    expect(routes.first.durationS, 1200);

    final etas = await container.read(modeEtasProvider.future);
    expect(etas[RouteMode.drive], isNotNull);
    expect(etas[RouteMode.bike], isNotNull);
    expect(etas[RouteMode.foot], isNotNull);
    // Shared formatter — never separate ETA math (regression guard #4).
    expect(formatLongDuration(etas[RouteMode.drive]!.durationS), '10 min');
    expect(formatLongDuration(etas[RouteMode.bike]!.durationS), '20 min');
    // 60 min of walking formats through the shared helper as a full hour.
    expect(formatLongDuration(etas[RouteMode.foot]!.durationS), '1 hr');
    // The specific old bug: the Drive tab showed bike's 20 min.
    expect(etas[RouteMode.drive]!.durationS, isNot(routes.first.durationS));
  });

  test('switching the mode emits a cached drive ETA without refetching',
      () async {
    final repo = _FakeRoutingRepository();
    final container = _containerWithEndpoints(repo);
    container.read(routeModeProvider.notifier).state = RouteMode.bike;
    await container.read(routesProvider.future);
    await container.read(modeEtasProvider.future);
    // One request per mode for the ETAs (+ the bike preview request).
    expect(repo.calls[RouteMode.drive], 1);
    expect(repo.calls[RouteMode.foot], 1);
    final beforeSwitch = Map<RouteMode, int>.from(repo.calls);

    // Switching the tab must not refetch an already cached mode request.
    container.read(routeModeProvider.notifier).state = RouteMode.drive;
    final driveRoutes = await container.read(routesProvider.future);
    expect(driveRoutes.first.durationS, 600);
    final afterPreview = Map<RouteMode, int>.from(repo.calls);

    final etas = await container.read(modeEtasProvider.future);
    expect(repo.calls, afterPreview);
    expect(etas[RouteMode.drive]!.durationS, 600);
    // Sanity: the preview refetched drive (routesProvider follows the mode)
    // and the ETA cache did not (drive request count was already spent).
    expect(afterPreview[RouteMode.drive],
        greaterThanOrEqualTo(beforeSwitch[RouteMode.drive]!));
  });

  test('mode switch does not refetch the other cached modes either', () async {
    final repo = _FakeRoutingRepository();
    final container = _containerWithEndpoints(repo);
    await container.read(modeEtasProvider.future);
    final before = Map<RouteMode, int>.from(repo.calls);
    expect(before[RouteMode.bike], 1);
    expect(before[RouteMode.foot], 1);

    container.read(routeModeProvider.notifier).state = RouteMode.bike;
    await container.read(routesProvider.future);
    final afterPreview = Map<RouteMode, int>.from(repo.calls);
    // Preview fetched bike, nothing else.
    expect(afterPreview[RouteMode.drive], before[RouteMode.drive]);
    expect(afterPreview[RouteMode.foot], before[RouteMode.foot]);

    await container.read(modeEtasProvider.future);
    expect(repo.calls, afterPreview);
  });

  test('a new endpoint signature refetches every mode once', () async {
    final repo = _FakeRoutingRepository();
    final container = _containerWithEndpoints(repo);
    await container.read(modeEtasProvider.future);
    final first = Map<RouteMode, int>.from(repo.calls);

    container.read(routeDestinationProvider.notifier).state = _destination2;
    final etas = await container.read(modeEtasProvider.future);
    expect(etas, hasLength(3));
    for (final mode in RouteMode.values) {
      expect(repo.calls[mode], first[mode]! + 1);
    }
  });

  test('no endpoints emits an empty map and never hits the network', () async {
    final repo = _FakeRoutingRepository();
    final container = ProviderContainer(
      overrides: [routingRepositoryProvider.overrideWithValue(repo)],
    );
    addTearDown(container.dispose);

    final etas = await container.read(modeEtasProvider.future);
    expect(etas, isEmpty);
    expect(repo.totalCalls, 0);
  });

  test('a failing mode degrades to null without throwing', () async {
    final repo = _FakeRoutingRepository()..failing.add(RouteMode.bike);
    final container = _containerWithEndpoints(repo);

    final etas = await container.read(modeEtasProvider.future);
    expect(etas[RouteMode.drive], isNotNull);
    expect(etas[RouteMode.bike], isNull);
    expect(etas[RouteMode.foot], isNotNull);
  });
}
