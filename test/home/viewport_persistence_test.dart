import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:navora/app.dart';
import 'package:navora/features/home/places/viewport.dart';
import 'package:navora/features/home/providers/map_ui_providers.dart';
import 'package:navora/features/home/widgets/convoy_map.dart';

/// Mounts a Consumer and captures its WidgetRef for the ref-typed helpers.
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

const _viewport = MapViewport(
  center: LatLng(18.75, 74.05),
  zoom: 15.5,
);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('save then hydrate round-trips center + zoom into the providers',
      (t) async {
    await saveLastViewport(_viewport);

    final c = ProviderContainer();
    addTearDown(c.dispose);
    final ref = await _widgetRef(t, c);
    await loadLastViewport(ref);

    final restored = c.read(lastViewportProvider);
    expect(restored, isNotNull);
    expect(restored!.center.latitude, closeTo(18.75, 1e-9));
    expect(restored.center.longitude, closeTo(74.05, 1e-9));
    expect(restored.zoom, closeTo(15.5, 1e-9));
    // Search/category bias is hydrated from the same value.
    expect(c.read(mapViewportProvider)!.center.latitude, closeTo(18.75, 1e-9));
  });

  testWidgets('missing or corrupt prefs degrade to the defaults, never throw',
      (t) async {
    final c = ProviderContainer();
    addTearDown(c.dispose);
    final ref = await _widgetRef(t, c);

    // Missing key.
    await loadLastViewport(ref);
    expect(c.read(lastViewportProvider), isNull);

    // Corrupt JSON.
    SharedPreferences.setMockInitialValues({
      lastViewportPrefsKey: 'not json {',
    });
    await loadLastViewport(ref);
    expect(c.read(lastViewportProvider), isNull);

    // Corrupt payload (wrong types / out-of-range latitude).
    SharedPreferences.setMockInitialValues({
      lastViewportPrefsKey: '{"lat":"x","lng":73.9,"zoom":14}',
    });
    await loadLastViewport(ref);
    expect(c.read(lastViewportProvider), isNull);
    expect(t.takeException(), isNull);
  });

  test('decoded zoom is clamped into the usable camera range', () {
    final tooFar = decodeLastViewport(
      '{"lat":18.7,"lng":73.9,"zoom":99}',
    );
    expect(tooFar, isNotNull);
    expect(tooFar!.zoom, maxPersistedZoom);

    final tooClose = decodeLastViewport(
      '{"lat":18.7,"lng":73.9,"zoom":-4}',
    );
    expect(tooClose, isNotNull);
    expect(tooClose!.zoom, minPersistedZoom);

    // Out-of-range coordinates fall back instead of moving the camera to a
    // place MapLibre cannot render.
    expect(decodeLastViewport('{"lat":95,"lng":73.9,"zoom":14}'), isNull);
    expect(decodeLastViewport('{"lat":18.7,"lng":200,"zoom":14}'), isNull);
    expect(decodeLastViewport(null), isNull);
  });

  testWidgets('camera-idle saves are debounced and the last viewport wins',
      (t) async {
    final c = ProviderContainer();
    addTearDown(c.dispose);
    c.read(lastViewportSaverProvider).save(
          const MapViewport(center: LatLng(18.1, 73.1), zoom: 12),
        );
    c.read(lastViewportSaverProvider).save(
          const MapViewport(center: LatLng(18.2, 73.2), zoom: 13),
        );
    // Not written yet (debounce window).
    expect(c.read(lastViewportSaverProvider).hasPending, isTrue);

    await t.pump(const Duration(seconds: 1));
    await t.pumpAndSettle();
    final prefs = await SharedPreferences.getInstance();
    final decoded = decodeLastViewport(prefs.getString(lastViewportPrefsKey));
    expect(decoded, isNotNull);
    expect(decoded!.center.latitude, closeTo(18.2, 1e-9));
    expect(decoded.zoom, 13);
    expect(c.read(lastViewportSaverProvider).hasPending, isFalse);
  });

  testWidgets('map shell hydrates the last viewport on startup', (t) async {
    await saveLastViewport(_viewport);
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
    expect(container.read(lastViewportProvider), isNotNull);
    expect(
      container.read(lastViewportProvider)!.center.latitude,
      closeTo(18.75, 1e-9),
    );
    // Flush attribution popup timers so teardown is clean.
    await t.pump(const Duration(seconds: 6));
  });
}
