import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:navora/features/navigation/route_models.dart';
import 'package:navora/features/navigation/route_providers.dart';
import 'package:navora/features/navigation/routing_repository.dart';

/// Route-selection + endpoint tests (post dead-stack removal).
///
/// The legacy `activeRouteProvider`/`routeLoadingProvider`/
/// `routeErrorProvider`/`fetchRoute(Ref)` tests were deleted with that stack;
/// these keep the live contract covered: endpoints, empty state, mode
/// following and the route-index clamp (audit §6.1).
const _origin = LatLng(18.6545, 73.9412);
const _destination = LatLng(18.5204, 73.8567);
const _destination2 = LatLng(18.6000, 73.9000);

double _durationFor(RouteMode mode) => switch (mode) {
      RouteMode.drive => 600,
      RouteMode.bike => 1200,
      RouteMode.foot => 3600,
    };

TripRoute _route(int index, RouteMode mode) => TripRoute(
      points: [
        const LatLng(18.6545, 73.9412),
        LatLng(18.60 + index * 0.001, 73.90),
        const LatLng(18.5204, 73.8567),
      ],
      distanceM: 6000 + index * 100,
      durationS: _durationFor(mode) + index * 60,
      steps: const [],
    );

class _FakeRoutingRepository extends RoutingRepository {
  int calls = 0;
  int routeCount = 3;
  RouteMode? lastMode;

  @override
  Future<List<TripRoute>> fetchRoutesForMode({
    required LatLng origin,
    required LatLng destination,
    required RouteMode mode,
    List<LatLng> waypoints = const [],
    client,
  }) async {
    calls += 1;
    lastMode = mode;
    return [for (var i = 0; i < routeCount; i++) _route(i, mode)];
  }
}

ProviderContainer _container(_FakeRoutingRepository repo) {
  final container = ProviderContainer(
    overrides: [routingRepositoryProvider.overrideWithValue(repo)],
  );
  addTearDown(container.dispose);
  return container;
}

void _setEndpoints(ProviderContainer container, LatLng origin,
    LatLng destination) {
  container.read(routeOriginProvider.notifier).state = origin;
  container.read(routeDestinationProvider.notifier).state = destination;
  container.read(selectedRouteIndexProvider.notifier).state = 0;
  container.read(waypointsProvider.notifier).state = const [];
}

void main() {
  test('routesProvider is empty (no fetch) while endpoints are unset',
      () async {
    final repo = _FakeRoutingRepository();
    final container = _container(repo);
    expect(await container.read(routesProvider.future), isEmpty);
    expect(repo.calls, 0);
    expect(await container.read(routeProvider.future), isNull);
  });

  test('routesProvider refetches when the endpoints change', () async {
    final repo = _FakeRoutingRepository();
    final container = _container(repo);
    _setEndpoints(container, _origin, _destination);
    expect(await container.read(routesProvider.future), hasLength(3));
    expect(repo.calls, 1);

    _setEndpoints(container, _origin, _destination2);
    await container.read(routesProvider.future);
    expect(repo.calls, 2);
  });

  test('selectedRouteIndex is clamped when a refetch returns fewer alternates',
      () async {
    final repo = _FakeRoutingRepository();
    final container = _container(repo);
    _setEndpoints(container, _origin, _destination);
    await container.read(routesProvider.future);
    // Reading routeProvider arms the clamp guard (the map + guidance share
    // this selection through it).
    expect(await container.read(routeProvider.future), isNotNull);
    expect(container.read(selectedRouteIndexProvider), 0);

    // Select the third alternate, then let a refetch shrink to one route
    // (the same shape a shorter OSRM response takes). The selection is
    // deliberately NOT reset here — only the clamp may fix it.
    container.read(selectedRouteIndexProvider.notifier).state = 2;
    repo.routeCount = 1;
    container.read(routeDestinationProvider.notifier).state = _destination2;
    await container.read(routesProvider.future);
    await Future<void>.delayed(Duration.zero);
    expect(container.read(selectedRouteIndexProvider), 0);
    final selectedRoute = await container.read(routeProvider.future);
    expect(selectedRoute, isNotNull);
    expect(selectedRoute!.durationS, 600);
  });

  test('routesProvider follows the active mode (single map/guidance source)',
      () async {
    final repo = _FakeRoutingRepository();
    final container = _container(repo);
    _setEndpoints(container, _origin, _destination);

    container.read(routeModeProvider.notifier).state = RouteMode.foot;
    final footRoutes = await container.read(routesProvider.future);
    expect(footRoutes.first.durationS, 3600);
    expect(repo.lastMode, RouteMode.foot);

    container.read(routeModeProvider.notifier).state = RouteMode.drive;
    final driveRoutes = await container.read(routesProvider.future);
    expect(driveRoutes.first.durationS, 600);
    expect(repo.lastMode, RouteMode.drive);
  });
}
