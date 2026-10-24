import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:navora/features/car/car_navigation_snapshot.dart';
import 'package:navora/features/home/providers/map_ui_providers.dart';
import 'package:navora/features/home/widgets/nav_banner.dart';
import 'package:navora/features/navigation/route_models.dart';
import 'package:navora/features/navigation/route_progress.dart';
import 'package:navora/features/navigation/route_providers.dart';

/// A 4-segment straight south-to-north route (equal legs, ~1.05 km total).
TripRoute _straightRoute() => const TripRoute(
      points: [
        LatLng(18.6500, 73.9400),
        LatLng(18.6525, 73.9400),
        LatLng(18.6550, 73.9400),
        LatLng(18.6575, 73.9400),
        LatLng(18.6600, 73.9400),
      ],
      distanceM: 1111,
      durationS: 200,
      steps: [],
    );

/// An L-shaped route: 527 m north, then 527 m east.
TripRoute _lRoute() => const TripRoute(
      points: [
        LatLng(18.6500, 73.9400),
        LatLng(18.6550, 73.9400),
        LatLng(18.6550, 73.9450),
      ],
      distanceM: 1054,
      durationS: 180,
      steps: [],
    );

LatLng _lerp(LatLng a, LatLng b, double t) => LatLng(
      a.latitude + (b.latitude - a.latitude) * t,
      a.longitude + (b.longitude - a.longitude) * t,
    );

/// Straight route with real steps so the nav banner renders (progress bar).
TripRoute _bannerRoute() => const TripRoute(
      points: [
        LatLng(18.6500, 73.9400),
        LatLng(18.6525, 73.9400),
        LatLng(18.6550, 73.9400),
        LatLng(18.6575, 73.9400),
        LatLng(18.6600, 73.9400),
      ],
      distanceM: 1111,
      durationS: 200,
      steps: [
        RouteStep(
          instruction: 'Head north',
          maneuverType: 'depart',
          modifier: '',
          distanceM: 555,
          durationS: 100,
          location: LatLng(18.6500, 73.9400),
        ),
        RouteStep(
          instruction: 'Turn right onto MG Road',
          maneuverType: 'turn',
          modifier: 'right',
          distanceM: 555,
          durationS: 100,
          location: LatLng(18.6550, 73.9400),
        ),
        RouteStep(
          instruction: 'Arrive at destination',
          maneuverType: 'arrive',
          modifier: '',
          distanceM: 0,
          durationS: 0,
          location: LatLng(18.6600, 73.9400),
        ),
      ],
    );

