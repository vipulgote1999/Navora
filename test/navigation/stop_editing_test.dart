import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:navora/core/links/link_parser.dart';
import 'package:navora/features/navigation/avoid_options.dart';
import 'package:navora/features/navigation/route_models.dart';
import 'package:navora/features/navigation/route_providers.dart';
import 'package:navora/features/navigation/routing_repository.dart';

/// W2-3: stop editing (replace/remove/reorder, cap 5), malformed input
/// hygiene, truthful route-attribute badges and the shared route link.

const _origin = LatLng(18.6545, 73.9412);
const _dest = LatLng(18.6645, 73.9512);
const _a = LatLng(18.65, 73.94);
const _b = LatLng(18.66, 73.945);
const _c = LatLng(18.67, 73.95);

class _RecordingRepo extends RoutingRepository {
  final requests = <({List<LatLng> waypoints, AvoidOptions avoid})>[];

  @override
  Future<List<TripRoute>> fetchRoutesForMode({
    required LatLng origin,
    required LatLng destination,
    required RouteMode mode,
    List<LatLng> waypoints = const [],
    http.Client? client,
  }) async {
    requests.add((waypoints: waypoints, avoid: const AvoidOptions()));
    return const [];
  }

  @override
  Future<List<TripRoute>> fetchRoutesWithOptions({
    required LatLng origin,
    required LatLng destination,
    required RouteMode mode,
    List<LatLng> waypoints = const [],
    AvoidOptions avoidOptions = const AvoidOptions(),
    http.Client? client,
  }) async {
    requests.add((waypoints: waypoints, avoid: avoidOptions));
    return const [];
  }
}

ProviderContainer _container(_RecordingRepo repo) {
  final container = ProviderContainer(overrides: [
    routingRepositoryProvider.overrideWithValue(repo),
    routeOriginProvider.overrideWith((ref) => _origin),
    routeDestinationProvider.overrideWith((ref) => _dest),
  ]);
  addTearDown(container.dispose);
  return container;
}

