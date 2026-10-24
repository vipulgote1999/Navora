import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:navora/features/navigation/avoid_options.dart';
import 'package:navora/features/navigation/route_models.dart';
import 'package:navora/features/navigation/route_providers.dart';
import 'package:navora/features/navigation/routing_repository.dart';
import 'package:navora/features/settings/settings_screen.dart';
import 'package:navora/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// W2-3: avoid options honoured through Valhalla (probed free endpoint).
///
/// Guarded here: drive+avoid sends EXACTLY the probed costing_options to
/// Valhalla and never OSRM; no avoid keeps the existing OSRM path; bike/foot
/// avoid is disabled honestly (OSRM rejects `exclude`, probed HTTP 400).

const _origin = LatLng(18.6545, 73.9412);
const _dest = LatLng(18.6645, 73.9512);
const _stop = LatLng(18.6580, 73.9450);

/// Precision-6 polyline encoder (Valhalla `shape`).
String encodePolyline6(List<LatLng> points) {
  final buffer = StringBuffer();
  var lastLat = 0;
  var lastLng = 0;
  void encode(int value) {
    var v = value < 0 ? ~(value << 1) : (value << 1);
    while (v >= 0x20) {
      buffer.writeCharCode((0x20 | (v & 0x1f)) + 63);
      v >>= 5;
    }
    buffer.writeCharCode(v + 63);
  }

  for (final point in points) {
    final lat = (point.latitude * 1e6).round();
    final lng = (point.longitude * 1e6).round();
    encode(lat - lastLat);
    encode(lng - lastLng);
    lastLat = lat;
    lastLng = lng;
  }
  return buffer.toString();
}

Map<String, dynamic> valhallaResponse({
  bool hasToll = true,
  bool hasHighway = true,
  bool hasFerry = false,
  int alternates = 1,
}) {
  final shape = encodePolyline6([_origin, _stop, _dest]);
  final trip = {
    'summary': {
      'length': 2.3,
      'time': 320,
      'has_toll': hasToll,
      'has_highway': hasHighway,
      'has_ferry': hasFerry,
    },
    'legs': [
      {
        'shape': shape,
        'maneuvers': [
          {
            'instruction': 'Head north on MG Road',
            'length': 0.4,
            'time': 60,
            'type': 1,
            'begin_shape_index': 0,
          },
          {
            'instruction': 'Turn right onto Nagar Road',
            'length': 1.9,
            'time': 260,
            'type': 10,
            'modifier': 'right',
            'begin_shape_index': 1,
          },
        ],
      },
    ],
  };
  return {
    'trip': trip,
    'alternates': [
      for (var i = 0; i < alternates; i++)
        {
          'trip': {
            'summary': {
              'length': 3.1,
              'time': 430,
              'has_toll': false,
              'has_highway': false,
              'has_ferry': false,
            },
            'legs': [
              {
                'shape': shape,
                'maneuvers': [
                  {
                    'instruction': 'Head north',
                    'length': 3.1,
                    'time': 430,
                    'type': 1,
                    'begin_shape_index': 0,
                  },
                ],
              },
            ],
          },
        },
    ],
  };
}

