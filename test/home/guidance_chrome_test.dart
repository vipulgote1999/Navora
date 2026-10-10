import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navora/features/home/map_shell.dart';
import 'package:navora/features/home/providers/map_ui_providers.dart';
import 'package:navora/features/home/widgets/map_fabs.dart';
import 'package:navora/features/navigation/route_providers.dart';

/// Guiding harness with no GPS speed fix (null speed).
Widget get kGuidingHarnessNoSpeed => ProviderScope(
      overrides: [
        navigatingProvider.overrideWith((ref) => true),
        mySpeedMpsProvider.overrideWith((ref) => null),
      ],
      child: const MaterialApp(
        home: Scaffold(body: Center(child: NavSpeedPill())),
      ),
    );

Widget _pillHarness({
  required bool navigating,
  double? speed,
  FollowMode follow = FollowMode.none,
  Widget child = const NavSpeedPill(),
}) {
  return ProviderScope(
    overrides: [
      navigatingProvider.overrideWith((ref) => navigating),
      mySpeedMpsProvider.overrideWith((ref) => speed),
      mapFollowModeProvider.overrideWith((ref) => follow),
    ],
    child: MaterialApp(home: Scaffold(body: Center(child: child))),
  );
}

Widget _fabsHarness({required bool navigating}) {
  return ProviderScope(
    overrides: [
      navigatingProvider.overrideWith((ref) => navigating),
      mapMutedProvider.overrideWith((ref) => false),
    ],
    child: const MaterialApp(home: Scaffold(body: MapFabs())),
  );
}

void main() {
  testWidgets('speed pill shows 0 km/h while guiding without fix', (t) async {
    await t.pumpWidget(kGuidingHarnessNoSpeed);
    expect(find.text('0 km/h'), findsOneWidget);
  });

  testWidgets('speed pill hidden in explore without fix', (t) async {
    await t.pumpWidget(_pillHarness(navigating: false, speed: null));
    await t.pump();
    expect(find.text('0 km/h'), findsNothing);
  });

  testWidgets('speed pill hidden in explore with fix', (t) async {
    await t.pumpWidget(_pillHarness(navigating: false, speed: 10));
    await t.pump();
    expect(find.text('36 km/h'), findsNothing);
  });

  testWidgets('speed pill converts known speed while guiding', (t) async {
    await t.pumpWidget(_pillHarness(navigating: true, speed: 10));
    expect(find.text('36 km/h'), findsOneWidget);
  });

  testWidgets('recenter pill hidden in explore mode', (t) async {
    await t.pumpWidget(_pillHarness(
      navigating: false,
      child: const GuidanceRecenterPill(),
    ));
    await t.pump();
    expect(find.bySemanticsLabel('Re-center'), findsNothing);
  });

  testWidgets('recenter pill hidden while guiding and following', (t) async {
    await t.pumpWidget(_pillHarness(
      navigating: true,
      follow: FollowMode.me,
      child: const GuidanceRecenterPill(),
    ));
    await t.pump();
    expect(find.bySemanticsLabel('Re-center'), findsNothing);
  });

  testWidgets('recenter pill visible with 48dp box when unfollowed',
      (t) async {
    await t.pumpWidget(_pillHarness(
      navigating: true,
      follow: FollowMode.none,
      child: const GuidanceRecenterPill(),
    ));
    await t.pump();
    expect(find.bySemanticsLabel('Re-center'), findsOneWidget);
    final box = t.getSize(find.bySemanticsLabel('Re-center'));
    expect(box.height, greaterThanOrEqualTo(48));
    expect(box.width, greaterThanOrEqualTo(48));
  });

  testWidgets('recenter tap restores follow-me', (t) async {
    final container = ProviderContainer(
      overrides: [
        navigatingProvider.overrideWith((ref) => true),
        mapFollowModeProvider.overrideWith((ref) => FollowMode.none),
      ],
    );
    addTearDown(container.dispose);
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: Scaffold(body: Center(child: GuidanceRecenterPill())),
        ),
      ),
    );
    await t.tap(find.bySemanticsLabel('Re-center'));
    await t.pump();
    expect(container.read(mapFollowModeProvider), FollowMode.me);
  });

  testWidgets('drive stack report button opens stub sheet', (t) async {
    await t.pumpWidget(_fabsHarness(navigating: true));
    final report = find.bySemanticsLabel('Report');
    expect(report, findsOneWidget);
    // Enabled (no parked tooltip like the disabled drive-stack buttons).
    await t.tap(report);
    await t.pumpAndSettle();
    expect(find.byType(ReportSheet), findsOneWidget);
    expect(find.text('Crash'), findsOneWidget);
    expect(find.text('Hazard'), findsOneWidget);
    expect(find.text('Traffic'), findsOneWidget);
    // Every row keeps an explicit 48dp minimum hit box (ConstrainedBox
    // floor, not the ListTile default).
    for (final kind in ['Crash', 'Hazard', 'Traffic']) {
      final row = find.ancestor(
        of: find.text(kind),
        matching: find.byType(ListTile),
      );
      expect(row, findsOneWidget);
      final size = t.getSize(row);
      expect(size.height, greaterThanOrEqualTo(48));
    }

    await t.tap(find.text('Hazard'));
    await t.pump();
    expect(find.text('Report noted — coming soon'), findsOneWidget);
  });

  testWidgets('report button absent in explore mode', (t) async {
    await t.pumpWidget(_fabsHarness(navigating: false));
    expect(find.bySemanticsLabel('Report'), findsNothing);
    expect(find.bySemanticsLabel('Mute voice'), findsNothing);
  });
}
