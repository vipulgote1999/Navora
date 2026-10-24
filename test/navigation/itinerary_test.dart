import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:navora/features/home/providers/map_ui_providers.dart';
import 'package:navora/features/home/widgets/nav_banner.dart';
import 'package:navora/features/home/widgets/route_itinerary_sheet.dart';
import 'package:navora/features/navigation/elevation_profile.dart';
import 'package:navora/features/navigation/elevation_repository.dart';
import 'package:navora/features/navigation/route_models.dart';
import 'package:navora/features/navigation/route_providers.dart';

TripRoute sampleItineraryRoute() => const TripRoute(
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

Widget buildBannerHarness({LatLng? me, bool navigating = true}) {
  return ProviderScope(
    overrides: [
      routesProvider.overrideWith(
        (ref) => Future.value([sampleItineraryRoute()]),
      ),
      navigatingProvider.overrideWith((ref) => navigating),
      myPositionProvider.overrideWith(
        (ref) => me ?? const LatLng(18.6545, 73.9412),
      ),
      // Hermetic: the itinerary's elevation section stays hidden unless a
      // test supplies a profile (never hits OpenTopoData from a widget test).
      activeElevationProfileProvider.overrideWith((ref) async => null),
    ],
    child: const MaterialApp(
      home: Scaffold(body: NavHeaderBanner()),
    ),
  );
}

/// A real profile from pure math (no network): 500 -> 540 -> 520 m.
ElevationProfile elevationFixture() =>
    buildElevationProfile(const [
      ElevationSample(distanceM: 0, elevationM: 500),
      ElevationSample(distanceM: 500, elevationM: 540),
      ElevationSample(distanceM: 1000, elevationM: 520),
    ])!;

/// Harness that opens the itinerary sheet directly, with an optional profile.
Widget buildSheetHarness({ElevationProfile? profile}) {
  return ProviderScope(
    overrides: [
      routesProvider.overrideWith(
        (ref) => Future.value([sampleItineraryRoute()]),
      ),
      navigatingProvider.overrideWith((ref) => true),
      myPositionProvider.overrideWith(
        (ref) => const LatLng(18.6545, 73.9412),
      ),
      activeElevationProfileProvider.overrideWith((ref) async => profile),
    ],
    child: MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => FilledButton(
            onPressed: () => RouteItinerarySheet.show(context),
            child: const Text('Open itinerary'),
          ),
        ),
      ),
    ),
  );
}

Future<void> openItinerary(WidgetTester t, {ElevationProfile? profile}) async {
  await t.pumpWidget(buildSheetHarness(profile: profile));
  await t.pump();
  await t.tap(find.text('Open itinerary'));
  await t.pumpAndSettle();
}

/// Default harness: navigating at the first step with a next maneuver ahead.
Widget get kBannerHarness => buildBannerHarness();

Future<void> settleBanner(WidgetTester t) async {
  await t.pump();
  await t.pump(const Duration(milliseconds: 100));
}

