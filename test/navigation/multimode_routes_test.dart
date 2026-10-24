import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:navora/features/home/places/geocode_repository.dart';
import 'package:navora/features/home/providers/map_ui_providers.dart';
import 'package:navora/features/home/widgets/trip_vibe_sheet.dart';
import 'package:navora/features/navigation/route_models.dart';
import 'package:navora/features/navigation/route_providers.dart';
import 'package:navora/features/navigation/routing_repository.dart';

Map<String, dynamic> _okOsrm() => {
      'code': 'Ok',
      'routes': [
        {
          'distance': 2300.5,
          'duration': 320.0,
          'geometry': {
            'type': 'LineString',
            'coordinates': [
              [73.9412, 18.6545],
              [73.9450, 18.6580],
              [73.9512, 18.6645],
            ],
          },
          'legs': [
            {
              'steps': [
                {
                  'distance': 400.0,
                  'duration': 60.0,
                  'name': '',
                  'maneuver': {
                    'type': 'depart',
                    'modifier': 'north',
                    'location': [73.9412, 18.6545],
                  },
                },
                {
                  'distance': 0.0,
                  'duration': 0.0,
                  'name': '',
                  'maneuver': {
                    'type': 'arrive',
                    'location': [73.9512, 18.6645],
                  },
                },
              ],
            },
          ],
        },
      ],
    };

/// Runs [RoutingRepository.fetchRoutesForMode] against a capturing
/// MockClient and returns the request URI.
Future<Uri> capturedRequestUriFor({
  required RouteMode mode,
  List<LatLng> waypoints = const [],
}) async {
  Uri? seen;
  final client = MockClient((req) async {
    seen = req.url;
    return http.Response(jsonEncode(_okOsrm()), 200);
  });
  final repo = RoutingRepository();
  await repo.fetchRoutesForMode(
    origin: const LatLng(18.6545, 73.9412),
    destination: const LatLng(18.6645, 73.9512),
    mode: mode,
    waypoints: waypoints,
    client: client,
  );
  return seen!;
}

/// Pumps an empty shell and captures its [WidgetRef] for helper tests.
Future<WidgetRef> pumpRef(WidgetTester t) async {
  late WidgetRef ref;
  await t.pumpWidget(
    ProviderScope(
      child: Consumer(
        builder: (context, r, _) {
          ref = r;
          return const SizedBox();
        },
      ),
    ),
  );
  return ref;
}

