import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navora/features/home/map/map_tiles.dart';
import 'package:navora/features/home/providers/map_ui_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// W2-2: expanded keyless OpenFreeMap style catalogue (map.styles parity).
void main() {
  group('style catalogue', () {
    test('has the four keyless OpenFreeMap looks + satellite hybrid', () {
      expect(
        MapStyle.values,
        containsAll([
          MapStyle.standard,
          MapStyle.bright,
          MapStyle.positron,
          MapStyle.dark,
          MapStyle.satellite,
        ]),
      );
      expect(
        mapStyleUrls.keys,
        containsAll(MapStyle.values),
      );
    });

    test('every style URL is https, keyless and on OpenFreeMap', () {
      for (final style in MapStyle.values) {
        final url = mapStyleUrl(style);
        expect(url, startsWith('https://'));
        final uri = Uri.parse(url);
        expect(uri.host, 'tiles.openfreemap.org');
        final lower = url.toLowerCase();
        expect(lower.contains('key='), isFalse);
        expect(lower.contains('apikey'), isFalse);
        expect(lower.contains('api_key'), isFalse);
        expect(lower.contains('token'), isFalse);
        expect(lower.contains('access_token'), isFalse);
      }
    });

    test('liberty, bright, positron and dark use distinct style documents', () {
      final looks = {
        mapStyleUrl(MapStyle.standard),
        mapStyleUrl(MapStyle.bright),
        mapStyleUrl(MapStyle.positron),
        mapStyleUrl(MapStyle.dark),
      };
      expect(looks, hasLength(4));
      expect(
        looks,
        containsAll([
          'https://tiles.openfreemap.org/styles/liberty',
          'https://tiles.openfreemap.org/styles/bright',
          'https://tiles.openfreemap.org/styles/positron',
          'https://tiles.openfreemap.org/styles/dark',
        ]),
      );
    });

    test('satellite reuses the liberty vector base under the Esri overlay', () {
      expect(mapStyleUrl(MapStyle.satellite), mapStyleUrl(MapStyle.standard));
    });

    test('style ids persist with a documented fallback', () {
      expect(mapStyleForId('bright'), MapStyle.bright);
      expect(mapStyleForId('positron'), MapStyle.positron);
      expect(mapStyleForId('dark'), MapStyle.dark);
      expect(mapStyleForId('satellite'), MapStyle.satellite);
      expect(mapStyleForId('hologram'), MapStyle.standard);
      expect(mapStyleForId(null), MapStyle.standard);
      expect(mapStyleIdFor(MapStyle.positron), 'positron');
    });

    test('visible style cycler order is pinned (bright/positron in the cycle)',
        () {
      // The map-shell style button cycles MapStyle.values; bright/positron
      // must be reachable without any extra UI work.
      expect(MapStyle.values, [
        MapStyle.standard,
        MapStyle.bright,
        MapStyle.positron,
        MapStyle.dark,
        MapStyle.satellite,
      ]);
    });

    test('attribution credits OSM, OpenMapTiles and OpenFreeMap', () {
      expect(mapAttribution, contains('OpenStreetMap'));
      expect(mapAttribution, contains('OpenMapTiles'));
      expect(mapAttribution, contains('OpenFreeMap'));
    });
  });

  group('persisted style round-trip', () {
    late WidgetRef ref;

    Future<ProviderContainer> setUpContainer(
      WidgetTester t, {
      required Map<String, Object> initial,
    }) async {
      SharedPreferences.setMockInitialValues(initial);
      final container = ProviderContainer();
      addTearDown(container.dispose);
      WidgetRef? captured;
      await t.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: Consumer(
            builder: (context, widgetRef, _) {
              captured = widgetRef;
              return const SizedBox();
            },
          ),
        ),
      );
      ref = captured!;
      return container;
    }

    testWidgets('new styles persist and reload', (t) async {
      final container = await setUpContainer(t, initial: {});
      await saveMapStyle(ref, MapStyle.positron);
      ref.read(mapStyleProvider.notifier).state = MapStyle.standard;
      await loadMapStyle(ref);
      expect(container.read(mapStyleProvider), MapStyle.positron);
    });

    testWidgets('unknown stored style falls back to liberty (standard)',
        (t) async {
      final container = await setUpContainer(
        t,
        initial: {mapStyleKey: 'hologram'},
      );
      ref.read(mapStyleProvider.notifier).state = MapStyle.bright;
      await loadMapStyle(ref);
      expect(container.read(mapStyleProvider), MapStyle.standard);
    });
  });
}