void main() {
  testWidgets('banner shows Then strip with next maneuver', (t) async {
    await t.pumpWidget(kBannerHarness);
    await settleBanner(t);
    expect(find.textContaining('Then'), findsOneWidget);
  });

  testWidgets('Then strip hides on the final step', (t) async {
    await t.pumpWidget(buildBannerHarness(
      me: const LatLng(18.6645, 73.9512),
    ));
    await settleBanner(t);
    // Current instruction still shows; no next step, so no Then-strip.
    expect(find.text('Arrive at destination'), findsOneWidget);
    expect(find.textContaining('Then'), findsNothing);
  });

  testWidgets('Then strip hidden when not navigating', (t) async {
    await t.pumpWidget(buildBannerHarness(navigating: false));
    await settleBanner(t);
    expect(find.textContaining('Then'), findsNothing);
  });

  testWidgets('opening directions preserves the collapsed banner', (t) async {
    await t.pumpWidget(kBannerHarness);
    await settleBanner(t);
    expect(find.textContaining('Then'), findsOneWidget);
    await t.tap(find.bySemanticsLabel('Show directions'));
    await t.pumpAndSettle();
    expect(find.bySemanticsLabel('Route directions'), findsOneWidget);
    // Dismiss the sheet without touching the banner.
    Navigator.of(t.element(find.bySemanticsLabel('Route directions'))).pop();
    await t.pumpAndSettle();
    expect(find.bySemanticsLabel('Route directions'), findsNothing);
    // Still collapsed: Then-strip visible, expanded preview rows absent.
    expect(find.textContaining('Then'), findsOneWidget);
    expect(find.text('Arrive at destination'), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('tapping the banner body toggles the expanded preview',
      (t) async {
    await t.pumpWidget(kBannerHarness);
    await settleBanner(t);
    await t.tap(find.text('Head north'));
    await t.pump();
    expect(find.textContaining('Then'), findsNothing);
    expect(find.text('Arrive at destination'), findsOneWidget);
    await t.tap(find.text('Head north'));
    await t.pump();
    expect(find.textContaining('Then'), findsOneWidget);
    expect(find.text('Arrive at destination'), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('directions button opens the full itinerary', (t) async {
    await t.pumpWidget(kBannerHarness);
    await settleBanner(t);
    final button = find.bySemanticsLabel('Show directions');
    expect(button, findsOneWidget);
    final size = t.getSize(button);
    expect(size.width, greaterThanOrEqualTo(48));
    expect(size.height, greaterThanOrEqualTo(48));
    await t.tap(button);
    await t.pumpAndSettle();
    expect(find.bySemanticsLabel('Route directions'), findsOneWidget);
    // The banner itself uses Rows, never ListTiles — all three are the sheet.
    expect(find.byType(ListTile), findsNWidgets(3));
    expect(find.text('Turn right onto MG Road'), findsAtLeastNWidgets(1));
    // Current step (Head north) is highlighted in the sheet.
    final current =
        t.widget<ListTile>(find.widgetWithText(ListTile, 'Head north'));
    expect(current.selected, isTrue);
    final later = t.widget<ListTile>(
        find.widgetWithText(ListTile, 'Arrive at destination'));
    expect(later.selected, isFalse);
    expect(t.takeException(), isNull);
  });

  testWidgets('RouteItinerarySheet.show lists every step', (t) async {
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          routesProvider.overrideWith(
            (ref) => Future.value([sampleItineraryRoute()]),
          ),
          navigatingProvider.overrideWith((ref) => true),
          myPositionProvider.overrideWith(
            (ref) => const LatLng(18.6545, 73.9412),
          ),
          activeElevationProfileProvider.overrideWith((ref) async => null),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => FilledButton(
                onPressed: () => RouteItinerarySheet.show(context),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );
    await settleBanner(t);
    await t.tap(find.text('Open'));
    await t.pumpAndSettle();
    expect(find.bySemanticsLabel('Route directions'), findsOneWidget);
    expect(find.widgetWithText(ListTile, 'Head north'), findsOneWidget);
    expect(
        find.widgetWithText(ListTile, 'Turn right onto MG Road'),
        findsOneWidget);
    expect(
        find.widgetWithText(ListTile, 'Arrive at destination'),
        findsOneWidget);
    expect(t.takeException(), isNull);
  });

  group('elevation section', () {
    testWidgets('hidden honestly when no profile is available', (t) async {
      await openItinerary(t);
      expect(find.byKey(const Key('elevation-section')), findsNothing);
      expect(find.byKey(const Key('elevation-sparkline')), findsNothing);
      expect(find.textContaining('SRTM30m'), findsNothing);
      // The step list still renders.
      expect(find.widgetWithText(ListTile, 'Head north'), findsOneWidget);
      expect(t.takeException(), isNull);
    });

    testWidgets('shows sparkline, gain/loss and attribution when available',
        (t) async {
      await openItinerary(t, profile: elevationFixture());
      final section = find.byKey(const Key('elevation-section'));
      expect(section, findsOneWidget);
      // Display-only section still keeps a 48 dp minimum target box.
      expect(t.getSize(section).height, greaterThanOrEqualTo(48));
      expect(find.byKey(const Key('elevation-sparkline')), findsOneWidget);
      // Pure gain/loss from the fixture: 500 -> 540 -> 520 m.
      expect(find.textContaining('40 m ascent'), findsOneWidget);
      expect(find.textContaining('20 m descent'), findsOneWidget);
      // Keyless-data attribution is always visible with the section.
      expect(find.textContaining('SRTM30m / OpenTopoData'), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('Elevation profile')), findsOneWidget);
      // Steps are unaffected by the extra section.
      expect(find.widgetWithText(ListTile, 'Head north'), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  });
}