void main() {
  group('fetchRoutesForMode', () {
    test('bike mode hits routed-bike prefix', () async {
      final uri = await capturedRequestUriFor(mode: RouteMode.bike);
      expect(uri.path, contains('routed-bike'));
    });

    test('foot mode hits routed-foot prefix', () async {
      final uri = await capturedRequestUriFor(mode: RouteMode.foot);
      expect(uri.path, contains('routed-foot'));
    });

    test('drive keeps router.project-osrm.org behavior', () async {
      final uri = await capturedRequestUriFor(mode: RouteMode.drive);
      expect(uri.host, 'router.project-osrm.org');
      expect(uri.path, contains('/route/v1/driving/'));
    });

    test('bike/foot ride FOSSGIS, never project-osrm', () async {
      for (final mode in [RouteMode.bike, RouteMode.foot]) {
        final uri = await capturedRequestUriFor(mode: mode);
        expect(uri.host, 'routing.openstreetmap.de');
      }
    });

    test('waypoints insert between origin and destination', () async {
      final uri = await capturedRequestUriFor(
        mode: RouteMode.drive,
        waypoints: const [LatLng(18.66, 73.945)],
      );
      expect(
        uri.path,
        contains('73.9412,18.6545;73.945,18.66;73.9512,18.6645'),
      );
    });

    test('waypoints cap at 3', () async {
      final uri = await capturedRequestUriFor(
        mode: RouteMode.bike,
        waypoints: const [
          LatLng(18.1, 73.1),
          LatLng(18.2, 73.2),
          LatLng(18.3, 73.3),
          LatLng(18.4, 73.4),
          LatLng(18.5, 73.5),
        ],
      );
      // origin + 3 stops + destination = 5 points = 4 semicolons.
      expect(';'.allMatches(uri.path).length, 4);
      expect(uri.path, isNot(contains('73.5,18.5')));
      expect(uri.path, isNot(contains('73.4,18.4')));
    });

    test('empty on failure, never throws (all modes)', () async {
      final repo = RoutingRepository();
      const origin = LatLng(18.6545, 73.9412);
      const dest = LatLng(18.6645, 73.9512);
      final bad = MockClient((_) async => http.Response('err', 500));
      final throwing = MockClient((_) async => throw Exception('offline'));
      for (final mode in RouteMode.values) {
        expect(
          await repo.fetchRoutesForMode(
              origin: origin, destination: dest, mode: mode, client: bad),
          isEmpty,
        );
        expect(
          await repo.fetchRoutesForMode(
              origin: origin, destination: dest, mode: mode, client: throwing),
          isEmpty,
        );
      }
    });

    test('fetchRoutes inserts waypoints (extended base)', () async {
      Uri? seen;
      final client = MockClient((req) async {
        seen = req.url;
        return http.Response(jsonEncode(_okOsrm()), 200);
      });
      final repo = RoutingRepository();
      final routes = await repo.fetchRoutes(
        origin: const LatLng(18.6545, 73.9412),
        destination: const LatLng(18.6645, 73.9512),
        waypoints: const [LatLng(18.66, 73.945)],
        client: client,
      );
      expect(routes, hasLength(1));
      expect(
        seen.toString(),
        contains('73.9412,18.6545;73.945,18.66;73.9512,18.6645'),
      );
    });
  });

  group('multimode providers', () {
    test('defaults: drive mode, no avoids, no waypoints', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      expect(container.read(routeModeProvider), RouteMode.drive);
      expect(container.read(avoidTollsProvider), isFalse);
      expect(container.read(avoidHighwaysProvider), isFalse);
      expect(container.read(waypointsProvider), isEmpty);
    });

    testWidgets('addWaypoint appends up to the cap (5), then holds',
        (t) async {
      final ref = await pumpRef(t);
      for (var i = 0; i < 8; i++) {
        addWaypoint(ref, LatLng(18.0 + i, 73.0 + i));
      }
      await t.pump();
      expect(ref.read(waypointsProvider), hasLength(maxWaypoints));
      expect(maxWaypoints, 5);
    });

    testWidgets('removeWaypoint clamps the index, never throws', (t) async {
      final ref = await pumpRef(t);
      addWaypoint(ref, const LatLng(18.1, 73.1));
      addWaypoint(ref, const LatLng(18.2, 73.2));
      removeWaypoint(ref, 99);
      expect(ref.read(waypointsProvider), hasLength(1));
      removeWaypoint(ref, -5);
      expect(ref.read(waypointsProvider), isEmpty);
      removeWaypoint(ref, 0);
      expect(ref.read(waypointsProvider), isEmpty);
    });

    testWidgets('setRouteEndpoints clears stale waypoints', (t) async {
      final ref = await pumpRef(t);
      addWaypoint(ref, const LatLng(18.1, 73.1));
      setRouteEndpoints(
        ref,
        const LatLng(18.65, 73.94),
        const LatLng(18.66, 73.95),
      );
      await t.pump();
      expect(ref.read(waypointsProvider), isEmpty);
    });

    test('modeEtasProvider fetches each mode independently, then caches',
        () async {
      // Regression guard (W0-1, audit §5.1): the Drive tab must come from its
      // OWN request, never from the active-mode preview — that reuse is what
      // made the Drive ETA follow Bike/Foot. The preview still adds one drive
      // request (routesProvider follows the mode); bike/foot fetch once each.
      // Both providers are read, exactly like the preview sheet watches both.
      final repo = _CountingRepo();
      final container = ProviderContainer(
        overrides: [
          routingRepositoryProvider.overrideWithValue(repo),
          routeOriginProvider.overrideWith(
              (ref) => const LatLng(18.6545, 73.9412)),
          routeDestinationProvider.overrideWith(
              (ref) => const LatLng(18.6645, 73.9512)),
        ],
      );
      addTearDown(container.dispose);
      final routes = await container.read(routesProvider.future);
      expect(routes, hasLength(1));
      final etas = await container.read(modeEtasProvider.future);
      expect(etas[RouteMode.drive], isNotNull);
      expect(etas[RouteMode.bike], isNotNull);
      expect(etas[RouteMode.foot], isNotNull);
      // Preview drive + independent Drive-tab ETA; one request per other mode.
      expect(repo.counts[RouteMode.drive], 2);
      expect(repo.counts[RouteMode.bike], 1);
      expect(repo.counts[RouteMode.foot], 1);
      // Cached per mode: re-reading the ETAs (a tab flip) costs nothing.
      await container.read(modeEtasProvider.future);
      expect(repo.counts[RouteMode.drive], 2);
      expect(repo.counts[RouteMode.bike], 1);
      expect(repo.counts[RouteMode.foot], 1);
    });
  });

  group('multimode sheet UI', () {
    testWidgets('mode tabs render and switch travel mode', (t) async {
      final ref = await pumpSheetWithRoute(t);
      expect(find.bySemanticsLabel('Travel mode'), findsOneWidget);
      // Labels carry per-mode ETAs once the parallel fetch lands (shared
      // formatLongDuration math: 320s → '5 min', same as the preview header).
      expect(find.textContaining('Drive'), findsWidgets);
      expect(find.text('Drive · 5 min'), findsOneWidget);
      await t.scrollUntilVisible(find.textContaining('Bike'), 200);
      await t.tap(find.textContaining('Bike'));
      await t.pump();
      expect(ref.read(routeModeProvider), RouteMode.bike);
    });

    testWidgets('avoid-tolls toggle shows the truthful Valhalla note',
        (t) async {
      await pumpSheetWithRoute(t);
      expect(
        find.text('Honouring avoid options via Valhalla (drive only)'),
        findsNothing,
      );
      await t.scrollUntilVisible(find.text('Avoid tolls'), 200);
      await t.tap(find.text('Avoid tolls'));
      await t.pump();
      expect(
        find.text('Honouring avoid options via Valhalla (drive only)'),
        findsOneWidget,
      );
      // The old "filtered locally / coming soon" stub is gone: the option
      // is honoured now.
      expect(find.text('Filtered locally — coming soon'), findsNothing);
    });

    testWidgets('mode tabs fit a 360dp phone screen', (t) async {
      t.view.physicalSize = const Size(360, 640);
      t.view.devicePixelRatio = 1.0;
      addTearDown(() {
        t.view.resetPhysicalSize();
        t.view.resetDevicePixelRatio();
      });
      await pumpSheetWithRoute(t);
      await t.scrollUntilVisible(
        find.bySemanticsLabel('Travel mode'),
        200,
      );
      await t.pump();
      expect(find.bySemanticsLabel('Travel mode'), findsOneWidget);
      expect(t.takeException(), isNull);
    });

    testWidgets('Add stops drops search focus as a stop, removable',
        (t) async {
      final ref = await pumpSheetWithRoute(t, withFocus: true);
      await t.scrollUntilVisible(
        find.bySemanticsLabel('Add stops'),
        200,
      );
      await t.tap(find.bySemanticsLabel('Add stops'));
      await t.pump();
      expect(ref.read(waypointsProvider), hasLength(1));
      expect(find.text('Stop 1'), findsOneWidget);
      // The remove target is an explicit 48dp IconButton (never the 18px
      // Chip.deleteIcon): assert the hit box, not just presence.
      final removeButton = find.descendant(
        of: find.bySemanticsLabel('Remove stop 1'),
        matching: find.byType(IconButton),
      );
      expect(removeButton, findsOneWidget);
      final hit = t.getSize(removeButton);
      expect(hit.width, greaterThanOrEqualTo(48));
      expect(hit.height, greaterThanOrEqualTo(48));
      // Extra taps hold at the W2-3 cap of 5.
      for (var i = 0; i < 4; i++) {
        await t.ensureVisible(find.bySemanticsLabel('Add stops'));
        await t.pump();
        await t.tap(find.bySemanticsLabel('Add stops'));
        await t.pump();
      }
      expect(ref.read(waypointsProvider), hasLength(maxWaypoints));
      expect(maxWaypoints, 5);
      // Remove via the explicit 48dp remove target (never the 18px chip
      // delete icon).
      final removeChip = find.bySemanticsLabel('Remove stop 1');
      await t.scrollUntilVisible(removeChip, 200);
      await t.tap(find.descendant(
        of: removeChip,
        matching: find.byIcon(Icons.close),
      ));
      await t.pump();
      expect(ref.read(waypointsProvider), hasLength(maxWaypoints - 1));
    });
  });
}

