import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navora/features/home/map/map_tiles.dart';
import 'package:navora/features/home/providers/map_ui_providers.dart';
import 'package:navora/features/home/widgets/convoy_map.dart';
import 'package:navora/features/home/widgets/map_fabs.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Mounts a [Consumer] on [container] and captures its [WidgetRef],
/// so the `WidgetRef`-typed helpers can be exercised in tests.
Future<WidgetRef> _widgetRef(WidgetTester t, ProviderContainer c) async {
  WidgetRef? captured;
  await t.pumpWidget(
    UncontrolledProviderScope(
      container: c,
      child: Consumer(
        builder: (context, ref, _) {
          captured = ref;
          return const SizedBox();
        },
      ),
    ),
  );
  return captured!;
}

void main() {
  testWidgets('map style persists round-trip via prefs', (t) async {
    SharedPreferences.setMockInitialValues({});
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final ref = await _widgetRef(t, container);
    ref.read(mapStyleProvider.notifier).state = MapStyle.satellite;
    await saveMapStyle(ref, MapStyle.satellite);
    ref.read(mapStyleProvider.notifier).state = MapStyle.standard;
    await loadMapStyle(ref);
    expect(container.read(mapStyleProvider), MapStyle.satellite);
  });

  testWidgets('map style load defaults to standard when prefs empty',
      (t) async {
    SharedPreferences.setMockInitialValues({});
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final ref = await _widgetRef(t, container);
    await loadMapStyle(ref);
    expect(container.read(mapStyleProvider), MapStyle.standard);
  });

  testWidgets('map style load recovers unknown stored value as standard',
      (t) async {
    SharedPreferences.setMockInitialValues({mapStyleKey: 'hologram'});
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final ref = await _widgetRef(t, container);
    await loadMapStyle(ref);
    expect(container.read(mapStyleProvider), MapStyle.standard);
  });

  testWidgets('map renders attribution + placeholder pin in test mode',
      (t) async {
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
    expect(find.bySemanticsLabel('Trip destination'), findsOneWidget);
    expect(find.bySemanticsLabel('My location'), findsOneWidget);
  });

}
