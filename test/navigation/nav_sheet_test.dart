import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
import 'package:navora/features/home/places/geocode_repository.dart';
import 'package:navora/features/home/providers/map_ui_providers.dart';
import 'package:navora/features/home/widgets/nav_banner.dart';
import 'package:navora/features/home/widgets/trip_vibe_sheet.dart';
import 'package:navora/features/navigation/avoid_options.dart';
import 'package:navora/features/navigation/route_models.dart';
import 'package:navora/features/navigation/route_providers.dart';
import 'package:navora/features/navigation/routing_repository.dart';
import 'package:navora/features/trips/data/demo_bhosari_route.dart';
import 'package:navora/features/trips/data/demo_convoy_repository.dart';
import 'package:navora/features/trips/providers/trip_providers.dart';

TripRoute sampleRoute() => const TripRoute(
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
          instruction: 'Turn right onto MG Road',
          maneuverType: 'turn',
          modifier: 'right',
          distanceM: 1500,
          durationS: 200,
          location: LatLng(18.6580, 73.9450),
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

class FakeRoutingRepository extends RoutingRepository {
  int calls = 0;
  final TripRoute route;

  /// When true, the first [fetchRoutes] call returns [] (simulated
  /// failure), later calls succeed. Drives the retry-refetch test.
  bool failFirst = false;

  /// When true, the first call succeeds and every later call returns []
  /// (simulated offline at reroute time). Drives the notice-clear test.
  bool failLater = false;

  FakeRoutingRepository(this.route);

  @override
  Future<List<TripRoute>> fetchRoutes({
    required LatLng origin,
    required LatLng destination,
    String profile = 'driving',
    List<LatLng> waypoints = const [],
    http.Client? client,
  }) async {
    calls++;
    if (failFirst && calls == 1) return const [];
    if (failLater && calls > 1) return const [];
    return [route];
  }

  @override
  Future<TripRoute?> fetchRoute({
    required LatLng origin,
    required LatLng destination,
    String profile = 'driving',
    http.Client? client,
  }) async {
    calls++;
    return route;
  }
}

/// Serves [first] on the first fetch and [second] on every later fetch —
/// drives the reroute-refresh test (old road → new road after refetch).
class _TwoRouteFake extends FakeRoutingRepository {
  final TripRoute second;

  _TwoRouteFake(super.first, this.second);

  @override
  Future<List<TripRoute>> fetchRoutes({
    required LatLng origin,
    required LatLng destination,
    String profile = 'driving',
    List<LatLng> waypoints = const [],
    http.Client? client,
  }) async {
    calls++;
    return [calls <= 1 ? route : second];
  }
}

Future<void> pumpSheet(
  WidgetTester t, {
  List<dynamic> overrides = const [],
}) async {
  await t.pumpWidget(
    ProviderScope(
      // ignore: argument_type_not_assignable
      overrides: [
        // Hermetic per-mode ETAs: the sheet's mode tabs fetch drive/bike/
        // foot in parallel — serve canned empties (bare tab names) so
        // widget tests never hit the network and repo-call counts keep
        // their exact pre-Task-5 semantics. Callers can append their own
        // modeEtasProvider override to supersede this (last wins).
        modeEtasProvider.overrideWith(
            (ref) => Future.value(const <RouteMode, TripRoute?>{})),
        ...overrides,
      ],
      child: MaterialApp(
        home: Scaffold(
          body: TripVibeSheet(
            controller: DraggableScrollableController(),
          ),
        ),
      ),
    ),
  );
  await t.pump();
  await t.pump(const Duration(milliseconds: 100));
}

final _liveSubs = <ProviderSubscription<dynamic>>[];

/// Keeps a live-provider subscription open (a dropped bare read never
/// delivers under fake async) for tests asserting on streamed values.
void containerListenLive(WidgetTester t) {
  final container =
      ProviderScope.containerOf(t.element(find.byType(TripVibeSheet)));
  _liveSubs.add(container.listen(livePositionsProvider('demo-trip'), (_, _) {}));
}

/// Closes subscriptions opened by [containerListenLive] so periodic
/// streams cancel before teardown (else "Timer is still pending").
void closeLiveListen() {
  for (final sub in _liveSubs) {
    sub.close();
  }
  _liveSubs.clear();
}

void main() {
  group('route progress helpers', () {
    test('nearestStepIndex picks closest maneuver', () {
      final route = sampleRoute();
      expect(
        nearestStepIndex(route, const LatLng(18.6581, 73.9451)),
        1,
      );
      expect(
        nearestStepIndex(route, const LatLng(18.6545, 73.9412)),
        0,
      );
    });

    test('minDistanceToRouteM is zero on-route, large off-route', () {
      final route = sampleRoute();
      expect(
        minDistanceToRouteM(route, const LatLng(18.6580, 73.9450)),
        closeTo(0, 0.5),
      );
      expect(
        minDistanceToRouteM(route, const LatLng(19.0, 74.5)),
        greaterThan(50),
      );
    });
  });

  group('route section', () {
    testWidgets('shows directions entry, steps, and Start', (t) async {
      const origin = LatLng(18.6545, 73.9412);
      final fake = FakeRoutingRepository(sampleRoute());
      await pumpSheet(t, overrides: [
        routingRepositoryProvider.overrideWithValue(fake),
        routeOriginProvider.overrideWith((ref) => origin),
        routeDestinationProvider.overrideWith(
            (ref) => const LatLng(18.6645, 73.9512)),
        myPositionProvider.overrideWith((ref) => origin),
      ]);
      // Semantics node merges child text into the container label, so
      // match by pattern.
      expect(find.bySemanticsLabel(RegExp('Route details')), findsOneWidget);
      expect(find.text('Your location'), findsOneWidget);
      expect(find.text('Destination'), findsOneWidget);
      expect(find.text('Turn right onto MG Road'), findsOneWidget);
      expect(find.text('Arrive at destination'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'Start'), findsOneWidget);
    });

    testWidgets('Start enables follow-me, End disables it', (t) async {
      final fake = FakeRoutingRepository(sampleRoute());
      await pumpSheet(t, overrides: [
        routingRepositoryProvider.overrideWithValue(fake),
        routeOriginProvider.overrideWith(
            (ref) => const LatLng(18.6545, 73.9412)),
        routeDestinationProvider.overrideWith(
            (ref) => const LatLng(18.6645, 73.9512)),
      ]);
      final container =
          ProviderScope.containerOf(t.element(find.byType(TripVibeSheet)));
      // The Maps preview header sits above Start: scroll it into view
      // before tapping (peek-height sheet clips it in the test viewport).
      await t.scrollUntilVisible(
        find.widgetWithText(FilledButton, 'Start'),
        100,
      );
      await t.tap(find.text('Start'));
      await t.pump();
      expect(container.read(navigatingProvider), isTrue);
      expect(container.read(mapFollowModeProvider), FollowMode.me);
      // ETA card: red long duration + distance · arrival, End control.
      expect(find.text('5 min'), findsOneWidget);
      expect(find.textContaining('2.3 km ·'), findsOneWidget);
      expect(find.text('End'), findsOneWidget);
      // The sheet kept the pre-Start scroll offset: bring End into view.
      await t.scrollUntilVisible(find.text('End'), -100);
      await t.tap(find.text('End'));
      await t.pump();
      expect(container.read(navigatingProvider), isFalse);
      expect(container.read(mapFollowModeProvider), FollowMode.none);
    });

    testWidgets('null route shows no-route card with retry', (t) async {
      await pumpSheet(t, overrides: [
        routeProvider.overrideWith((ref) => Future.value(null)),
        // Explicit empty: never hit the real network in widget tests.
        routesProvider.overrideWith((ref) => Future.value(<TripRoute>[])),
        routeOriginProvider.overrideWith(
            (ref) => const LatLng(18.6545, 73.9412)),
        routeDestinationProvider.overrideWith(
            (ref) => const LatLng(18.6645, 73.9512)),
      ]);
      expect(
        find.text('No route found — check connection'),
        findsOneWidget,
      );
      expect(find.text('Retry'), findsOneWidget);
      await t.scrollUntilVisible(find.text('Retry'), 200);
      await t.tap(find.text('Retry'));
      await t.pump();
      expect(t.takeException(), isNull);
    });

    testWidgets('retry refetches routes from the network', (t) async {
      final fake = FakeRoutingRepository(sampleRoute())..failFirst = true;
      await pumpSheet(t, overrides: [
        routingRepositoryProvider.overrideWithValue(fake),
        routeOriginProvider.overrideWith(
            (ref) => const LatLng(18.6545, 73.9412)),
        routeDestinationProvider.overrideWith(
            (ref) => const LatLng(18.6645, 73.9512)),
      ]);
      expect(
        find.text('No route found — check connection'),
        findsOneWidget,
      );
      expect(fake.calls, 1);
      await t.scrollUntilVisible(find.text('Retry'), 200);
      await t.tap(find.text('Retry'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      expect(fake.calls, 2);
      expect(find.text('Turn right onto MG Road'), findsOneWidget);
      expect(t.takeException(), isNull);
    });

    testWidgets('no endpoints shows no route section', (t) async {
      await pumpSheet(t);
      expect(find.bySemanticsLabel('Route details'), findsNothing);
    });

    testWidgets('demo convoy starts guided demo with pacers', (t) async {
      final fake = FakeRoutingRepository(sampleRoute());
      await pumpSheet(t, overrides: [
        routingRepositoryProvider.overrideWithValue(fake),
      ]);
      await t.tap(find.text('Demo convoy'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      final container =
          ProviderScope.containerOf(t.element(find.byType(TripVibeSheet)));
      expect(container.read(navigatingProvider), isTrue);
      expect(container.read(demoRepositoryProvider), isNotNull);
      expect(
        container.read(routeDestinationProvider),
        demoBhosariDestination,
      );
      // Pacers flow through the live provider for the demo trip.
      // Keep a live subscription (a dropped bare read never delivers),
      // advance past the 1s pacer tick, then read synchronously.
      containerListenLive(t);
      await t.pump();
      await t.pump(const Duration(seconds: 2));
      final live =
          container.read(livePositionsProvider('demo-trip')).value;
      expect(live, isNotNull);
      expect(live!.map((p) => p.uid), containsAll(['abhi', 'bapu']));
      // End exits cleanly with no residue.
      await t.scrollUntilVisible(find.text('End'), 100);
      await t.tap(find.text('End'));
      await t.pump();
      closeLiveListen();
      await t.pump();
      expect(container.read(navigatingProvider), isFalse);
      expect(container.read(demoRepositoryProvider), isNull);
      // Flush the demo-start SnackBar timer so teardown is clean.
      await t.pump(const Duration(seconds: 5));
      expect(t.takeException(), isNull);
    });

    testWidgets('demo shows per-member remaining chips', (t) async {
      final fake = FakeRoutingRepository(sampleRoute());
      final demo = DemoConvoyRepository(
        tripId: demoTripId,
        routePoints: sampleRoute().points,
      );
      await pumpSheet(t, overrides: [
        routingRepositoryProvider.overrideWithValue(fake),
        demoRepositoryProvider.overrideWith((ref) => demo),
        routeOriginProvider.overrideWith(
            (ref) => const LatLng(18.6545, 73.9412)),
        routeDestinationProvider.overrideWith(
            (ref) => const LatLng(18.6645, 73.9512)),
        navigatingProvider.overrideWith((ref) => true),
      ]);
      containerListenLive(t);
      await t.pump();
      await t.pump(const Duration(seconds: 2));
      expect(find.textContaining('Abhi ·'), findsOneWidget);
      expect(find.textContaining('Bapu ·'), findsOneWidget);
      // Close the kept subscription, then dispose the demo repo (the
      // test owns the instance) so the pacer timer stops before teardown.
      closeLiveListen();
      demo.dispose();
      await t.pump();
      expect(t.takeException(), isNull);
    });

    testWidgets('first fix re-anchors fallback origin', (t) async {      const fallback =
          LatLng(defaultMapCenterLat, defaultMapCenterLng);
      final fix = LatLng(fallback.latitude + 0.0004, fallback.longitude);
      final fake = FakeRoutingRepository(sampleRoute());
      await pumpSheet(t, overrides: [
        routingRepositoryProvider.overrideWithValue(fake),
        routeOriginProvider.overrideWith((ref) => fallback),
        routeDestinationProvider.overrideWith(
            (ref) => const LatLng(18.6645, 73.9512)),
        navigatingProvider.overrideWith((ref) => true),
      ]);
      final container =
          ProviderScope.containerOf(t.element(find.byType(TripVibeSheet)));
      container.read(myPositionProvider.notifier).state = fix;
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      // Origin follows the real fix (still navigating: no arrival here).
      expect(container.read(routeOriginProvider), fix);
      expect(container.read(navigatingProvider), isTrue);
      expect(t.takeException(), isNull);
    });

    testWidgets('simulate drive moves the fix along the route', (t) async {
      final fake = FakeRoutingRepository(sampleRoute());
      await pumpSheet(t, overrides: [
        routingRepositoryProvider.overrideWithValue(fake),
        routeOriginProvider.overrideWith(
            (ref) => const LatLng(18.6545, 73.9412)),
        routeDestinationProvider.overrideWith(
            (ref) => const LatLng(18.6645, 73.9512)),
        navigatingProvider.overrideWith((ref) => true),
        myPositionProvider.overrideWith(
            (ref) => const LatLng(18.6545, 73.9412)),
      ]);
      final container =
          ProviderScope.containerOf(t.element(find.byType(TripVibeSheet)));
      await t.scrollUntilVisible(
        find.bySemanticsLabel('Simulate drive'),
        100,
      );
      await t.tap(find.bySemanticsLabel('Simulate drive'));
      await t.pump();
      await t.pump(const Duration(seconds: 3));
      final moved = container.read(myPositionProvider);
      expect(moved, isNotNull);
      expect(
        const Distance().as(
            LengthUnit.Meter, const LatLng(18.6545, 73.9412), moved!),
        greaterThan(5),
      );
      await t.scrollUntilVisible(
        find.bySemanticsLabel('Stop simulation'),
        100,
      );
      await t.tap(find.bySemanticsLabel('Stop simulation'));
      await t.pump();
      final frozen = container.read(myPositionProvider);
      await t.pump(const Duration(seconds: 2));
      expect(container.read(myPositionProvider), frozen);
      expect(t.takeException(), isNull);
    });

    testWidgets('arrival asks confirmation; End stops with notice',
        (t) async {
      final dest = const LatLng(18.6645, 73.9512);
      final fake = FakeRoutingRepository(sampleRoute());
      await pumpSheet(t, overrides: [
        routingRepositoryProvider.overrideWithValue(fake),
        routeOriginProvider.overrideWith(
            (ref) => const LatLng(18.6545, 73.9412)),
        routeDestinationProvider.overrideWith((ref) => dest),
        navigatingProvider.overrideWith((ref) => true),
      ]);
      final container =
          ProviderScope.containerOf(t.element(find.byType(TripVibeSheet)));
      container.read(myPositionProvider.notifier).state = dest;
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      // Confirmation first — navigation stays active until the user ends it.
      expect(find.text("You've arrived"), findsOneWidget);
      expect(container.read(navigatingProvider), isTrue);
      await t.tap(find.text('End navigation'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      // Full exit: guidance off, endpoints cleared (no leftover lines).
      expect(container.read(navigatingProvider), isFalse);
      expect(container.read(routeOriginProvider), isNull);
      expect(container.read(routeDestinationProvider), isNull);
      expect(
        container.read(routeNoticeProvider),
        'Arrived at destination ✓',
      );
      expect(find.text('Arrived at destination ✓'), findsOneWidget);
    });

    testWidgets('Keep going dismisses without stopping or re-prompting',
        (t) async {
      final dest = const LatLng(18.6645, 73.9512);
      final fake = FakeRoutingRepository(sampleRoute());
      await pumpSheet(t, overrides: [
        routingRepositoryProvider.overrideWithValue(fake),
        routeOriginProvider.overrideWith(
            (ref) => const LatLng(18.6545, 73.9412)),
        routeDestinationProvider.overrideWith((ref) => dest),
        navigatingProvider.overrideWith((ref) => true),
      ]);
      final container =
          ProviderScope.containerOf(t.element(find.byType(TripVibeSheet)));
      container.read(myPositionProvider.notifier).state = dest;
      await t.pump();
      await t.pumpAndSettle();
      expect(find.text("You've arrived"), findsOneWidget);
      await t.tap(find.text('Keep going'));
      await t.pumpAndSettle();
      expect(container.read(navigatingProvider), isTrue);
      expect(find.text("You've arrived"), findsNothing);
      // Still at the destination: no second prompt.
      container.read(myPositionProvider.notifier).state =
          const LatLng(18.6646, 73.9513);
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      expect(find.text("You've arrived"), findsNothing);
      expect(container.read(navigatingProvider), isTrue);
    });

    testWidgets('reaching only the route end also asks', (t) async {
      // Destination pin far off-road; fix lands on the route's last point.
      final fake = FakeRoutingRepository(sampleRoute());
      await pumpSheet(t, overrides: [
        routingRepositoryProvider.overrideWithValue(fake),
        routeOriginProvider.overrideWith(
            (ref) => const LatLng(18.6545, 73.9412)),
        routeDestinationProvider.overrideWith(
            (ref) => const LatLng(18.7000, 74.0000)),
        navigatingProvider.overrideWith((ref) => true),
      ]);
      final container =
          ProviderScope.containerOf(t.element(find.byType(TripVibeSheet)));
      container.read(myPositionProvider.notifier).state =
          const LatLng(18.6645, 73.9512);
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      expect(find.text("You've arrived"), findsOneWidget);
    });

    testWidgets('deviation refetches once per 10s', (t) async {
      final fake = FakeRoutingRepository(sampleRoute());
      await pumpSheet(t, overrides: [
        routingRepositoryProvider.overrideWithValue(fake),
        routeOriginProvider.overrideWith(
            (ref) => const LatLng(18.6545, 73.9412)),
        routeDestinationProvider.overrideWith(
            (ref) => const LatLng(18.6645, 73.9512)),
        navigatingProvider.overrideWith((ref) => true),
      ]);
      expect(fake.calls, 1);
      final container =
          ProviderScope.containerOf(t.element(find.byType(TripVibeSheet)));
      // ~7km off-route: triggers exactly one reroute.
      container.read(myPositionProvider.notifier).state =
          const LatLng(18.70, 74.00);
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      expect(fake.calls, 2);
      expect(container.read(lastRerouteAtProvider), isNotNull);
      // Still off-route but inside the throttle: no further fetch.
      container.read(myPositionProvider.notifier).state =
          const LatLng(18.71, 74.01);
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      expect(fake.calls, 2);
    });

    testWidgets('reroute banner names the NEW route road', (t) async {
      const rerouted = TripRoute(
        points: [
          LatLng(18.70, 74.00),
          LatLng(18.68, 73.97),
          LatLng(18.6645, 73.9512),
        ],
        distanceM: 8500,
        durationS: 900,
        steps: [
          RouteStep(
            instruction: 'Head south',
            maneuverType: 'depart',
            modifier: 'south',
            distanceM: 500,
            durationS: 60,
            location: LatLng(18.70, 74.00),
          ),
          RouteStep(
            instruction: 'Turn left onto Adarsh Nagar Rd',
            maneuverType: 'turn',
            modifier: 'left',
            distanceM: 7000,
            durationS: 800,
            location: LatLng(18.68, 73.97),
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
      final fake = _TwoRouteFake(sampleRoute(), rerouted);
      await pumpSheet(t, overrides: [
        routingRepositoryProvider.overrideWithValue(fake),
        routeOriginProvider.overrideWith(
            (ref) => const LatLng(18.6545, 73.9412)),
        routeDestinationProvider.overrideWith(
            (ref) => const LatLng(18.6645, 73.9512)),
        navigatingProvider.overrideWith((ref) => true),
      ]);
      expect(find.textContaining('Fastest route now'), findsNothing);
      final container =
          ProviderScope.containerOf(t.element(find.byType(TripVibeSheet)));
      // ~7km off-route: fires exactly one reroute; the refetch serves the
      // NEW road while the banner must not keep the OLD one.
      container.read(myPositionProvider.notifier).state =
          const LatLng(18.70, 74.00);
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      await t.pump(const Duration(milliseconds: 100));
      expect(fake.calls, 2);
      final notice = container.read(routeNoticeProvider);
      expect(notice, startsWith('Fastest route now'));
      expect(notice, contains('Adarsh Nagar Rd'));
      expect(notice, isNot(contains('MG Road')));
      expect(
        find.text(
          'Fastest route now via Adarsh Nagar Rd — updated for your position',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('MG Road'), findsNothing);
      expect(t.takeException(), isNull);
    });

    testWidgets('empty post-reroute refetch clears the notice', (t) async {
      // Offline at reroute time: the refetch resolves [] (no route), so the
      // optimistic base notice must not stick around with no route behind it.
      final fake = FakeRoutingRepository(sampleRoute())..failLater = true;
      await pumpSheet(t, overrides: [
        routingRepositoryProvider.overrideWithValue(fake),
        routeOriginProvider.overrideWith(
            (ref) => const LatLng(18.6545, 73.9412)),
        routeDestinationProvider.overrideWith(
            (ref) => const LatLng(18.6645, 73.9512)),
        navigatingProvider.overrideWith((ref) => true),
      ]);
      expect(fake.calls, 1);
      final container =
          ProviderScope.containerOf(t.element(find.byType(TripVibeSheet)));
      container.read(myPositionProvider.notifier).state =
          const LatLng(18.70, 74.00);
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      await t.pump(const Duration(milliseconds: 100));
      expect(fake.calls, 2);
      expect(container.read(routeNoticeProvider), isNull);
      expect(find.textContaining('Fastest route now'), findsNothing);
      expect(
        find.text('No route found — check connection'),
        findsOneWidget,
      );
      expect(t.takeException(), isNull);
    });

    testWidgets('swap exchanges origin and destination', (t) async {
      const a = LatLng(18.65, 73.94);
      const b = LatLng(18.66, 73.95);
      final fake = FakeRoutingRepository(sampleRoute());
      await pumpSheet(t, overrides: [
        routingRepositoryProvider.overrideWithValue(fake),
        routeOriginProvider.overrideWith((ref) => a),
        routeDestinationProvider.overrideWith((ref) => b),
      ]);
      final container =
          ProviderScope.containerOf(t.element(find.byType(TripVibeSheet)));
      await t.tap(find.bySemanticsLabel('Swap origin and destination'));
      await t.pump();
      expect(container.read(routeOriginProvider), b);
      expect(container.read(routeDestinationProvider), a);
      expect(container.read(selectedRouteIndexProvider), 0);
    });

    testWidgets('alternate route cards switch selection', (t) async {
      const alt = TripRoute(
        points: [
          LatLng(18.6545, 73.9412),
          LatLng(18.6600, 73.9480),
          LatLng(18.6645, 73.9512),
        ],
        distanceM: 3100,
        durationS: 480,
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
            instruction: 'Turn left onto Nagar Road',
            maneuverType: 'turn',
            modifier: 'left',
            distanceM: 2000,
            durationS: 350,
            location: LatLng(18.6600, 73.9480),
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
      await pumpSheet(t, overrides: [
        routesProvider.overrideWith(
            (ref) => Future.value([sampleRoute(), alt])),
        routeOriginProvider.overrideWith(
            (ref) => const LatLng(18.6545, 73.9412)),
        routeDestinationProvider.overrideWith(
            (ref) => const LatLng(18.6645, 73.9512)),
      ]);
      // Route-option chips keep their via labels; the preview header
      // below repeats the selected route's via name (Maps header).
      // Chip-scoped matchers: the header repeats the same via text, so a
      // bare textContaining('via …') would double-match.
      final chips = find.byType(ChoiceChip);
      expect(chips, findsNWidgets(2));
      expect(
        find.widgetWithText(ChoiceChip, '5 min · 2.3 km via MG Road'),
        findsOneWidget,
      );
      expect(find.text('via MG Road'), findsOneWidget);
      final container =
          ProviderScope.containerOf(t.element(find.byType(TripVibeSheet)));
      await t.scrollUntilVisible(chips.at(1), 100);
      await t.tap(chips.at(1));
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
      expect(container.read(selectedRouteIndexProvider), 1);
      expect(find.text('Turn left onto Nagar Road'), findsOneWidget);
      expect(
        find.widgetWithText(ChoiceChip, '8 min · 3.1 km via Nagar Road'),
        findsOneWidget,
      );
    });

    group('navigation header banner', () {
      Future<void> pumpBanner(
        WidgetTester t, {
        List<dynamic> overrides = const [],
      }) async {
        await t.pumpWidget(
          ProviderScope(
            // ignore: argument_type_not_assignable
            overrides: [...overrides],
            child: const MaterialApp(
              home: Scaffold(body: NavHeaderBanner()),
            ),
          ),
        );
        await t.pump();
        await t.pump(const Duration(milliseconds: 100));
      }

      testWidgets('shows next maneuver while navigating', (t) async {
        await pumpBanner(t, overrides: [
          routesProvider.overrideWith(
              (ref) => Future.value([sampleRoute()])),
          navigatingProvider.overrideWith((ref) => true),
          myPositionProvider.overrideWith(
              (ref) => const LatLng(18.6581, 73.9451)),
        ]);
        expect(find.text('Turn right onto MG Road'), findsOneWidget);
        expect(find.textContaining('In '), findsOneWidget);
      });

      testWidgets('end button exits navigation', (t) async {
        await pumpBanner(t, overrides: [
          routesProvider.overrideWith(
              (ref) => Future.value([sampleRoute()])),
          navigatingProvider.overrideWith((ref) => true),
          mapFollowModeProvider
              .overrideWith((ref) => FollowMode.me),
          myPositionProvider.overrideWith(
              (ref) => const LatLng(18.6581, 73.9451)),
        ]);
        expect(find.text('Turn right onto MG Road'), findsOneWidget);
        await t.tap(find.bySemanticsLabel('End navigation'));
        await t.pump();
        final container =
            ProviderScope.containerOf(t.element(find.byType(NavHeaderBanner)));
        expect(container.read(navigatingProvider), isFalse);
        expect(container.read(mapFollowModeProvider), FollowMode.none);
        expect(find.text('Turn right onto MG Road'), findsNothing);
      });

      testWidgets('hidden when not navigating', (t) async {
        await pumpBanner(t, overrides: [
          routesProvider.overrideWith(
              (ref) => Future.value([sampleRoute()])),
          myPositionProvider.overrideWith(
              (ref) => const LatLng(18.6581, 73.9451)),
        ]);
        expect(find.text('Turn right onto MG Road'), findsNothing);
        expect(find.textContaining('In '), findsNothing);
      });

      TripRoute laneRoute() => const TripRoute(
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
                modifier: '',
                distanceM: 400,
                durationS: 60,
                location: LatLng(18.6545, 73.9412),
              ),
              RouteStep(
                instruction: 'Turn right onto MG Road',
                maneuverType: 'turn',
                modifier: 'right',
                distanceM: 1500,
                durationS: 200,
                location: LatLng(18.6580, 73.9450),
                ref: 'A2;E35',
                lanes: [
                  RouteLane(
                      indications: ['left', 'straight'], valid: true),
                  RouteLane(indications: ['straight'], valid: true),
                  RouteLane(indications: ['right'], valid: false),
                ],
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

      testWidgets('shows lane strip and shields for current step',
          (t) async {
        await pumpBanner(t, overrides: [
          routesProvider.overrideWith((ref) => Future.value([laneRoute()])),
          navigatingProvider.overrideWith((ref) => true),
          myPositionProvider.overrideWith(
              (ref) => const LatLng(18.6581, 73.9451)),
        ]);
        expect(find.bySemanticsLabel('Lane open'), findsNWidgets(2));
        expect(find.bySemanticsLabel('Lane closed'), findsOneWidget);
        expect(find.text('A2'), findsOneWidget);
        expect(find.text('E35'), findsOneWidget);
      });

      testWidgets('hides lane strip and shields without data', (t) async {
        await pumpBanner(t, overrides: [
          routesProvider.overrideWith(
              (ref) => Future.value([sampleRoute()])),
          navigatingProvider.overrideWith((ref) => true),
          myPositionProvider.overrideWith(
              (ref) => const LatLng(18.6581, 73.9451)),
        ]);
        expect(find.bySemanticsLabel('Lane open'), findsNothing);
        expect(find.bySemanticsLabel('Lane closed'), findsNothing);
        expect(find.bySemanticsLabel('Road shields'), findsNothing);
      });
    });
  });

  group('W2-3 avoid options, stop editing, badges and share', () {
    const origin = LatLng(18.6545, 73.9412);
    const destination = LatLng(18.6645, 73.9512);
    const stopA = LatLng(18.65, 73.94);
    const stopB = LatLng(18.66, 73.945);

    testWidgets('avoid toggles are honoured via Valhalla and labelled honestly',
        (t) async {
      final repo = _AvoidRecordingRepository();
      await pumpSheet(t, overrides: [
        routingRepositoryProvider.overrideWithValue(repo),
        routeOriginProvider.overrideWith((ref) => origin),
        routeDestinationProvider.overrideWith((ref) => destination),
      ]);
      await t.scrollUntilVisible(find.text('Avoid tolls'), 80);
      await t.tap(find.text('Avoid tolls'));
      await t.pump();
      expect(repo.avoidCalls, isNotEmpty);
      expect(repo.avoidCalls.last.toll, isTrue);
      expect(
        find.text('Honouring avoid options via Valhalla (drive only)'),
        findsOneWidget,
      );
      expect(find.text('Filtered locally — coming soon'), findsNothing);

      // Bike cannot express avoid classes: the toggle is disabled with a
      // reason and no invalid parameter reaches a server.
      await t.ensureVisible(find.text('Bike'));
      await t.pump();
      await t.tap(find.text('Bike'));
      await t.pump();
      expect(find.textContaining('Not available for this mode'), findsOneWidget);
      final before = repo.avoidCalls.length;
      await t.tap(find.text('Avoid ferries'));
      await t.pump();
      expect(repo.avoidCalls.length, before,
          reason: 'a disabled toggle must not refetch');
    });

    testWidgets('stops can be reordered, replaced and removed', (t) async {
      final repo = FakeRoutingRepository(sampleRoute());
      await pumpSheet(t, overrides: [
        routingRepositoryProvider.overrideWithValue(repo),
        routeOriginProvider.overrideWith((ref) => origin),
        routeDestinationProvider.overrideWith((ref) => destination),
        waypointsProvider.overrideWith((ref) => const [stopA, stopB]),
        searchFocusProvider.overrideWith(
          (ref) => const PlaceSearchResult(
            title: 'Alandi',
            subtitle: 'Alandi, Pune',
            lat: 18.6777,
            lng: 73.8989,
          ),
        ),
      ]);
      final container =
          ProviderScope.containerOf(t.element(find.byType(TripVibeSheet)));

      await t.scrollUntilVisible(
        find.bySemanticsLabel('Move stop 1 down'),
        80,
      );
      await t.tap(find.bySemanticsLabel('Move stop 1 down'));
      await t.pump();
      expect(container.read(waypointsProvider), [stopB, stopA]);

      await t.tap(
        find.bySemanticsLabel('Replace stop 1 with search result'),
      );
      await t.pump();
      expect(
        container.read(waypointsProvider).first,
        const LatLng(18.6777, 73.8989),
      );

      await t.tap(find.bySemanticsLabel('Remove stop 1'));
      await t.pump();
      expect(container.read(waypointsProvider), hasLength(1));
    });

    testWidgets('truthful attribute badges render, toll price never does',
        (t) async {
      final tagged = TripRoute(
        points: const [origin, destination],
        distanceM: 2300.5,
        durationS: 320,
        steps: const [],
        hasToll: true,
        hasHighway: true,
        hasFerry: false,
      );
      await pumpSheet(t, overrides: [
        routesProvider.overrideWith((ref) => Future.value([tagged])),
        routeOriginProvider.overrideWith((ref) => origin),
        routeDestinationProvider.overrideWith((ref) => destination),
      ]);
      await t.scrollUntilVisible(find.text('Toll road'), 120);
      expect(find.text('Toll road'), findsOneWidget);
      expect(find.text('Highway'), findsOneWidget);
      expect(find.text('Ferry'), findsNothing);
      expect(find.textContaining('₹'), findsNothing);
    });

    testWidgets('share route action exists, is enabled and never throws',
        (t) async {
      final repo = FakeRoutingRepository(sampleRoute());
      await pumpSheet(t, overrides: [
        routingRepositoryProvider.overrideWithValue(repo),
        routeOriginProvider.overrideWith((ref) => origin),
        routeDestinationProvider.overrideWith((ref) => destination),
      ]);
      await t.scrollUntilVisible(find.bySemanticsLabel('Share route'), 80);
      await t.tap(find.bySemanticsLabel('Share route'));
      await t.pump();
      expect(t.takeException(), isNull);
    });
  });
}

/// Records the options the provider actually forwards to the repository.
class _AvoidRecordingRepository extends FakeRoutingRepository {
  _AvoidRecordingRepository() : super(sampleRoute());

  final List<AvoidOptions> avoidCalls = [];

  @override
  Future<List<TripRoute>> fetchRoutesWithOptions({
    required LatLng origin,
    required LatLng destination,
    required RouteMode mode,
    List<LatLng> waypoints = const [],
    AvoidOptions avoidOptions = const AvoidOptions(),
    http.Client? client,
  }) async {
    calls++;
    avoidCalls.add(avoidOptions);
    return [route];
  }
}