void main() {
  group('AvoidOptions', () {
    test('defaults are empty and distinct options are not', () {
      expect(const AvoidOptions().isEmpty, isTrue);
      expect(const AvoidOptions().isNotEmpty, isFalse);
      expect(const AvoidOptions(toll: true).isNotEmpty, isTrue);
      expect(const AvoidOptions().activeCount, 0);
      expect(
        const AvoidOptions(toll: true, motorway: true, ferry: true).activeCount,
        3,
      );
      expect(
        const AvoidOptions(toll: true),
        const AvoidOptions(toll: true),
      );
      expect(
        const AvoidOptions(toll: true),
        isNot(const AvoidOptions(motorway: true)),
      );
    });

    test('toValhallaCosting sends explicit 0/1 auto options (probed shape)', () {
      expect(
        toValhallaCosting(const AvoidOptions()),
        {
          'auto': {
            'use_tolls': 1,
            'use_highways': 1,
            'use_ferry': 1,
          },
        },
      );
      expect(
        toValhallaCosting(
          const AvoidOptions(toll: true, motorway: true, ferry: false),
        ),
        {
          'auto': {
            'use_tolls': 0,
            'use_highways': 0,
            'use_ferry': 1,
          },
        },
      );
      expect(
        toValhallaCosting(const AvoidOptions(ferry: true))['auto']!['use_ferry'],
        0,
      );
    });
  });

  group('RoutingRepository avoid path', () {
    test('drive + avoid POSTs Valhalla costing_options and never OSRM',
        () async {
      final requests = <http.Request>[];
      final client = MockClient((request) async {
        requests.add(request);
        return http.Response(jsonEncode(valhallaResponse()), 200);
      });
      final repo = RoutingRepository();
      final routes = await repo.fetchRoutesWithOptions(
        origin: _origin,
        destination: _dest,
        mode: RouteMode.drive,
        waypoints: const [_stop],
        avoidOptions: const AvoidOptions(toll: true, motorway: true),
        client: client,
      );

      expect(requests, hasLength(1),
          reason: 'exactly one request for one avoid route');
      final request = requests.single;
      expect(request.method, 'POST');
      expect(request.url.host, 'valhalla1.openstreetmap.de');
      expect(request.url.path, '/route');
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      expect(body['costing'], 'auto');
      expect(body['costing_options'], {
        'auto': {'use_tolls': 0, 'use_highways': 0, 'use_ferry': 1},
      });
      expect((body['locations'] as List), hasLength(3),
          reason: 'origin + stop + destination');
      expect((body['locations'] as List).first, {'lat': 18.6545, 'lon': 73.9412});
      expect(routes, isNotEmpty);
      expect(routes.first.hasToll, isTrue);
      expect(routes.first.hasHighway, isTrue);
      expect(routes.first.hasFerry, isFalse);
      expect(routes.first.points, isNotEmpty);
      expect(routes.first.steps, isNotEmpty);
    });

    test('no avoid options keeps the OSRM request (no Valhalla)', () async {
      final urls = <Uri>[];
      final client = MockClient((request) async {
        urls.add(request.url);
        return http.Response(jsonEncode(_osrmSample()), 200);
      });
      final repo = RoutingRepository();
      final routes = await repo.fetchRoutesWithOptions(
        origin: _origin,
        destination: _dest,
        mode: RouteMode.drive,
        client: client,
      );
      expect(routes, hasLength(1));
      expect(urls, hasLength(1));
      expect(urls.single.host, 'router.project-osrm.org');
      expect(urls.single.toString(), isNot(contains('valhalla')));
    });

    test('bike/foot avoid stays on OSRM and sends no invalid parameters',
        () async {
      for (final mode in [RouteMode.bike, RouteMode.foot]) {
        final urls = <Uri>[];
        final client = MockClient((request) async {
          urls.add(request.url);
          return http.Response(jsonEncode(_osrmSample()), 200);
        });
        await RoutingRepository().fetchRoutesWithOptions(
          origin: _origin,
          destination: _dest,
          mode: mode,
          avoidOptions: const AvoidOptions(toll: true, motorway: true),
          client: client,
        );
        expect(urls, hasLength(1));
        expect(urls.single.host, 'routing.openstreetmap.de');
        expect(urls.single.toString(), isNot(contains('valhalla')));
        expect(urls.single.toString(), isNot(contains('exclude')));
        expect(urls.single.toString(), isNot(contains('use_tolls')));
      }
    });

    test('Valhalla failure degrades to no routes, never throws', () async {
      final failing = MockClient((_) async => http.Response('err', 500));
      expect(
        await RoutingRepository().fetchRoutesWithOptions(
          origin: _origin,
          destination: _dest,
          mode: RouteMode.drive,
          avoidOptions: const AvoidOptions(toll: true),
          client: failing,
        ),
        isEmpty,
      );
      final throwing =
          MockClient((_) async => throw Exception('offline'));
      expect(
        await RoutingRepository().fetchRoutesWithOptions(
          origin: _origin,
          destination: _dest,
          mode: RouteMode.drive,
          avoidOptions: const AvoidOptions(motorway: true),
          client: throwing,
        ),
        isEmpty,
      );
    });

    test('Valhalla alternates are parsed best-first with truthful badges',
        () async {
      final client = MockClient(
        (_) async => http.Response(
          jsonEncode(valhallaResponse(hasToll: false, hasHighway: true, alternates: 1)),
          200,
        ),
      );
      final routes = await RoutingRepository().fetchRoutesWithOptions(
        origin: _origin,
        destination: _dest,
        mode: RouteMode.drive,
        avoidOptions: const AvoidOptions(toll: true),
        client: client,
      );
      expect(routes, hasLength(2), reason: 'main trip + one alternate');
      expect(routes.first.hasToll, isFalse);
      expect(routes.first.hasHighway, isTrue);
      expect(routeAttributes(routes.first), [RouteAttribute.highway]);
      // No fabricated toll price ever.
      expect(tollTextFor(routes.first), isNull);
    });
  });

  group('avoid toggle refetch + selection clamp (providers)', () {
    test('one toggle = one refetch and the selection clamps', () async {
      final repo = _RecordingRepo();
      final container = ProviderContainer(overrides: [
        routingRepositoryProvider.overrideWithValue(repo),
        routeOriginProvider.overrideWith((ref) => _origin),
        routeDestinationProvider.overrideWith((ref) => _dest),
      ]);
      addTearDown(container.dispose);

      // Initial route: three alternates, third selected.
      await container.read(routesProvider.future);
      await container.read(routeProvider.future); // arms the clamp guard
      container.read(selectedRouteIndexProvider.notifier).state = 2;
      final before = repo.calls.length;

      // Turning on avoid tolls: exactly one new route request.
      container.read(avoidTollsProvider.notifier).state = true;
      final routes = await container.read(routesProvider.future);
      await Future<void>.delayed(Duration.zero);
      expect(repo.calls.length, before + 1);
      expect(repo.calls.last.avoidOptions.toll, isTrue);
      expect(routes, hasLength(2), reason: 'fewer alternates come back');
      expect(container.read(selectedRouteIndexProvider), 1,
          reason: 'stale third selection clamps to the last alternate');
    });
  });

  group('settings routing section', () {
    testWidgets('avoid toggles in settings write the route providers',
        (t) async {
      SharedPreferences.setMockInitialValues({});
      late ProviderContainer container;
      await t.pumpWidget(
        ProviderScope(
          child: Consumer(
            builder: (context, ref, _) {
              container = ProviderScope.containerOf(context);
              return MaterialApp(
                localizationsDelegates:
                    AppLocalizations.localizationsDelegates,
                supportedLocales: AppLocalizations.supportedLocales,
                home: const SettingsScreen(),
              );
            },
          ),
        ),
      );
      await t.pump();
      final scroller = find.byType(Scrollable).first;
      await t.scrollUntilVisible(
        find.byKey(const Key('settings-avoid-tolls')),
        160,
        scrollable: scroller,
      );
      await t.tap(find.byKey(const Key('settings-avoid-tolls')));
      await t.pump();
      expect(container.read(avoidTollsProvider), isTrue);
    });
  });
}

