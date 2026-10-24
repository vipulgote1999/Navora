import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:navora/features/home/places/geocode_repository.dart';
import 'package:navora/features/home/places/photon_repository.dart';
import 'package:navora/features/home/places/places_repository.dart';
import 'package:navora/features/home/places/viewport.dart';
import 'package:navora/features/home/providers/map_ui_providers.dart';
import 'package:navora/features/home/widgets/maps_search_bar.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('searchBias (camera-centre source of truth)', () {
    test('visible camera wins over the GPS fix and the Pune default', () {
      final bias = searchBias(
        viewport: const MapViewport(
          center: LatLng(18.5, 73.9),
          zoom: 15,
        ),
        me: const LatLng(12.97, 77.59),
      );
      expect(bias.latitude, 18.5);
      expect(bias.longitude, 73.9);
      expect(bias, isNot(const LatLng(defaultMapCenterLat, defaultMapCenterLng)));
    });

    test('falls back to the GPS fix, then to the default centre', () {
      final fix = searchBias(me: const LatLng(12.97, 77.59));
      expect(fix.latitude, 12.97);
      expect(fix.longitude, 77.59);
      final fallback = searchBias();
      expect(fallback.latitude, defaultMapCenterLat);
      expect(fallback.longitude, defaultMapCenterLng);
    });
  });

  group('recordCameraViewport (ConvoyMap camera-idle seam)', () {
    testWidgets('writes centre + zoom, ignores an unset camera', (t) async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final ref = await _widgetRef(t, container);
      expect(container.read(mapViewportProvider), isNull);

      recordCameraViewport(
        ref,
        center: const LatLng(18.5, 73.9),
        zoom: 15,
      );
      final viewport = container.read(mapViewportProvider);
      expect(viewport, isNotNull);
      expect(viewport!.center.latitude, 18.5);
      expect(viewport.center.longitude, 73.9);
      expect(viewport.zoom, 15);

      // No camera yet: keep the last known viewport rather than clearing it.
      recordCameraViewport(ref, center: null, zoom: 12);
      expect(container.read(mapViewportProvider)!.zoom, 15);
    });
  });

  group('cache key includes 3dp viewport coordinates', () {
    test('SearchCache key is stable within 3dp and changes past 0.01 deg', () {
      expect(
        SearchCache.keyFor('wada', 18.5001, 73.9001),
        SearchCache.keyFor('wada', 18.5004, 73.9004),
      );
      expect(
        SearchCache.keyFor('wada', 18.5, 73.9),
        isNot(SearchCache.keyFor('wada', 18.52, 73.9)),
      );
    });

    test('an identical viewport reuses the suggestion cache (one HTTP hit)',
        () async {
      var calls = 0;
      final cache = SearchCache();
      Future<List<PlaceSearchResult>> run() => fetchSuggestions(
            places: PlacesRepository(),
            cache: cache,
            query: 'wada',
            lat: 18.5,
            lng: 73.9,
            client: MockClient((_) async {
              calls++;
              return http.Response(
                jsonEncode({
                  'features': [
                    {
                      'geometry': {
                        'coordinates': [73.9, 18.5]
                      },
                      'properties': {'name': 'Shaniwar Wada'},
                    }
                  ]
                }),
                200,
              );
            }),
          );
      expect(await run(), hasLength(1));
      expect(await run(), hasLength(1));
      expect(calls, 1);
    });
  });

  group('MapsSearchBar uses the visible camera for bias', () {
    testWidgets(
        'typing sends the camera centre to Photon/Nominatim, not Pune default',
        (t) async {
      final requests = <Uri>[];
      final client = MockClient((req) async {
        requests.add(req.url);
        if (req.url.host.contains('photon')) {
          return http.Response(jsonEncode({'features': []}), 200);
        }
        return http.Response(jsonEncode([]), 200);
      });
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            mapViewportProvider.overrideWith(
              (ref) => const MapViewport(
                center: LatLng(18.5, 73.9),
                zoom: 15,
              ),
            ),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: MapsSearchBar(
                onMenuTap: () {},
                places: PlacesRepository(),
                cache: SearchCache(),
                client: client,
              ),
            ),
          ),
        ),
      );
      await t.enterText(find.byType(TextField), 'wada');
      await t.pump(const Duration(milliseconds: 700));
      await t.pump();
      await t.pump();

      expect(requests, isNotEmpty);
      final photon = requests.firstWhere((u) => u.host.contains('photon'));
      expect(photon.queryParameters['q'], 'wada');
      expect(photon.queryParameters['lat'], '18.5');
      expect(photon.queryParameters['lon'], '73.9');
      expect(photon.queryParameters['lat'], isNot('$defaultMapCenterLat'));
      // Nominatim fallback carries the same viewport bias.
      final fallback = requests.where((u) => u.host.contains('nominatim'));
      if (fallback.isNotEmpty) {
        final viewbox = fallback.first.queryParameters['viewbox']!;
        expect(viewbox, contains('18.8'));
        expect(viewbox, contains('18.2'));
      }
    });
  });
}
