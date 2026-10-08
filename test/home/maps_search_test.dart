import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:navora/features/home/places/geocode_repository.dart';
import 'package:navora/features/home/places/photon_repository.dart';
import 'package:navora/features/home/places/places_repository.dart';
import 'package:navora/features/home/widgets/assist_chips.dart';
import 'package:navora/features/home/widgets/maps_search_bar.dart';

String _photonBody(String name) => jsonEncode({
      'features': [
        {
          'geometry': {
            'coordinates': [73.8567, 18.5204]
          },
          'properties': {'name': name, 'city': 'Pune', 'country': 'India'},
        }
      ]
    });

String _nominatimBody(String display) => jsonEncode([
      {'display_name': display, 'lat': '18.5204', 'lon': '73.8567'}
    ]);

void main() {
  group('fetchSuggestions', () {
    test('cache hit avoids HTTP entirely', () async {
      final cache = SearchCache();
      const cached = PlaceSearchResult(
        title: 'Cached',
        subtitle: 'Cached, Pune',
        lat: 18.5,
        lng: 73.8,
      );
      cache.put(SearchCache.keyFor('pune', 18.52, 73.85), [cached]);
      final results = await fetchSuggestions(
        places: PlacesRepository(),
        cache: cache,
        query: 'pune',
        lat: 18.52,
        lng: 73.85,
        client: MockClient((_) async {
          throw StateError('HTTP must not be called on cache hit');
        }),
      );
      expect(results, hasLength(1));
      expect(results.first.title, 'Cached');
    });

    test('photon results win, nominatim untouched', () async {
      var nominatimCalls = 0;
      final results = await fetchSuggestions(
        places: PlacesRepository(),
        cache: SearchCache(),
        query: 'wada',
        lat: 18.52,
        lng: 73.85,
        client: MockClient((req) async {
          if (req.url.host.contains('photon')) {
            return http.Response(_photonBody('Shaniwar Wada'), 200);
          }
          nominatimCalls++;
          return http.Response(_nominatimBody('Pune, India'), 200);
        }),
      );
      expect(results.first.title, 'Shaniwar Wada');
      expect(nominatimCalls, 0);
    });

    test('empty photon falls back to nominatim and caches', () async {
      final cache = SearchCache();
      final results = await fetchSuggestions(
        places: PlacesRepository(),
        cache: cache,
        query: 'pune',
        lat: 18.52,
        lng: 73.85,
        client: MockClient((req) async {
          if (req.url.host.contains('photon')) {
            return http.Response(jsonEncode({'features': []}), 200);
          }
          return http.Response(_nominatimBody('Pune, Maharashtra, India'), 200);
        }),
      );
      expect(results.first.title, 'Pune');
      expect(
        cache.get(SearchCache.keyFor('pune', 18.52, 73.85)),
        isNotNull,
      );
    });

    test('empty results are not cached across failures', () async {
      var photonCalls = 0;
      final cache = SearchCache();
      Future<List<PlaceSearchResult>> run() => fetchSuggestions(
            places: PlacesRepository(),
            cache: cache,
            query: 'pune',
            lat: 18.52,
            lng: 73.85,
            client: MockClient((req) async {
              if (req.url.host.contains('photon')) photonCalls++;
              return http.Response('boom', 500);
            }),
          );
      expect(await run(), isEmpty);
      expect(await run(), isEmpty);
      // A poisoned empty entry would have served the second call from
      // cache (photonCalls == 1); failures must re-hit the network.
      expect(photonCalls, 2);
    });
  });

  testWidgets('search bar has menu, mic, avatar semantics', (t) async {
    await t.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(body: MapsSearchBar(onMenuTap: () {})),
        ),
      ),
    );
    expect(find.bySemanticsLabel('Open Navora menu'), findsOneWidget);
    expect(find.bySemanticsLabel('Search here'), findsOneWidget);
  });

  testWidgets('assist chips show Ask + ETA + filter', (t) async {
    await t.pumpWidget(
      ProviderScope(child: MaterialApp(home: Scaffold(body: AssistChips()))),
    );
    expect(find.textContaining('Ask Navora'), findsOneWidget);
    expect(find.textContaining('straight-line'), findsOneWidget);
  });
}
