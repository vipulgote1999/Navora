import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
import 'package:navora/core/links/deep_link_router.dart';
import 'package:navora/core/links/link_parser.dart';
import 'package:navora/features/navigation/route_models.dart';
import 'package:navora/features/navigation/route_providers.dart';
import 'package:navora/features/navigation/routing_repository.dart';

/// Routing fake that records the single request a deep link must trigger.
class _RecordingRoutingRepository extends RoutingRepository {
  final calls = <({
    LatLng origin,
    LatLng destination,
    RouteMode mode,
    List<LatLng> waypoints,
  })>[];

  @override
  Future<List<TripRoute>> fetchRoutesForMode({
    required LatLng origin,
    required LatLng destination,
    required RouteMode mode,
    List<LatLng> waypoints = const [],
    http.Client? client,
  }) async {
    calls.add((
      origin: origin,
      destination: destination,
      mode: mode,
      waypoints: waypoints,
    ));
    return const [];
  }
}

const LatLng _origin = LatLng(18.6545, 73.9412);
const LatLng _destination = LatLng(18.6645, 73.9512);
const LatLng _stop = LatLng(18.6580, 73.9450);

RouteLink _sampleLink({
  List<LatLng> waypoints = const [],
  LinkTravelMode mode = LinkTravelMode.drive,
}) =>
    RouteLink(
      origin: _origin,
      destination: _destination,
      waypoints: waypoints,
      mode: mode,
    );

void _expectSameRoute(RouteLink actual, RouteLink expected) {
  expect(actual.origin.latitude, closeTo(expected.origin.latitude, 1e-9));
  expect(actual.origin.longitude, closeTo(expected.origin.longitude, 1e-9));
  expect(actual.destination.latitude,
      closeTo(expected.destination.latitude, 1e-9));
  expect(actual.destination.longitude,
      closeTo(expected.destination.longitude, 1e-9));
  expect(actual.mode, expected.mode);
  expect(actual.waypoints, hasLength(expected.waypoints.length));
  for (var i = 0; i < expected.waypoints.length; i++) {
    expect(actual.waypoints[i].latitude,
        closeTo(expected.waypoints[i].latitude, 1e-9));
    expect(actual.waypoints[i].longitude,
        closeTo(expected.waypoints[i].longitude, 1e-9));
  }
}

