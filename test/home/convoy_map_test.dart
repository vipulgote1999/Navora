import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:maplibre_gl/maplibre_gl.dart' as ml;
import 'package:navora/features/home/map/map_tiles.dart';
import 'package:navora/features/home/providers/map_ui_providers.dart';
import 'package:navora/features/home/widgets/convoy_map.dart';
import 'package:navora/features/home/widgets/map_fabs.dart';
import 'package:navora/features/navigation/route_models.dart';
import 'package:navora/features/navigation/route_providers.dart';
import 'package:navora/features/trips/data/mock_trip_datasource.dart';
import 'package:navora/features/trips/providers/trip_providers.dart';

void main() {
  testWidgets('map renders attribution + H marker + FABs', (t) async {
    await t.pumpWidget(
      ProviderScope(
        overrides: [mapNativeProvider.overrideWith((ref) => false)],
        child: MaterialApp(
          home: Scaffold(
            body: Column(
              children: [Expanded(child: ConvoyMap()), MapFabs()],
            ),
          ),
        ),
      ),
    );
    expect(find.textContaining('© OpenStreetMap'), findsOneWidget);
    expect(find.bySemanticsLabel('My location'), findsOneWidget);
    // Flush the attribution popup auto-hide timer so teardown is clean.
    await t.pump(const Duration(seconds: 6));
  });

  test('memberOffset is deterministic base + index * 0.002', () {
    final a = memberOffset('u1', 0);
    expect(a.latitude, defaultMapCenterLat);
    expect(a.longitude, defaultMapCenterLng);
    final b = memberOffset('u2', 3);
    expect(b.latitude, defaultMapCenterLat + 3 * 0.002);
    expect(b.longitude, defaultMapCenterLng + 3 * 0.002);
    expect(memberOffset('u1', 2), memberOffset('other', 2));
  });

  testWidgets('tapping destination marker sets selectedTripId', (t) async {
    final ds = MockTripDataSource();
    final trip = await ds.createTrip(
      name: 'Pune Run',
      origin: 'A',
      destination: 'B',
      hostUid: 'host1',
    );
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          tripRepositoryProvider.overrideWithValue(ds),
          mapNativeProvider.overrideWith((ref) => false),
        ],
        child: MaterialApp(home: Scaffold(body: ConvoyMap())),
      ),
    );
    await t.pump(const Duration(seconds: 6));
    await t.tap(find.bySemanticsLabel('Trip destination'));
    await t.pump();
    final container = ProviderScope.containerOf(
      t.element(find.byType(ConvoyMap)),
    );
    expect(container.read(selectedTripIdProvider), trip.id);
  });

  testWidgets('location FAB is offline-safe, snackbar on denied', (t) async {
    await t.pumpWidget(
      ProviderScope(child: MaterialApp(home: Scaffold(body: MapFabs()))),
    );
    await t.tap(find.bySemanticsLabel('My location'));
    // Widget-test env has no geolocator plugin, so both permission checks
    // hang until MapFabs.locationTimeout (3s each) -> denied SnackBar.
    // Fake-async pumps advance the timeouts without real waiting.
    await t.pump();
    await t.pump(const Duration(seconds: 4));
    await t.pump(const Duration(seconds: 4));
    await t.pump();
    expect(
      find.text('Location off — showing trip area'),
      findsOneWidget,
    );
  });

  testWidgets('directions FAB starts in-app routing, never external', (t) async {
    await t.pumpWidget(
      ProviderScope(child: MaterialApp(home: Scaffold(body: MapFabs()))),
    );
    expect(find.bySemanticsLabel('Get directions'), findsOneWidget);
    await t.tap(find.bySemanticsLabel('Get directions'));
    await t.pump();
    final container =
        ProviderScope.containerOf(t.element(find.byType(MapFabs)));
    expect(container.read(navigatingProvider), isTrue);
    expect(
      container.read(routeDestinationProvider),
      const LatLng(defaultMapCenterLat, defaultMapCenterLng),
    );
    expect(t.takeException(), isNull);
  });

  group('drive control stack', () {
    Future<void> pumpGuiding(WidgetTester t) async {
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            navigatingProvider.overrideWith((ref) => true),
            mySpeedMpsProvider.overrideWith((ref) => 11.7),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: const Column(
                children: [Expanded(child: SizedBox()), NavSpeedPill()],
              ),
            ),
          ),
        ),
      );
      await t.pump();
    }

    testWidgets('speed pill shows GPS speed while guiding', (t) async {
      await pumpGuiding(t);
      expect(find.text('42 km/h'), findsOneWidget);
    });

    testWidgets('stack has mute, compass, recenter; mic is parked',
        (t) async {
      await t.pumpWidget(
        ProviderScope(
          overrides: [navigatingProvider.overrideWith((ref) => true)],
          child: const MaterialApp(home: Scaffold(body: MapFabs())),
        ),
      );
      await t.pump();
      expect(find.bySemanticsLabel('Mute voice'), findsOneWidget);
      expect(find.bySemanticsLabel('Reset north'), findsOneWidget);
      expect(find.bySemanticsLabel('My location'), findsOneWidget);
      expect(
        find.byTooltip('Voice guidance coming soon'),
        findsOneWidget,
      );
    });

    testWidgets('sound tap toggles mute, compass tap bumps reset nonce',
        (t) async {
      await t.pumpWidget(
        ProviderScope(
          overrides: [navigatingProvider.overrideWith((ref) => true)],
          child: const MaterialApp(home: Scaffold(body: MapFabs())),
        ),
      );
      await t.pump();
      final container =
          ProviderScope.containerOf(t.element(find.byType(MapFabs)));
      await t.tap(find.bySemanticsLabel('Mute voice'));
      await t.pump();
      expect(container.read(mapMutedProvider), isTrue);
      expect(find.bySemanticsLabel('Unmute voice'), findsOneWidget);
      await t.tap(find.bySemanticsLabel('Reset north'));
      await t.pump();
      expect(container.read(compassResetNonceProvider), 1);
      expect(t.takeException(), isNull);
    });
  });

  group('route framing (W0-1)', () {
    /// A route whose points sit in one cluster around [baseLat].
    TripRoute fitRoute(double baseLat) => TripRoute(
          points: [
            LatLng(baseLat, 73.90),
            LatLng(baseLat + 0.01, 73.91),
            LatLng(baseLat + 0.05, 73.97),
          ],
          distanceM: 5000,
          durationS: 600,
          steps: const [],
        );

    Future<void> pumpMap(WidgetTester t, ProviderContainer container) async {
      await t.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: Scaffold(body: ConvoyMap())),
        ),
      );
      // Let the routes future resolve, the map rebuild and the post-frame
      // fit hook run.
      await t.pump();
      await t.pump(const Duration(milliseconds: 16));
    }

    testWidgets('frames the loaded route once with all its points',
        (t) async {
      final route = fitRoute(18.60);
      final container = ProviderContainer(
        overrides: [
          routesProvider.overrideWith((ref) => Future.value([route])),
          mapNativeProvider.overrideWith((ref) => false),
        ],
      );
      addTearDown(container.dispose);
      await pumpMap(t, container);

      final fit = container.read(routeFitProvider);
      expect(fit, isNotNull);
      expect(fit!.points, hasLength(route.points.length));
      for (final p in route.points) {
        expect(
          fit.bounds.contains(ml.LatLng(p.latitude, p.longitude)),
          isTrue,
          reason: 'route point ${p.latitude},${p.longitude} not framed',
        );
      }

      // Per-frame cost guard (audit §6.7): position ticks must not reframe.
      container.read(myPositionProvider.notifier).state =
          const LatLng(18.62, 73.95);
      await t.pump();
      await t.pump(const Duration(milliseconds: 16));
      expect(identical(container.read(routeFitProvider), fit), isTrue);

      // A style switch must not reframe either (same route signature).
      container.read(mapStyleProvider.notifier).state = MapStyle.dark;
      await t.pump();
      await t.pump(const Duration(milliseconds: 16));
      expect(identical(container.read(routeFitProvider), fit), isTrue);

      // Flush the attribution auto-hide timer so teardown is clean.
      await t.pump(const Duration(seconds: 6));
    });

    testWidgets('changing the route reframes to the new points', (t) async {
      final routesState = StateProvider<List<TripRoute>>(
        (ref) => [fitRoute(18.60)],
      );
      final container = ProviderContainer(
        overrides: [
          routesProvider.overrideWith((ref) => ref.watch(routesState)),
          mapNativeProvider.overrideWith((ref) => false),
        ],
      );
      addTearDown(container.dispose);
      await pumpMap(t, container);

      final first = container.read(routeFitProvider);
      expect(first, isNotNull);
      expect(first!.bounds.contains(const ml.LatLng(18.60, 73.90)), isTrue);

      container.read(routesState.notifier).state = [fitRoute(18.40)];
      await t.pump();
      await t.pump(const Duration(milliseconds: 16));
      final second = container.read(routeFitProvider);
      expect(second, isNotNull);
      expect(identical(second, first), isFalse);
      expect(second!.bounds.contains(const ml.LatLng(18.40, 73.90)), isTrue);
      expect(second.bounds.contains(const ml.LatLng(18.60, 73.90)), isFalse);

      await t.pump(const Duration(seconds: 6));
    });
  });

  test('dead legacy routing stack is gone from lib/', () {
    // Acceptance check for W0-1: the widget/provider stack must not be
    // revived by a later parity task. Source-level guard, no dart:mirrors.
    final files = Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'));
    expect(files, isNotEmpty);
    const deadSymbols = [
      'activeRouteProvider',
      'routeLoadingProvider',
      'routeErrorProvider',
      'class NavBanner ',
      '_RouteErrorLine',
      '_fetchValhalla',
      'parseOsrmRouteResult',
      'package:flutter_map/',
    ];
    for (final file in files) {
      final source = file.readAsStringSync();
      for (final symbol in deadSymbols) {
        expect(
          source.contains(symbol),
          isFalse,
          reason: '${file.path} still references $symbol',
        );
      }
    }
  });
}
