import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:navora/app.dart';
import 'package:navora/features/home/providers/map_ui_providers.dart';
import 'package:navora/features/home/widgets/convoy_map.dart';
import 'package:navora/features/navigation/ruler.dart';

void main() {
  group('ruler providers', () {
    test('toggle enables/disables and disabling clears the points', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      expect(container.read(rulerModeProvider), isFalse);

      setRulerMode(container.read, true);
      expect(container.read(rulerModeProvider), isTrue);
      rulerMapTap(container.read, const LatLng(18.65, 73.94));

      setRulerMode(container.read, false);
      expect(container.read(rulerModeProvider), isFalse);
      expect(container.read(rulerPointsProvider), isEmpty);
    });

    test('map taps set A then B, a third tap starts a new measurement', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      // Taps outside ruler mode are ignored.
      rulerMapTap(container.read, const LatLng(0, 0));
      expect(container.read(rulerPointsProvider), isEmpty);

      setRulerMode(container.read, true);
      rulerMapTap(container.read, const LatLng(18.60, 73.90));
      expect(container.read(rulerPointsProvider), hasLength(1));

      rulerMapTap(container.read, const LatLng(18.70, 74.00));
      expect(container.read(rulerPointsProvider), hasLength(2));
      final measurement =
          RulerMeasurement.fromPoints(container.read(rulerPointsProvider))!;
      expect(measurement.distanceM, greaterThan(0));
      expect(measurement.label, formatRulerDistance(measurement.distanceM));

      // Third tap starts over at the new point (OM ruler behaviour).
      rulerMapTap(container.read, const LatLng(18.80, 74.10));
      expect(container.read(rulerPointsProvider), hasLength(1));
      expect(container.read(rulerPointsProvider).single.latitude, 18.80);
    });

    test('clear removes the points but keeps the mode', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      setRulerMode(container.read, true);
      rulerMapTap(container.read, const LatLng(18.6, 73.9));
      rulerMapTap(container.read, const LatLng(18.7, 74.0));

      clearRuler(container.read);
      expect(container.read(rulerPointsProvider), isEmpty);
      expect(container.read(rulerModeProvider), isTrue);
    });

    test('taps without ruler mode change nothing', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      rulerMapTap(container.read, const LatLng(18.6, 73.9));
      expect(container.read(rulerPointsProvider), isEmpty);
      expect(container.read(rulerModeProvider), isFalse);
    });
  });

  testWidgets('drawer entry enables measure mode; map taps, Clear and Done '
      'work from the map shell', (t) async {
    await t.pumpWidget(
      ProviderScope(
        overrides: [mapNativeProvider.overrideWith((ref) => false)],
        child: const NavoraApp(),
      ),
    );
    await t.pump();
    final container = ProviderScope.containerOf(
      t.element(find.byType(ConvoyMap)),
    );
    expect(container.read(rulerModeProvider), isFalse);

    // Drawer entry (48 dp, no chrome redesign).
    await t.tap(find.bySemanticsLabel('Open Navora menu'));
    await t.pumpAndSettle();
    final entry = find.bySemanticsLabel('Measure distance');
    expect(entry, findsOneWidget);
    await t.ensureVisible(find.text('Measure distance'));
    final entrySize = t.getSize(entry);
    expect(entrySize.height, greaterThanOrEqualTo(48));
    await t.tap(find.text('Measure distance'));
    await t.pumpAndSettle();
    expect(container.read(rulerModeProvider), isTrue);
    expect(find.text('Tap two points to measure'), findsOneWidget);

    // Two map taps set A then B and show the distance label.
    await t.tap(find.bySemanticsLabel('Trip destination'));
    await t.pump();
    expect(container.read(rulerPointsProvider), hasLength(1));
    expect(find.text('Tap two points to measure'), findsOneWidget);
    await t.tap(find.bySemanticsLabel('Trip destination'));
    await t.pump();
    expect(container.read(rulerPointsProvider), hasLength(2));
    expect(find.bySemanticsLabel('Clear measurement'), findsOneWidget);

    // Clear keeps the mode, removes points.
    await t.tap(find.bySemanticsLabel('Clear measurement'));
    await t.pumpAndSettle();
    expect(container.read(rulerPointsProvider), isEmpty);
    expect(find.text('Tap two points to measure'), findsOneWidget);

    // Done leaves measure mode.
    await t.tap(find.text('Done'));
    await t.pumpAndSettle();
    expect(container.read(rulerModeProvider), isFalse);
    expect(find.text('Tap two points to measure'), findsNothing);

    // Flush attribution popup timers so teardown is clean.
    await t.pump(const Duration(seconds: 6));
  });
}