void main() {
  group('route share link encoding', () {
    test('builds a canonical navora.app route link with all params', () {
      final shared = buildRouteShareLink(
        _sampleLink(waypoints: const [_stop], mode: LinkTravelMode.bike),
      );
      final uri = Uri.parse(shared);

      expect(uri.scheme, 'https');
      expect(uri.host, navoraWebHost);
      expect(uri.path, '/route');
      expect(uri.queryParameters['origin'], '18.654500,73.941200');
      expect(uri.queryParameters['destination'], '18.664500,73.951200');
      expect(uri.queryParameters['waypoints'], '18.658000,73.945000');
      expect(uri.queryParameters['mode'], 'bike');
    });

    test('caps waypoints at the shared max (3) when encoding', () {
      final shared = buildRouteShareLink(_sampleLink(waypoints: const [
        LatLng(18.6550, 73.9420),
        LatLng(18.6560, 73.9430),
        LatLng(18.6570, 73.9440),
        LatLng(18.6580, 73.9450),
      ]));
      final parsed = parseAppLink(Uri.parse(shared));
      expect(parsed, isA<RouteLink>());
      expect(
        (parsed as RouteLink).waypoints,
        hasLength(maxRouteLinkWaypoints),
      );
    });

    test('native navora://route alias carries the same request', () {
      final link = _sampleLink(waypoints: const [_stop], mode: LinkTravelMode.foot);
      final nativeUri = buildRouteNativeUri(link);

      expect(nativeUri.scheme, 'navora');
      expect(nativeUri.host, 'route');
      final parsed = parseAppLink(nativeUri);
      expect(parsed, isA<RouteLink>());
      _expectSameRoute(parsed as RouteLink, link);
    });
  });

  group('route share round-trip', () {
    test('parse recreates the same route request (same device)', () {
      final link =
          _sampleLink(waypoints: const [_stop], mode: LinkTravelMode.bike);
      final parsed = parseAppLink(Uri.parse(buildRouteShareLink(link)));
      expect(parsed, isA<RouteLink>());
      _expectSameRoute(parsed as RouteLink, link);
    });

    test('route link without waypoints or mode round-trips as drive', () {
      final parsed = parseAppLink(
        Uri.parse('https://navora.app/route?origin=18.654500,73.941200'
            '&destination=18.664500,73.951200'),
      );
      expect(parsed, isA<RouteLink>());
      final routeLink = parsed as RouteLink;
      expect(routeLink.waypoints, isEmpty);
      expect(routeLink.mode, LinkTravelMode.drive);
    });

    test('deep link triggers exactly one route fetch through the shared stack',
        () async {
      final fake = _RecordingRoutingRepository();
      final container = ProviderContainer(
        overrides: [routingRepositoryProvider.overrideWithValue(fake)],
      );
      addTearDown(container.dispose);

      final link =
          _sampleLink(waypoints: const [_stop], mode: LinkTravelMode.bike);
      final handled = DeepLinkRouter()
          .handleUri(container.read, Uri.parse(buildRouteShareLink(link)));
      expect(handled, isTrue);

      // Receiving device state: endpoints/stops/mode flow through the same
      // providers the route card uses (audit guards 1/2 - no local copy).
      final origin = container.read(routeOriginProvider);
      final destination = container.read(routeDestinationProvider);
      expect(origin, isNotNull);
      expect(destination, isNotNull);
      expect(origin!.latitude, closeTo(_origin.latitude, 1e-9));
      expect(origin.longitude, closeTo(_origin.longitude, 1e-9));
      expect(destination!.latitude, closeTo(_destination.latitude, 1e-9));
      final waypoints = container.read(waypointsProvider);
      expect(waypoints, hasLength(1));
      expect(waypoints.single.latitude, closeTo(_stop.latitude, 1e-9));
      expect(container.read(routeModeProvider), RouteMode.bike);

      // The single fetch is the shared routesProvider - one request only.
      await container.read(routesProvider.future);
      expect(fake.calls, hasLength(1));
      final call = fake.calls.single;
      expect(call.origin.latitude, closeTo(_origin.latitude, 1e-9));
      expect(call.destination.latitude, closeTo(_destination.latitude, 1e-9));
      expect(call.mode, RouteMode.bike);
      expect(call.waypoints, hasLength(1));
    });
  });

  group('hostile or oversized params are rejected safely', () {
    RouteLink? routeOf(String url) {
      final parsed = parseAppLink(Uri.parse(url));
      return parsed is RouteLink ? parsed : null;
    }

    test('unsupported mode / malformed or out-of-range coordinates', () {
      expect(
        routeOf('https://navora.app/route?origin=18.65,73.94'
            '&destination=18.66,73.95&mode=plane'),
        isNull,
      );
      expect(
        routeOf('https://navora.app/route?origin=NaN,73.94'
            '&destination=18.66,73.95'),
        isNull,
      );
      expect(
        routeOf('https://navora.app/route?origin=18.65,73.94'
            '&destination=91,73.95'),
        isNull,
      );
      expect(
        routeOf('https://navora.app/route?origin=18.65&destination=18.66,73.95'),
        isNull,
      );
      expect(routeOf('https://navora.app/route?origin=18.65,73.94'), isNull);
      expect(routeOf('https://navora.app/route?destination=18.66,73.95'), isNull);
    });

    test('a huge waypoint list is capped, not a crash', () {
      final many = List.generate(
        80,
        (i) => '18.${6500 + i},73.${9400 + i}',
      ).join('|');
      final route = routeOf('https://navora.app/route?origin=18.65,73.94'
          '&destination=18.66,73.95&waypoints=$many');
      expect(route, isNotNull);
      expect(route!.waypoints.length, lessThanOrEqualTo(maxRouteLinkWaypoints));
    });

    test('unknown query params are ignored; walk is an accepted foot alias', () {
      final route = routeOf('https://navora.app/route?origin=18.65,73.94'
          '&destination=18.66,73.95&mode=walk&utm_source=chat');
      expect(route, isNotNull);
      expect(route!.mode, LinkTravelMode.foot);
    });

    test('encoding non-finite coordinates yields a link the parser rejects',
        () {
      final broken = RouteLink(
        origin: const LatLng(double.nan, 73.94),
        destination: _destination,
      );
      expect(parseAppLink(Uri.parse(buildRouteShareLink(broken))), isNull);
    });

    test('native route alias is strict like the web link', () {
      final parsed = parseAppLink(
        Uri.parse('navora://route?origin=18.65,73.94&destination=18.66,73.95'),
      );
      expect(parsed, isA<RouteLink>());
      expect(
        parseAppLink(
          Uri.parse('navora://route?origin=18.65,73.94&destination=18.66,73.95'
              '&mode=boat'),
        ),
        isNull,
      );
      // A navora:// URI with another host is not a route link.
      expect(
        parseAppLink(
          Uri.parse('navora://place?origin=18.65,73.94'
              '&destination=18.66,73.95'),
        ),
        isNull,
      );
    });
  });
}