class _Call {
  _Call(this.avoidOptions);
  final AvoidOptions avoidOptions;
}

class _RecordingRepo extends RoutingRepository {
  final calls = <_Call>[];

  @override
  Future<List<TripRoute>> fetchRoutesWithOptions({
    required LatLng origin,
    required LatLng destination,
    required RouteMode mode,
    List<LatLng> waypoints = const [],
    AvoidOptions avoidOptions = const AvoidOptions(),
    http.Client? client,
  }) async {
    calls.add(_Call(avoidOptions));
    return avoidOptions.isNotEmpty
        ? [_route(), _route(offset: 1)]
        : [_route(), _route(offset: 1), _route(offset: 2)];
  }
}

TripRoute _route({int offset = 0}) => TripRoute(
      points: const [_origin, _dest],
      distanceM: 2300.5 + offset * 100,
      durationS: 320 + offset * 60,
      steps: const [],
    );


Map<String, dynamic> _osrmSample() => {
      'code': 'Ok',
      'routes': [
        {
          'distance': 2300.5,
          'duration': 320.0,
          'geometry': {
            'type': 'LineString',
            'coordinates': [
              [73.9412, 18.6545],
              [73.9512, 18.6645],
            ],
          },
          'legs': [
            {
              'steps': [
                {
                  'distance': 2300.5,
                  'duration': 320.0,
                  'name': 'MG Road',
                  'maneuver': {
                    'type': 'depart',
                    'modifier': 'north',
                    'location': [73.9412, 18.6545],
                  },
                },
              ],
            },
          ],
        },
      ],
    };