/// Hermetic repo: every mode serves the same canned route so the sheet's
/// parallel per-mode ETA fetch never hits the network in widget tests.
class _SheetFakeRepo extends RoutingRepository {
  @override
  Future<List<TripRoute>> fetchRoutes({
    required LatLng origin,
    required LatLng destination,
    String profile = 'driving',
    List<LatLng> waypoints = const [],
    http.Client? client,
  }) async => [_sheetRoute()];

  @override
  Future<List<TripRoute>> fetchRoutesForMode({
    required LatLng origin,
    required LatLng destination,
    required RouteMode mode,
    List<LatLng> waypoints = const [],
    http.Client? client,
  }) async => [_sheetRoute()];
}

/// Counts per-mode fetches so the ETA-independence test can prove each mode
/// has its own request (drive: preview + tab ETA; bike/foot: one each) and
/// that a cached tab flip adds none.
class _CountingRepo extends RoutingRepository {
  final counts = <RouteMode, int>{};

  @override
  Future<List<TripRoute>> fetchRoutesForMode({
    required LatLng origin,
    required LatLng destination,
    required RouteMode mode,
    List<LatLng> waypoints = const [],
    http.Client? client,
  }) async {
    counts[mode] = (counts[mode] ?? 0) + 1;
    return [_sheetRoute()];
  }
}