void main() {
  group('trip progress', () {
    test('is 0 at the start vertex and 1 at the destination', () {
      final route = _straightRoute();
      expect(tripProgress(route, route.points.first), closeTo(0, 1e-9));
      expect(tripProgress(route, route.points.last), closeTo(1, 1e-9));
    });

    test('is monotonic and matches the travelled fraction along the polyline',
        () {
      final route = _straightRoute();
      var previous = 0.0;
      for (var step = 0; step <= 10; step++) {
        final f = step / 10;
        // Map the fraction onto the polyline vertices (equal-length legs).
        final scaled = f * (route.points.length - 1);
        final index = scaled.floor().clamp(0, route.points.length - 2);
        final position = _lerp(
          route.points[index],
          route.points[index + 1],
          scaled - index,
        );
        final progress = tripProgress(route, position);
        expect(progress, greaterThanOrEqualTo(previous));
        expect(progress, closeTo(f, 0.02));
        previous = progress;
      }
    });

    test('off-route position snaps to the nearest segment', () {
      final route = _straightRoute();
      // Halfway along the route (between vertex 2 and 3), 60 m east of it.
      final onRoute = _lerp(route.points[2], route.points[3], 0.5);
      final offRoute = LatLng(onRoute.latitude, onRoute.longitude + 0.0006);
      expect(tripProgress(route, offRoute), closeTo(0.625, 0.02));
      // An off-route fix behind the origin clamps to 0, not negative.
      expect(
        tripProgress(
          route,
          LatLng(route.points.first.latitude - 0.002, 73.9400),
        ),
        closeTo(0, 1e-9),
      );
      // An off-route fix past the destination clamps to 1.
      expect(
        tripProgress(
          route,
          LatLng(route.points.last.latitude + 0.002, 73.9400),
        ),
        closeTo(1, 1e-9),
      );
    });

    test('corner of an L-shaped route is halfway', () {
      final route = _lRoute();
      // Legs are equal to within ~5% on the globe (lat vs cos(lat) lng), so
      // the corner is with 2% of half the trip.
      expect(tripProgress(route, route.points[1]), closeTo(0.5, 0.02));
      final halfSecondLeg = _lerp(route.points[1], route.points[2], 0.5);
      expect(tripProgress(route, halfSecondLeg), closeTo(0.75, 0.02));
    });

    test('clamps to 0..1 and never returns NaN on degenerate input', () {
      const empty = TripRoute(points: [], distanceM: 0, durationS: 0, steps: []);
      expect(tripProgress(empty, const LatLng(18.65, 73.94)), 0);

      const single = TripRoute(
        points: [LatLng(18.65, 73.94)],
        distanceM: 0,
        durationS: 0,
        steps: [],
      );
      expect(tripProgress(single, const LatLng(18.65, 73.94)), 0);
      expect(tripProgress(single, const LatLng(19, 74)), 0);

      const zeroLength = TripRoute(
        points: [LatLng(18.65, 73.94), LatLng(18.65, 73.94)],
        distanceM: 0,
        durationS: 0,
        steps: [],
      );
      final zero = tripProgress(zeroLength, const LatLng(18.65, 73.94));
      expect(zero.isNaN, isFalse);
      expect(zero, 0);

      final route = _straightRoute();
      for (final position in const [
        LatLng(double.nan, 73.94),
        LatLng(18.65, double.nan),
        LatLng(double.infinity, 73.94),
      ]) {
        final progress = tripProgress(route, position);
        expect(progress.isNaN, isFalse);
        expect(progress.isFinite, isTrue);
        expect(progress, inInclusiveRange(0, 1));
      }
    });

    test('progress is always within 0..1 for arbitrary fixes', () {
      final route = _lRoute();
      for (final position in const [
        LatLng(0, 0),
        LatLng(18.6501, 73.9399),
        LatLng(18.6551, 73.9451),
        LatLng(90, 180),
        LatLng(-90, -180),
      ]) {
        final progress = tripProgress(route, position);
        expect(progress, inInclusiveRange(0, 1));
      }
    });
  });

  group('car completion percent mirror', () {
    test('maps progress to an integer 0..100', () {
      expect(routeCompletionPercent(0), 0);
      expect(routeCompletionPercent(0.5), 50);
      expect(routeCompletionPercent(0.506), 51);
      expect(routeCompletionPercent(1), 100);
    });

    test('clamps out-of-range and non-finite values honestly', () {
      expect(routeCompletionPercent(1.7), 100);
      expect(routeCompletionPercent(-0.4), 0);
      expect(routeCompletionPercent(double.nan), 0);
      expect(routeCompletionPercent(double.infinity), 0);
      expect(routeCompletionPercent(double.negativeInfinity), 0);
    });

    test('phone progress and car percent agree at start/destination', () {
      final route = _straightRoute();
      expect(
        routeCompletionPercent(tripProgress(route, route.points.first)),
        0,
      );
      expect(
        routeCompletionPercent(tripProgress(route, route.points.last)),
        100,
      );
    });

    test('car snapshot carries the validated completionPercent wire field', () {
      const snapshot = CarNavigationSnapshot(
        destination: 'Wagholi, Pune',
        distanceM: 8200,
        durationS: 720,
        completionPercent: 42,
      );
      expect(snapshot.isValid, isTrue);
      expect(CarNavigationSnapshot.keyCompletionPercent, 'completionPercent');
      expect(CarNavigationSnapshot.maxCompletionPercent, 100);
      expect(
        (snapshot.toMap()[CarNavigationSnapshot.keyCompletionPercent] as num)
            .toInt(),
        42,
      );
      // Default is 0 so every pre-existing call site stays valid.
      expect(
        const CarNavigationSnapshot(
          destination: 'Wagholi',
          distanceM: 1,
          durationS: 1,
        ).completionPercent,
        0,
      );
      // Out-of-range values are rejected by the car contract.
      expect(
        const CarNavigationSnapshot(
          destination: 'Wagholi',
          distanceM: 1,
          durationS: 1,
          completionPercent: 101,
        ).isValid,
        isFalse,
      );
      expect(
        const CarNavigationSnapshot(
          destination: 'Wagholi',
          distanceM: 1,
          durationS: 1,
          completionPercent: -1,
        ).isValid,
        isFalse,
      );
    });
  });

  group('nav banner progress bar', () {
    Widget bannerHarness({
      required TripRoute route,
      required LatLng me,
      required bool navigating,
    }) {
      return ProviderScope(
        overrides: [
          routesProvider.overrideWith((ref) => Future.value([route])),
          navigatingProvider.overrideWith((ref) => navigating),
          myPositionProvider.overrideWith((ref) => me),
        ],
        child: const MaterialApp(home: Scaffold(body: NavHeaderBanner())),
      );
    }

    testWidgets('shows a thin, non-blocking progress bar while navigating',
        (t) async {
      final route = _bannerRoute();
      final me = _lerp(route.points[1], route.points[2], 0.5);
      await t.pumpWidget(bannerHarness(route: route, me: me, navigating: true));
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));

      final bar = t.widget<LinearProgressIndicator>(
        find.byType(LinearProgressIndicator),
      );
      expect(bar.value, closeTo(0.375, 0.02));
      expect(bar.minHeight, lessThanOrEqualTo(4));
      expect(
        find.ancestor(
          of: find.byType(LinearProgressIndicator),
          matching: find.byType(IgnorePointer),
        ),
        findsWidgets,
      );
      // Progress is additive: the textual maneuver cue stays primary.
      expect(find.text('Turn right onto MG Road'), findsOneWidget);
    });

    testWidgets('progress bar is absent outside navigation', (t) async {
      final route = _bannerRoute();
      await t.pumpWidget(bannerHarness(
        route: route,
        me: route.points[1],
        navigating: false,
      ));
      await t.pump();
      expect(find.byType(LinearProgressIndicator), findsNothing);
    });

    testWidgets('progress bar advances with the position fix', (t) async {
      final route = _bannerRoute();
      final container = ProviderContainer(
        overrides: [
          routesProvider.overrideWith((ref) => Future.value([route])),
          navigatingProvider.overrideWith((ref) => true),
        ],
      );
      addTearDown(container.dispose);
      container.read(myPositionProvider.notifier).state =
          _lerp(route.points[1], route.points[2], 0.5);
      await t.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: Scaffold(body: NavHeaderBanner())),
        ),
      );
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      final first = t
          .widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator))
          .value!;

      container.read(myPositionProvider.notifier).state =
          _lerp(route.points[2], route.points[3], 0.5);
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      final second = t
          .widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator))
          .value!;

      expect(second, greaterThan(first));
    });
  });
}