void main() {
  group('waypoint editing', () {
    test('add caps at five stops with an honest constant', () {
      expect(maxWaypoints, 5);
      final container = _container(_RecordingRepo());
      for (var i = 0; i < 8; i++) {
        addWaypointFrom(container.read, LatLng(18.0 + i / 100, 73.0));
      }
      expect(container.read(waypointsProvider), hasLength(5));
      expect(
        container.read(waypointsProvider).first,
        const LatLng(18.0, 73.0),
        reason: 'extra taps hold, they never evict existing stops',
      );
    });

    test('replace updates only that stop; move reorders; remove drops', () {
      final container = _container(_RecordingRepo());
      addWaypointFrom(container.read, _a);
      addWaypointFrom(container.read, _b);
      addWaypointFrom(container.read, _c);

      replaceWaypointFrom(container.read, 1, const LatLng(18.61, 73.946));
      expect(container.read(waypointsProvider), [
        _a,
        const LatLng(18.61, 73.946),
        _c,
      ]);

      moveWaypointFrom(container.read, 0, 2);
      expect(container.read(waypointsProvider), [
        const LatLng(18.61, 73.946),
        _c,
        _a,
      ]);

      removeWaypointFrom(container.read, 1);
      expect(container.read(waypointsProvider), [
        const LatLng(18.61, 73.946),
        _a,
      ]);
    });

    test('stale indexes are clamped and never throw', () {
      final container = _container(_RecordingRepo());
      addWaypointFrom(container.read, _a);
      replaceWaypointFrom(container.read, 99, _b);
      expect(container.read(waypointsProvider).single, _b);
      moveWaypointFrom(container.read, -5, 99);
      expect(container.read(waypointsProvider), hasLength(1));
      removeWaypointFrom(container.read, 42);
      expect(container.read(waypointsProvider), isEmpty);
    });
  });

  group('every edit refetches exactly once', () {
    test('add/replace/move/remove each trigger one route request', () async {
      final repo = _RecordingRepo();
      final container = _container(repo);
      await container.read(routesProvider.future);
      await container.read(routeProvider.future);
      expect(repo.requests, hasLength(1));

      addWaypointFrom(container.read, _a);
      await container.read(routesProvider.future);
      expect(repo.requests, hasLength(2));
      expect(repo.requests.last.waypoints, [_a]);

      replaceWaypointFrom(container.read, 0, _b);
      await container.read(routesProvider.future);
      expect(repo.requests, hasLength(3));
      expect(repo.requests.last.waypoints, [_b]);

      addWaypointFrom(container.read, _c);
      await container.read(routesProvider.future);
      expect(repo.requests.last.waypoints, [_b, _c]);

      moveWaypointFrom(container.read, 0, 1);
      await container.read(routesProvider.future);
      expect(repo.requests.last.waypoints, [_c, _b]);

      removeWaypointFrom(container.read, 0);
      await container.read(routesProvider.future);
      expect(repo.requests.last.waypoints, [_b]);

      // Emptying the stop list returns to plain origin -> destination.
      removeWaypointFrom(container.read, 0);
      await container.read(routesProvider.future);
      expect(repo.requests.last.waypoints, isEmpty);
    });
  });

  group('malformed waypoints never reach a request', () {
    test('sanitizeRoutePoints drops non-finite and out-of-range points', () {
      final bad = <LatLng>[
        _a,
        const LatLng(double.nan, 73.9),
        const LatLng(18.6, double.infinity),
        const LatLng(200, 73.9),
        const LatLng(18.6, -400),
        _b,
      ];
      expect(sanitizeRoutePoints(bad), [_a, _b]);
      expect(isValidRoutePoint(_a), isTrue);
      expect(isValidRoutePoint(const LatLng(double.nan, 73.9)), isFalse);
    });

    test('OSRM coordinate string and Valhalla body skip malformed stops',
        () async {
      expect(
        osrmCoords(_origin, const [LatLng(200, 0), _a], _dest),
        '73.9412,18.6545;73.94,18.65;73.9512,18.6645',
      );

      Map<String, dynamic>? body;
      final client = MockClient((request) async {
        body = jsonDecode(request.body) as Map<String, dynamic>;
        return http.Response('{}', 500);
      });
      await RoutingRepository().fetchRoutesWithOptions(
        origin: _origin,
        destination: _dest,
        mode: RouteMode.drive,
        waypoints: const [LatLng(double.nan, 73.9), _a],
        avoidOptions: const AvoidOptions(toll: true),
        client: client,
      );
      final locations = body!['locations'] as List;
      expect(locations, hasLength(3));
      expect(locations[1], {'lat': 18.65, 'lon': 73.94});
    });
  });

  group('truthful route attribute badges', () {
    TripRoute routeWith({bool? toll, bool? highway, bool? ferry}) => TripRoute(
          points: const [_origin, _dest],
          distanceM: 1000,
          durationS: 60,
          steps: const [],
          hasToll: toll,
          hasHighway: highway,
          hasFerry: ferry,
        );

    test('only explicit true values render a badge', () {
      expect(routeAttributes(routeWith()), isEmpty);
      expect(routeAttributes(routeWith(toll: false, highway: false)), isEmpty);
      expect(
        routeAttributes(routeWith(toll: true, highway: true, ferry: true)),
        [RouteAttribute.toll, RouteAttribute.highway, RouteAttribute.ferry],
      );
      expect(routeAttributes(routeWith(ferry: true)), [RouteAttribute.ferry]);
    });

    test('badge labels are text (never colour-only) and toll price stays null',
        () {
      expect(routeAttributeLabel(RouteAttribute.toll), 'Toll road');
      expect(routeAttributeLabel(RouteAttribute.highway), 'Highway');
      expect(routeAttributeLabel(RouteAttribute.ferry), 'Ferry');
      expect(tollTextFor(routeWith(toll: true)), isNull);
      expect(tollTextFor(routeWith()), isNull);
    });
  });

  group('share route link', () {
    test('current link round-trips through buildRouteShareLink and the parser',
        () {
      final container = _container(_RecordingRepo());
      setRouteEndpointsFrom(container.read, _origin, _dest);
      container.read(waypointsProvider.notifier).state = [_a, _b, _c, _dest];
      container.read(routeModeProvider.notifier).state = RouteMode.bike;

      final link = currentRouteLink(container.read);
      expect(link, isNotNull);
      expect(link!.mode, LinkTravelMode.bike);
      expect(link.waypoints, hasLength(maxRouteLinkWaypoints),
          reason: 'the link format caps stops at 3');

      final shared = buildRouteShareLink(link);
      final parsed = parseAppLink(Uri.parse(shared));
      expect(parsed, isA<RouteLink>());
      final parsedRoute = parsed! as RouteLink;
      expect(parsedRoute.origin, _origin);
      expect(parsedRoute.destination, _dest);
      expect(parsedRoute.mode, LinkTravelMode.bike);
      expect(parsedRoute.waypoints, [_a, _b, _c]);

      final native = buildRouteNativeUri(link);
      final parsedNative = parseAppLink(native);
      expect(parsedNative, isA<RouteLink>());
      expect((parsedNative! as RouteLink).destination, _dest);
    });

    test('no endpoints means no link (share action stays disabled)', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      expect(currentRouteLink(container.read), isNull);
    });
  });
}