TripRoute _sheetRoute() => const TripRoute(
      points: [
        LatLng(18.6545, 73.9412),
        LatLng(18.6580, 73.9450),
        LatLng(18.6645, 73.9512),
      ],
      distanceM: 2300.5,
      durationS: 320.0,
      steps: [
        RouteStep(
          instruction: 'Head north',
          maneuverType: 'depart',
          modifier: 'north',
          distanceM: 400,
          durationS: 60,
          location: LatLng(18.6545, 73.9412),
        ),
        RouteStep(
          instruction: 'Arrive at destination',
          maneuverType: 'arrive',
          modifier: '',
          distanceM: 0,
          durationS: 0,
          location: LatLng(18.6645, 73.9512),
        ),
      ],
    );

/// Pumps the sheet with route endpoints set; returns the container's ref.
/// [withFocus] pins a search result so `Add stops` is enabled.
Future<WidgetRef> pumpSheetWithRoute(
  WidgetTester t, {
  bool withFocus = false,
}) async {
  late WidgetRef ref;
  await t.pumpWidget(
    ProviderScope(
      overrides: [
        routingRepositoryProvider.overrideWithValue(_SheetFakeRepo()),
        routeOriginProvider
            .overrideWith((ref) => const LatLng(18.6545, 73.9412)),
        routeDestinationProvider
            .overrideWith((ref) => const LatLng(18.6645, 73.9512)),
        if (withFocus)
          searchFocusProvider.overrideWith((ref) => const PlaceSearchResult(
                title: 'MG Road',
                subtitle: 'Pune',
                lat: 18.66,
                lng: 73.945,
              )),
      ],
      child: Consumer(
        builder: (context, r, _) {
          ref = r;
          return MaterialApp(
            home: Scaffold(
              body: TripVibeSheet(
                controller: DraggableScrollableController(),
              ),
            ),
          );
        },
      ),
    ),
  );
  await t.pump();
  await t.pump(const Duration(milliseconds: 100));
  return ref;
}
