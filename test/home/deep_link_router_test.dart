import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
import 'package:navora/core/links/deep_link_router.dart';
import 'package:navora/core/links/link_parser.dart';
import 'package:navora/features/home/map/map_tiles.dart';
import 'package:navora/features/home/providers/map_ui_providers.dart';
import 'package:navora/features/navigation/route_models.dart';
import 'package:navora/features/navigation/route_providers.dart';
import 'package:navora/features/navigation/routing_repository.dart';
import 'package:navora/features/trips/data/mock_trip_datasource.dart';
import 'package:navora/features/trips/providers/trip_providers.dart';
import 'package:navora/features/trips/ui/join_trip_screen.dart';
import 'package:navora/shared/repositories/trip_repository.dart';

/// Routing fake: counts requests and records what the link asked for.
class _CountingRoutingRepository extends RoutingRepository {
  int calls = 0;
  LatLng? lastOrigin;
  LatLng? lastDestination;
  List<LatLng> lastWaypoints = const [];
  RouteMode? lastMode;

  @override
  Future<List<TripRoute>> fetchRoutesForMode({
    required LatLng origin,
    required LatLng destination,
    required RouteMode mode,
    List<LatLng> waypoints = const [],
    http.Client? client,
  }) async {
    calls++;
    lastOrigin = origin;
    lastDestination = destination;
    lastWaypoints = waypoints;
    lastMode = mode;
    return const [];
  }
}

