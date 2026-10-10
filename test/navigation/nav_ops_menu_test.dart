import 'dart:ui' show Tristate;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:navora/features/home/map/map_tiles.dart';
import 'package:navora/features/home/providers/map_ui_providers.dart';
import 'package:navora/features/home/widgets/convoy_map.dart';
import 'package:navora/features/home/widgets/trip_vibe_sheet.dart';
import 'package:navora/features/navigation/route_models.dart';
import 'package:navora/features/navigation/route_providers.dart';

TripRoute opsSampleRoute() => const TripRoute(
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

/// Nav-mode sheet harness: guiding with a loaded route (no network).
Widget buildNavSheetHarness({bool navigating = true}) {
  return ProviderScope(
    overrides: [
      routesProvider.overrideWith((ref) => Future.value([opsSampleRoute()])),
      routeOriginProvider.overrideWith(
          (ref) => const LatLng(18.6545, 73.9412)),
      routeDestinationProvider.overrideWith(
          (ref) => const LatLng(18.6645, 73.9512)),
      navigatingProvider.overrideWith((ref) => navigating),
      myPositionProvider.overrideWith(
          (ref) => const LatLng(18.6545, 73.9412)),
    ],
    child: MaterialApp(
      home: Scaffold(
        body: TripVibeSheet(
          controller: DraggableScrollableController(),
        ),
      ),
    ),
  );
}

/// Default harness: guiding (ops rows visible).
Widget get kNavSheetHarness => buildNavSheetHarness();

Future<void> settleOps(WidgetTester t) async {
  await t.pump();
  await t.pump(const Duration(milliseconds: 100));
}

ProviderContainer containerOf(WidgetTester t) =>
    ProviderScope.containerOf(t.element(find.byType(TripVibeSheet)));

/// Scrolls the sheet until [finder] is visible (ops rows sit below the
/// route card in the peek-height sheet).
Future<void> reveal(WidgetTester t, Finder finder) async {
  await t.scrollUntilVisible(finder, 200);
}

/// True when any semantics node under [finder] reports [want] for the
/// toggled flag. Toggle rows expose state via the wrapper `Semantics`
/// (`toggled:`), which merges with the row's label node.
bool semanticsToggledIs(
  WidgetTester t,
  Finder finder,
  Tristate want,
) {
  for (final el in finder.evaluate()) {
    final box = (el as RenderObjectElement).renderObject as RenderBox;
    final toggled =
        box.debugSemantics?.getSemanticsData().flagsCollection.isToggled;
    if (toggled == want) return true;
  }
  return false;
}

void main() {
  test('traffic toggle defaults off', () {
    final c = ProviderContainer();
    addTearDown(c.dispose);
    expect(c.read(showTrafficProvider), isFalse);
  });

  test('driving avatar defaults to arrow', () {
    final c = ProviderContainer();
    addTearDown(c.dispose);
    expect(c.read(drivingAvatarProvider), DrivingAvatar.arrow);
  });

  group('avatar runtime image', () {
    test('car runtime image renders bytes', () async {
      expect(await navCarPng(), isNotEmpty);
    });

    test('image falls back to the sprite triangle until installed', () {
      expect(
        navAvatarImage(
          avatar: DrivingAvatar.arrow,
          carAdded: true,
          arrowAdded: true,
        ),
        navArrowImageName,
      );
      expect(
        navAvatarImage(
          avatar: DrivingAvatar.car,
          carAdded: true,
          arrowAdded: true,
        ),
        navCarImageName,
      );
      expect(
        navAvatarImage(
          avatar: DrivingAvatar.car,
          carAdded: false,
          arrowAdded: true,
        ),
        'triangle',
      );
    });

    test('car reads larger than the guiding arrow', () {
      expect(
        navAvatarSize(navigating: true, avatar: DrivingAvatar.car),
        greaterThan(
          navAvatarSize(navigating: true, avatar: DrivingAvatar.arrow),
        ),
      );
    });
  });

  group('nav ops menu', () {
    testWidgets('nav sheet shows ops rows while guiding', (t) async {
      await t.pumpWidget(kNavSheetHarness);
      await settleOps(t);
      expect(find.text('Share trip progress'), findsOneWidget);
      expect(find.text('Search along route'), findsOneWidget);
    });

    testWidgets('all ops rows present in Maps order', (t) async {
      await t.pumpWidget(kNavSheetHarness);
      await settleOps(t);
      const order = [
        'Music',
        'Add a report',
        'Share trip progress',
        'Search along route',
        'Directions',
        'Show traffic on map',
        'Show satellite map',
        'Driving avatar',
      ];
      for (final label in order) {
        await reveal(t, find.text(label));
        expect(find.text(label), findsOneWidget, reason: label);
      }
      // Vertical order matches Maps (media → report → share → search →
      // directions → toggles → avatar).
      final ys = [
        for (final label in order)
          t.getCenter(find.text(label).last).dy,
      ];
      for (var i = 1; i < ys.length; i++) {
        expect(ys[i], greaterThan(ys[i - 1]),
            reason: '${order[i]} should sit below ${order[i - 1]}');
      }
      expect(t.takeException(), isNull);
    });

    testWidgets('ops rows hidden when not navigating', (t) async {
      await t.pumpWidget(buildNavSheetHarness(navigating: false));
      await settleOps(t);
      expect(find.text('Share trip progress'), findsNothing);
      expect(find.text('Search along route'), findsNothing);
      expect(find.text('Show traffic on map'), findsNothing);
      expect(find.text('Driving avatar'), findsNothing);
      expect(t.takeException(), isNull);
    });

    testWidgets('ops rows are 48dp with button semantics', (t) async {
      await t.pumpWidget(kNavSheetHarness);
      await settleOps(t);
      for (final label in [
        'Music',
        'Add a report',
        'Share trip progress',
        'Search along route',
        'Directions',
        'Show traffic on map',
        'Show satellite map',
        'Driving avatar',
      ]) {
        // RegExp: the row label merges with its title text; ListTile also
        // contributes its own node — every matching node must be 48dp.
        final row = find.bySemanticsLabel(RegExp(label));
        expect(row, findsWidgets, reason: label);
        await reveal(t, row.first);
        for (final el in row.evaluate()) {
          final box = (el as RenderObjectElement).renderObject as RenderBox;
          expect(box.size.height, greaterThanOrEqualTo(48), reason: label);
          expect(box.size.width, greaterThanOrEqualTo(48), reason: label);
        }
      }
      expect(t.takeException(), isNull);
    });

    testWidgets('toggle rows expose on/off state to assistive tech',
        (t) async {
      await t.pumpWidget(kNavSheetHarness);
      await settleOps(t);
      for (final label in ['Show traffic on map', 'Show satellite map']) {
        await reveal(t, find.text(label));
        expect(
          semanticsToggledIs(
            t,
            find.bySemanticsLabel(RegExp(label)),
            Tristate.isFalse,
          ),
          isTrue,
          reason: '$label should report toggled-off by default',
        );
      }
      await t.tap(find.text('Show traffic on map'));
      await t.pump();
      expect(
        semanticsToggledIs(
          t,
          find.bySemanticsLabel(RegExp('Show traffic on map')),
          Tristate.isTrue,
        ),
        isTrue,
        reason: 'traffic should report toggled-on after tap',
      );
      await t.tap(find.text('Show satellite map'));
      await t.pump();
      expect(
        semanticsToggledIs(
          t,
          find.bySemanticsLabel(RegExp('Show satellite map')),
          Tristate.isTrue,
        ),
        isTrue,
        reason: 'satellite should report toggled-on after tap',
      );
      await t.pump(const Duration(seconds: 5));
      expect(t.takeException(), isNull);
    });

    testWidgets('media stub shows coming-soon notice', (t) async {
      await t.pumpWidget(kNavSheetHarness);
      await settleOps(t);
      await reveal(t, find.text('Music'));
      await t.tap(find.text('Music'));
      await t.pump();
      expect(find.text('Music coming soon'), findsOneWidget);
      await t.pump(const Duration(seconds: 5));
      expect(t.takeException(), isNull);
    });

    testWidgets('Add a report opens the report sheet', (t) async {
      await t.pumpWidget(kNavSheetHarness);
      await settleOps(t);
      await reveal(t, find.text('Add a report'));
      await t.tap(find.text('Add a report'));
      await t.pumpAndSettle();
      // ReportSheet rows (Task 3 entry point — no second sheet).
      expect(find.text('Crash'), findsOneWidget);
      expect(find.text('Hazard'), findsOneWidget);
      expect(t.takeException(), isNull);
    });

    testWidgets('share row taps without crashing', (t) async {
      await t.pumpWidget(kNavSheetHarness);
      await settleOps(t);
      await reveal(t, find.text('Share trip progress'));
      await t.tap(find.text('Share trip progress'));
      await t.pump();
      await t.pump(const Duration(seconds: 1));
      // No share target in tests: the row must never throw.
      expect(t.takeException(), isNull);
    });

    testWidgets('search row requests search focus (stub tooltip)',
        (t) async {
      await t.pumpWidget(kNavSheetHarness);
      await settleOps(t);
      expect(
        find.byWidgetPredicate(
          (w) =>
              w is Tooltip &&
              w.message == 'Search along route coming soon',
        ),
        findsOneWidget,
      );
      final c = containerOf(t);
      expect(c.read(searchFieldFocusNonceProvider), 0);
      await reveal(t, find.text('Search along route'));
      await t.tap(find.text('Search along route'));
      await t.pump();
      expect(c.read(searchFieldFocusNonceProvider), 1);
      expect(find.text('Search along route coming soon'), findsOneWidget);
      await t.pump(const Duration(seconds: 5));
      expect(t.takeException(), isNull);
    });

    testWidgets('Directions opens the itinerary sheet', (t) async {
      await t.pumpWidget(kNavSheetHarness);
      await settleOps(t);
      await reveal(t, find.text('Directions'));
      await t.tap(find.text('Directions'));
      await t.pumpAndSettle();
      expect(find.bySemanticsLabel('Route directions'), findsOneWidget);
      expect(find.text('Turn right onto MG Road'), findsAtLeastNWidgets(1));
      expect(t.takeException(), isNull);
    });

    testWidgets('traffic toggle is a pure flag with coming-soon notice',
        (t) async {
      await t.pumpWidget(kNavSheetHarness);
      await settleOps(t);
      final c = containerOf(t);
      expect(c.read(showTrafficProvider), isFalse);
      await reveal(t, find.text('Show traffic on map'));
      await t.tap(find.text('Show traffic on map'));
      await t.pump();
      expect(c.read(showTrafficProvider), isTrue);
      expect(find.text('Traffic overlay coming soon'), findsOneWidget);
      // Off again: pure flag flip, no notice.
      await t.tap(find.text('Show traffic on map'));
      await t.pump();
      expect(c.read(showTrafficProvider), isFalse);
      await t.pump(const Duration(seconds: 5));
      expect(t.takeException(), isNull);
    });

    testWidgets('satellite toggle writes the real map style', (t) async {
      await t.pumpWidget(kNavSheetHarness);
      await settleOps(t);
      final c = containerOf(t);
      expect(c.read(mapStyleProvider), MapStyle.standard);
      await reveal(t, find.text('Show satellite map'));
      await t.tap(find.text('Show satellite map'));
      await t.pump();
      expect(c.read(mapStyleProvider), MapStyle.satellite);
      await t.tap(find.text('Show satellite map'));
      await t.pump();
      expect(c.read(mapStyleProvider), MapStyle.standard);
      expect(t.takeException(), isNull);
    });

    testWidgets('driving avatar cycles arrow to car and back', (t) async {
      await t.pumpWidget(kNavSheetHarness);
      await settleOps(t);
      final c = containerOf(t);
      expect(c.read(drivingAvatarProvider), DrivingAvatar.arrow);
      await reveal(t, find.text('Driving avatar'));
      expect(find.text('Arrow'), findsOneWidget);
      await t.tap(find.text('Driving avatar'));
      await t.pump();
      expect(c.read(drivingAvatarProvider), DrivingAvatar.car);
      expect(find.text('Car'), findsOneWidget);
      await t.tap(find.text('Driving avatar'));
      await t.pump();
      expect(c.read(drivingAvatarProvider), DrivingAvatar.arrow);
      expect(t.takeException(), isNull);
    });

    testWidgets('disabled Add-stops control is not actionable',
        (t) async {
      // Preview mode (endpoints set, not navigating): the Add-stops stub
      // sits in the preview action row.
      await t.pumpWidget(buildNavSheetHarness(navigating: false));
      await settleOps(t);
      final node = t.getSemantics(find.bySemanticsLabel(RegExp('Add stops')));
      // Disabled: readers must not see an enabled/actionable button.
      expect(
        node.getSemanticsData().flagsCollection.isEnabled,
        Tristate.isFalse,
      );
      expect(t.takeException(), isNull);
    });
  });
}