void main() {
  Future<ProviderContainer> pumpApp(
    WidgetTester t, {
    TripRepository? tripRepo,
    RoutingRepository? routingRepo,
  }) async {
    final container = ProviderContainer(
      overrides: [
        if (tripRepo != null) tripRepositoryProvider.overrideWithValue(tripRepo),
        if (routingRepo != null)
          routingRepositoryProvider.overrideWithValue(routingRepo),
      ],
    );
    addTearDown(container.dispose);
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          navigatorKey: appNavigatorKey,
          home: const Scaffold(body: Text('home')),
        ),
      ),
    );
    await t.pump();
    return container;
  }

  Future<MockTripDataSource> joinableRepo() async {
    final repo = MockTripDataSource(joinCodeGenerator: () => 'TRIP-ABCD');
    await repo.createTrip(
      name: 'Konkan Run',
      origin: 'Pune',
      destination: 'Lonavala',
      hostUid: 'host-uid',
    );
    return repo;
  }

  testWidgets('a JoinLink opens the join preview with the code prefilled and '
      'fetches the trip', (t) async {
    final repo = await joinableRepo();
    final container = await pumpApp(t, tripRepo: repo);
    final router = container.read(deepLinkRouterProvider);

    expect(
      router.handleUri(container.read, Uri.parse('navora://join/TRIP-ABCD')),
      isTrue,
    );
    await t.pumpAndSettle();

    expect(find.byType(JoinTripScreen), findsOneWidget);
    final field = t.widget<TextField>(find.byKey(const Key('join-trip-code')));
    expect(field.controller!.text, 'TRIP-ABCD');
    // Auto-lookup ran: the preview shows the fetched trip.
    expect(find.textContaining('Konkan Run'), findsOneWidget);
  });

  testWidgets('cold-start link waits for the navigator, then flushes', (
    t,
  ) async {
    final repo = await joinableRepo();
    final container = ProviderContainer(
      overrides: [tripRepositoryProvider.overrideWithValue(repo)],
    );
    addTearDown(container.dispose);
    final router = container.read(deepLinkRouterProvider);

    // No MaterialApp yet: the navigator is not mounted.
    expect(appNavigatorKey.currentState, isNull);
    expect(
      router.handleUri(container.read, Uri.parse('navora://join/TRIP-ABCD')),
      isTrue,
    );
    expect(router.hasPending, isTrue);

    await t.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          navigatorKey: appNavigatorKey,
          home: const Scaffold(body: Text('home')),
        ),
      ),
    );
    await t.pump();
    router.flushPending(container.read);
    await t.pumpAndSettle();

    expect(router.hasPending, isFalse);
    expect(find.byType(JoinTripScreen), findsOneWidget);
  });

  testWidgets('a PlaceLink drives the camera + place card through search '
      'focus without touching route/trip/nav state', (t) async {
    final container = await pumpApp(t);
    final router = container.read(deepLinkRouterProvider);

    expect(
      router.handleUri(
        container.read,
        Uri.parse(
          'https://navora.app/place?lat=18.65&lng=73.94&name=Lonavala',
        ),
      ),
      isTrue,
    );
    await t.pump();

    final focus = container.read(searchFocusProvider);
    expect(focus, isNotNull);
    expect(focus!.title, 'Lonavala');
    expect(focus.lat, closeTo(18.65, 1e-9));
    expect(focus.lng, closeTo(73.94, 1e-9));
    // No side effects on unrelated state (regression guards 1/2/13).
    expect(container.read(selectedTripIdProvider), isNull);
    expect(container.read(routeOriginProvider), isNull);
    expect(container.read(navigatingProvider), isFalse);
    // Style must not reload on link-driven changes (regression guard 7).
    expect(container.read(mapStyleProvider), MapStyle.standard);
  });

  testWidgets('a GeoLink opens the place card with its label', (t) async {
    final container = await pumpApp(t);
    final router = container.read(deepLinkRouterProvider);

    expect(
      router.handleUri(
        container.read,
        Uri.parse('geo:18.65,73.94?q=Pune%20Station'),
      ),
      isTrue,
    );
    await t.pump();

    final focus = container.read(searchFocusProvider);
    expect(focus, isNotNull);
    expect(focus!.title, 'Pune Station');
    expect(focus.lat, closeTo(18.65, 1e-9));
  });

  testWidgets('a RouteLink populates endpoints/waypoints/mode and triggers '
      'exactly one route fetch', (t) async {
    final repo = _CountingRoutingRepository();
    final container = await pumpApp(t, routingRepo: repo);
    // Keep routesProvider alive so the fetch is observable.
    final subscription = container.listen(routesProvider, (_, _) {});
    addTearDown(subscription.close);
    final router = container.read(deepLinkRouterProvider);

    expect(
      router.handleUri(
        container.read,
        Uri.parse(
          'https://navora.app/route?origin=18.65,73.94'
          '&destination=18.75,73.84'
          '&waypoints=18.66,73.93|18.67,73.92|18.68,73.91|18.69,73.90'
          '&mode=bike',
        ),
      ),
      isTrue,
    );
    await t.pumpAndSettle();

    expect(container.read(routeOriginProvider)!.latitude, closeTo(18.65, 1e-9));
    expect(
      container.read(routeDestinationProvider)!.longitude,
      closeTo(73.84, 1e-9),
    );
    // A route link carries at most maxRouteLinkWaypoints stops; the in-app
    // maxWaypoints cap (5) is larger than the link format (3).
    expect(
      container.read(waypointsProvider),
      hasLength(maxRouteLinkWaypoints),
    );
    expect(container.read(routeModeProvider), RouteMode.bike);
    // Preview only: a link never starts guidance.
    expect(container.read(navigatingProvider), isFalse);
    expect(repo.calls, 1);
    expect(repo.lastMode, RouteMode.bike);
    expect(repo.lastWaypoints, hasLength(maxRouteLinkWaypoints));
  });

  testWidgets('the same link twice within the dedupe window routes once', (
    t,
  ) async {
    final repo = await joinableRepo();
    final container = await pumpApp(t, tripRepo: repo);
    final router = container.read(deepLinkRouterProvider);
    final uri = Uri.parse('navora://join/TRIP-ABCD');

    expect(router.handleUri(container.read, uri), isTrue);
    expect(router.handleUri(container.read, uri), isTrue);
    await t.pumpAndSettle();

    expect(
      find.byType(JoinTripScreen, skipOffstage: false),
      findsOneWidget,
    );
  });

  test('dedupe stops after the 1 s window (injected clock)', () {
    var now = DateTime(2026, 1, 1, 12);
    final router = DeepLinkRouter(clock: () => now);
    final container = ProviderContainer();
    addTearDown(container.dispose);
    var focusChanges = 0;
    final subscription = container.listen(searchFocusProvider, (_, _) {
      focusChanges++;
    });
    addTearDown(subscription.close);
    const link = PlaceLink(lat: 18.65, lng: 73.94, name: 'Alandi');

    expect(router.handleLink(container.read, link), isTrue);
    expect(focusChanges, 1);
    // Same link inside the window: ignored.
    router.handleLink(container.read, link);
    expect(focusChanges, 1);
    // Window expired: routed again.
    now = now.add(const Duration(milliseconds: 1100));
    router.handleLink(container.read, link);
    expect(focusChanges, 2);
  });

  testWidgets('DeepLinkHost routes a warm platform link into the join '
      'preview', (t) async {
    final repo = await joinableRepo();
    final controller = StreamController<Uri>.broadcast();
    addTearDown(controller.close);
    final container = ProviderContainer(
      overrides: [tripRepositoryProvider.overrideWithValue(repo)],
    );
    addTearDown(container.dispose);
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          navigatorKey: appNavigatorKey,
          home: DeepLinkHost(
            links: controller.stream,
            initialLink: () async => null,
            child: const Scaffold(body: Text('home')),
          ),
        ),
      ),
    );
    controller.add(Uri.parse('navora://join/TRIP-ABCD'));
    await t.pumpAndSettle();

    expect(find.byType(JoinTripScreen), findsOneWidget);
    final field = t.widget<TextField>(find.byKey(const Key('join-trip-code')));
    expect(field.controller!.text, 'TRIP-ABCD');
  });

  test('unknown URIs are not handled and change nothing', () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final router = container.read(deepLinkRouterProvider);
    expect(
      router.handleUri(container.read, Uri.parse('https://example.com/x')),
      isFalse,
    );
    expect(container.read(searchFocusProvider), isNull);
  });
}
