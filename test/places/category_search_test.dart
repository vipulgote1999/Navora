import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:navora/features/home/places/category_taxonomy.dart';
import 'package:navora/features/home/places/photon_repository.dart';
import 'package:navora/features/home/places/place_poi.dart';
import 'package:navora/features/home/places/places_repository.dart';
import 'package:navora/features/home/places/viewport.dart';

const _fuel = Category(
  id: 'fuel',
  label: 'Fuel',
  group: 'fuel',
  icon: 'local_gas_station',
  color: '#F4511E',
  marks: [OsmTag('amenity', 'fuel')],
);

const _restaurant = Category(
  id: 'restaurant',
  label: 'Restaurants',
  group: 'eat',
  icon: 'restaurant',
  color: '#E53935',
  marks: [OsmTag('amenity', 'restaurant')],
);

Map<String, dynamic> feature(String name, double lat, double lng) => {
      'geometry': {
        'coordinates': [lng, lat]
      },
      'properties': {'name': name, 'city': 'Pune', 'country': 'India'},
    };

String photonBody(List<Map<String, dynamic>> features) =>
    jsonEncode({'features': features});

Category categoryWithTags(String id, List<OsmTag> marks) => Category(
      id: id,
      label: id,
      group: 'g',
      icon: 'place',
      color: '#E53935',
      marks: marks,
    );

void main() {
  group('PhotonRepository.searchCategory', () {
    test('builds the probed Photon category URL', () async {
      http.Request? seen;
      String? ua;
      final results = await PhotonRepository().searchCategory(
        category: _fuel,
        bias: const LatLng(18.5, 73.9),
        zoom: 15,
        client: MockClient((req) async {
          seen = req;
          ua = req.headers['User-Agent'];
          return http.Response(
            photonBody([feature('HP Petrol Pump', 18.501, 73.901)]),
            200,
          );
        }),
      );
      expect(seen, isNotNull);
      expect(seen!.method, 'GET');
      expect(seen!.url.host, 'photon.komoot.io');
      expect(seen!.url.path, '/api');
      final qp = seen!.url.queryParameters;
      // PROBED: q must be non-empty or Photon returns 400.
      expect(qp['q'], 'Fuel');
      expect(qp['q'], isNotEmpty);
      expect(qp['osm_tag'], 'amenity:fuel');
      expect(qp['lat'], '18.5');
      expect(qp['lon'], '73.9');
      expect(qp['location_bias_scale'], '0.8');
      expect(int.parse(qp['limit']!), lessThanOrEqualTo(50));
      expect(ua, contains('Navora/1.0'));
      // Server-side narrowing to the viewport (q stays non-empty; PROBED:
      // bbox-only/empty-q is a 400). Client-side filter/sort still applies.
      final box = viewportBoxFor(center: const LatLng(18.5, 73.9), zoom: 15);
      expect(
        qp['bbox'],
        '${box.west},${box.south},${box.east},${box.north}',
      );

      expect(results, hasLength(1));
      final poi = results.single;
      expect(poi.name, 'HP Petrol Pump');
      expect(poi.lat, closeTo(18.501, 1e-6));
      expect(poi.lng, closeTo(73.901, 1e-6));
      expect(poi.kind, 'Fuel');
      expect(poi.categoryId, 'fuel');
      expect(poi.icon, 'local_gas_station');
      expect(poi.color, '#F4511E');
    });

    test('drops results outside the viewport box, sorts by distance', () async {
      final results = await PhotonRepository().searchCategory(
        category: _restaurant,
        bias: const LatLng(18.5, 73.9),
        zoom: 15,
        client: MockClient((_) async => http.Response(
              photonBody([
                // Far-but-inside: ~0.6 km away.
                feature('Far Diner', 18.505, 73.905),
                // Outside the z15 viewport box.
                feature('Outside Diner', 18.70, 73.90),
                // Nearest.
                feature('Near Diner', 18.5001, 73.9001),
              ]),
              200,
            )),
      );
      // Photon is not distance-sorted; the client fixes both ordering and
      // the viewport filter.
      expect(results.map((p) => p.name).toList(),
          ['Near Diner', 'Far Diner']);
      const distance = Distance();
      final d0 = distance.as(
          LengthUnit.Meter,
          const LatLng(18.5, 73.9),
          LatLng(results[0].lat, results[0].lng));
      final d1 = distance.as(
          LengthUnit.Meter,
          const LatLng(18.5, 73.9),
          LatLng(results[1].lat, results[1].lng));
      expect(d0, lessThanOrEqualTo(d1));
    });

    test('empty, error and malformed responses degrade to []', () async {
      final repo = PhotonRepository();
      final empty = await repo.searchCategory(
        category: _fuel,
        bias: const LatLng(18.5, 73.9),
        zoom: 15,
        client: MockClient((_) async => http.Response(photonBody([]), 200)),
      );
      expect(empty, isEmpty);
      final error = await repo.searchCategory(
        category: _fuel,
        bias: const LatLng(18.5, 73.9),
        zoom: 15,
        client: MockClient((_) async => http.Response('boom', 500)),
      );
      expect(error, isEmpty);
      final malformed = await repo.searchCategory(
        category: _fuel,
        bias: const LatLng(18.5, 73.9),
        zoom: 15,
        client: MockClient((_) async => http.Response('not json', 200)),
      );
      expect(malformed, isEmpty);
      final thrower = await repo.searchCategory(
        category: _fuel,
        bias: const LatLng(18.5, 73.9),
        zoom: 15,
        client: MockClient((_) async => throw StateError('offline')),
      );
      expect(thrower, isEmpty);

      // Empty/failure must never wipe pins that are already shown.
      const previous = PlacePoi(name: 'Old', lat: 18.5, lng: 73.9, kind: 'Fuel');
      expect(
        nextPoiPins(previous: const [previous], fetched: empty, replace: false),
        const [previous],
      );
      expect(
        nextPoiPins(previous: const [previous], fetched: empty, replace: true),
        isEmpty,
      );
    });

    test('empty label short-circuits without HTTP', () async {
      var called = false;
      final results = await PhotonRepository().searchCategory(
        category: const Category(
          id: 'blank',
          label: ' ',
          group: 'g',
          icon: 'place',
          color: '#E53935',
          marks: [OsmTag('amenity', 'x')],
        ),
        bias: const LatLng(18.5, 73.9),
        zoom: 15,
        client: MockClient((_) async {
          called = true;
          return http.Response(photonBody([]), 200);
        }),
      );
      expect(results, isEmpty);
      expect(called, isFalse);
    });

    test('falls back to secondary tags when the primary tag is empty',
        () async {
      final tags = <String?>[];
      const bank = Category(
        id: 'bank',
        label: 'Banks',
        group: 'bank',
        icon: 'account_balance',
        color: '#6D4C41',
        marks: [OsmTag('amenity', 'bank'), OsmTag('amenity', 'bureau_de_change')],
      );
      final results = await PhotonRepository().searchCategory(
        category: bank,
        bias: const LatLng(18.5, 73.9),
        zoom: 15,
        client: MockClient((req) async {
          tags.add(req.url.queryParameters['osm_tag']);
          if (tags.length == 1) return http.Response(photonBody([]), 200);
          return http.Response(
              photonBody([feature('Money Changer', 18.5005, 73.9005)]), 200);
        }),
      );
      expect(tags, ['amenity:bank', 'amenity:bureau_de_change']);
      expect(results, hasLength(1));
      expect(results.single.name, 'Money Changer');
    });

    test('secondary fallback can be disabled to bound request count',
        () async {
      var calls = 0;
      const bank = Category(
        id: 'bank',
        label: 'Banks',
        group: 'bank',
        icon: 'account_balance',
        color: '#6D4C41',
        marks: [OsmTag('amenity', 'bank'), OsmTag('amenity', 'bureau_de_change')],
      );
      await PhotonRepository().searchCategory(
        category: bank,
        bias: const LatLng(18.5, 73.9),
        zoom: 15,
        trySecondaryTags: false,
        client: MockClient((_) async {
          calls++;
          return http.Response(photonBody([]), 200);
        }),
      );
      expect(calls, 1);
    });

    test('cache serves identical category + viewport, misses after 0.01 deg',
        () async {
      final cache = CategorySearchCache();
      var calls = 0;
      Future<List<PlacePoi>> run(LatLng bias, {Category? category}) =>
          PhotonRepository().searchCategory(
            category: category ?? _fuel,
            bias: bias,
            zoom: 15,
            cache: cache,
            client: MockClient((_) async {
              calls++;
              return http.Response(
                  photonBody([feature('Pump', 18.5002, 73.9002)]), 200);
            }),
          );
      await run(const LatLng(18.5, 73.9));
      expect(calls, 1);
      await run(const LatLng(18.5, 73.9));
      expect(calls, 1, reason: 'identical viewport must reuse the cache');
      await run(const LatLng(18.52, 73.9));
      expect(calls, 2, reason: 'a >0.01 deg camera move must miss the cache');
      await run(const LatLng(18.52, 73.9), category: _restaurant);
      expect(calls, 3, reason: 'a different category must miss the cache');
      // Failure is never cached: an empty response must re-hit the network.
      final failing = CategorySearchCache();
      var failingCalls = 0;
      Future<List<PlacePoi>> fail() => PhotonRepository().searchCategory(
            category: _fuel,
            bias: const LatLng(18.5, 73.9),
            zoom: 15,
            cache: failing,
            client: MockClient((_) async {
              failingCalls++;
              return http.Response(photonBody([]), 200);
            }),
          );
      expect(await fail(), isEmpty);
      expect(await fail(), isEmpty);
      expect(failingCalls, 2);
    });
  });

  group('PlacesRepository.searchCategoryGroup', () {
    const fuelGroup = CategoryGroup(
      id: 'fuel',
      label: 'Fuel',
      icon: 'local_gas_station',
      color: '#F4511E',
      featured: true,
    );

    test('no Overpass request is made by default', () async {
      final hosts = <String>[];
      final results = await PlacesRepository().searchCategoryGroup(
        group: fuelGroup,
        categories: const [_fuel],
        bias: const LatLng(18.5, 73.9),
        zoom: 15,
        client: MockClient((req) async {
          hosts.add(req.url.host);
          return http.Response(photonBody([]), 200);
        }),
      );
      expect(results, isEmpty);
      // Photon first, then the throttled structured Nominatim fallback.
      expect(hosts.first, 'photon.komoot.io');
      expect(hosts.where((h) => h.contains('overpass')), isEmpty);
      expect(hosts.where((h) => h.contains('nominatim')).length,
          lessThanOrEqualTo(1));
      // Overpass is unreliable on this host: fallback stays off unless the
      // build explicitly opts in.
      expect(PlacesRepository.overpassCategoryFallbackEnabled, isFalse);
      expect(PlacesRepository.categoryFallbackTimeout.inSeconds,
          lessThanOrEqualTo(6));
    });

    test('flag-gated Overpass fallback enriches results with the category',
        () async {
      final hosts = <String>[];
      final results = await PlacesRepository().searchCategoryGroup(
        group: fuelGroup,
        categories: const [_fuel],
        bias: const LatLng(18.5, 73.9),
        zoom: 15,
        allowOverpassFallback: true,
        client: MockClient((req) async {
          hosts.add(req.url.host);
          if (req.url.host.contains('photon')) {
            return http.Response(photonBody([]), 200);
          }
          return http.Response(
            jsonEncode({
              'elements': [
                {
                  'type': 'node',
                  'lat': 18.5,
                  'lon': 73.9,
                  'tags': {'name': 'Fallback Fuel', 'amenity': 'fuel'},
                }
              ]
            }),
            200,
          );
        }),
      );
      expect(hosts.first, 'photon.komoot.io');
      expect(hosts, contains('overpass-api.de'));
      expect(results, hasLength(1));
      expect(results.single.name, 'Fallback Fuel');
      expect(results.single.categoryId, 'fuel');
      expect(results.single.icon, 'local_gas_station');
    });

    test('bounded fan-out across a group: max 4 Photon requests', () async {
      final categories = List.generate(
        7,
        (i) => categoryWithTags('cat$i', [OsmTag('amenity', 'cat$i')]),
      );
      var photonCalls = 0;
      final results = await PlacesRepository().searchCategoryGroup(
        group: const CategoryGroup(
          id: 'g',
          label: 'Group',
          icon: 'place',
          color: '#E53935',
        ),
        categories: categories,
        bias: const LatLng(18.5, 73.9),
        zoom: 15,
        client: MockClient((_) async {
          photonCalls++;
          return http.Response(
            photonBody([feature('Result $photonCalls', 18.5001, 73.9001)]),
            200,
          );
        }),
      );
      expect(photonCalls, lessThanOrEqualTo(4));
      expect(results, hasLength(photonCalls));
    });

    test('merges, dedupes, sorts by distance and caps at 60 pins', () async {
      final categories = [
        categoryWithTags('a', const [OsmTag('amenity', 'a')]),
        categoryWithTags('b', const [OsmTag('amenity', 'b')]),
      ];
      var calls = 0;
      final results = await PlacesRepository().searchCategoryGroup(
        group: const CategoryGroup(
          id: 'g',
          label: 'Group',
          icon: 'place',
          color: '#E53935',
        ),
        categories: categories,
        bias: const LatLng(18.5, 73.9),
        zoom: 15,
        client: MockClient((_) async {
          calls++;
          // Two categories return an identical place (dedupe) plus 50
          // more each, so the 60 cap and the distance sort are exercised.
          final features = <Map<String, dynamic>>[
            feature('Shared Place', 18.5001, 73.9001),
            for (var i = 0; i < 50; i++)
              feature('Place $calls-$i', 18.5 + i * 0.00004, 73.9),
          ];
          return http.Response(photonBody(features), 200);
        }),
      );
      expect(results, hasLength(60));
      expect(results.where((p) => p.name == 'Shared Place'), hasLength(1));
      const distance = Distance();
      double d(PlacePoi p) => distance.as(
          LengthUnit.Meter, const LatLng(18.5, 73.9), LatLng(p.lat, p.lng));
      for (var i = 1; i < results.length; i++) {
        expect(d(results[i - 1]), lessThanOrEqualTo(d(results[i])),
            reason: 'merged pins must be distance-sorted');
      }
    });

    test('structured Nominatim fallback finds local pins when Photon cannot',
        () async {
      final hosts = <String>[];
      final uris = <Uri>[];
      String? ua;
      final results = await PlacesRepository().searchCategoryGroup(
        group: fuelGroup,
        categories: const [_fuel],
        bias: const LatLng(18.5, 73.9),
        zoom: 15,
        client: MockClient((req) async {
          hosts.add(req.url.host);
          uris.add(req.url);
          if (req.url.host.contains('photon')) {
            return http.Response(photonBody([]), 200);
          }
          ua = req.headers['User-Agent'];
          return http.Response(
            jsonEncode([
              {
                'lat': '18.501',
                'lon': '73.901',
                'name': 'Local Fuel',
                'display_name': 'Local Fuel, Pune, India',
              },
              {
                // Outside the viewport: must be dropped client-side.
                'lat': '18.70',
                'lon': '73.90',
                'name': 'Outside Fuel',
                'display_name': 'Outside Fuel, Pune, India',
              },
            ]),
            200,
          );
        }),
      );
      expect(hosts, ['photon.komoot.io', 'nominatim.openstreetmap.org']);
      final structured = uris.last;
      expect(structured.path, '/search');
      expect(structured.queryParameters['amenity'], 'fuel');
      expect(structured.queryParameters['bounded'], '1');
      expect(structured.queryParameters['format'], 'jsonv2');
      expect(structured.queryParameters['viewbox'], contains('73.9'));
      expect(ua, contains('Navora/1.0'));
      expect(results, hasLength(1));
      expect(results.single.name, 'Local Fuel');
      expect(results.single.categoryId, 'fuel');
      expect(results.single.icon, 'local_gas_station');
      expect(results.single.color, '#F4511E');
    });

    test('structured fallback is skipped when Photon already has results',
        () async {
      final hosts = <String>[];
      final results = await PlacesRepository().searchCategoryGroup(
        group: fuelGroup,
        categories: const [_fuel],
        bias: const LatLng(18.5, 73.9),
        zoom: 15,
        client: MockClient((req) async {
          hosts.add(req.url.host);
          return http.Response(
            photonBody([feature('Photon Pump', 18.5005, 73.9005)]),
            200,
          );
        }),
      );
      expect(hosts, ['photon.komoot.io']);
      expect(results, hasLength(1));
      expect(results.single.name, 'Photon Pump');
    });

    test('Nominatim fallback honours its 1 req/s policy (throttled)',
        () async {
      var now = DateTime.fromMillisecondsSinceEpoch(1000);
      var nominatimCalls = 0;
      final repo = PlacesRepository(now: () => now);
      Future<List<PlacePoi>> run(double lat) => repo.searchCategoryGroup(
            group: fuelGroup,
            categories: const [_fuel],
            bias: LatLng(lat, 73.9),
            zoom: 15,
            client: MockClient((req) async {
              if (req.url.host.contains('photon')) {
                return http.Response(photonBody([]), 200);
              }
              nominatimCalls++;
              return http.Response(
                jsonEncode([
                  {'lat': '$lat', 'lon': '73.9', 'name': 'Pump $lat'}
                ]),
                200,
              );
            }),
          );
      expect(await run(18.50), hasLength(1));
      expect(nominatimCalls, 1);
      // Different viewport (no cache hit) but within 1.1 s: skipped, not
      // queued, so the absolute 1 req/s policy holds.
      expect(await run(18.53), isEmpty);
      expect(nominatimCalls, 1);
      now = now.add(PlacesRepository.nominatimCategoryMinInterval);
      expect(await run(18.56), hasLength(1));
      expect(nominatimCalls, 2);
    });

    test('structured fallback is cached by category + viewport', () async {
      final cache = CategorySearchCache();
      var nominatimCalls = 0;
      Future<List<PlacePoi>> run() => PlacesRepository().searchCategoryGroup(
            group: fuelGroup,
            categories: const [_fuel],
            bias: const LatLng(18.5, 73.9),
            zoom: 15,
            cache: cache,
            client: MockClient((req) async {
              if (req.url.host.contains('photon')) {
                return http.Response(photonBody([]), 200);
              }
              nominatimCalls++;
              return http.Response(
                jsonEncode([
                  {'lat': '18.501', 'lon': '73.901', 'name': 'Cached Fuel'}
                ]),
                200,
              );
            }),
          );
      expect(await run(), hasLength(1));
      expect(await run(), hasLength(1));
      expect(nominatimCalls, 1, reason: 'same category + viewport must cache');
    });

    test('both sources failing still degrades to [] (never throws)', () async {
      final results = await PlacesRepository().searchCategoryGroup(
        group: fuelGroup,
        categories: const [_fuel],
        bias: const LatLng(18.5, 73.9),
        zoom: 15,
        client: MockClient((_) async => http.Response('boom', 500)),
      );
      expect(results, isEmpty);
    });

    test('parseNominatimCategoryPois tolerates malformed rows', () {
      final pois = parseNominatimCategoryPois(
        [
          {'lat': '18.5', 'lon': '73.9', 'name': 'Named'},
          {
            'lat': '18.51',
            'lon': '73.91',
            'display_name': 'Display Named, Pune, India'
          },
          {'lat': '18.52', 'lon': '73.92'},
          {'lat': 'bad', 'lon': '73.9', 'name': 'Bad'},
          'nope',
        ],
        category: _fuel,
      );
      expect(pois.map((p) => p.name), ['Named', 'Display Named']);
      expect(pois.every((p) => p.categoryId == 'fuel'), isTrue);
      expect(parseNominatimCategoryPois({}, category: _fuel), isEmpty);
      expect(parseNominatimCategoryPois(null, category: _fuel), isEmpty);
    });

    test('overpass query builder is honest about tag + viewport', () {
      final query = PlacesRepository.categoryOverpassQuery(
        _fuel,
        const ViewportBox(south: 18.48, west: 73.88, north: 18.52, east: 73.92),
      );
      expect(query, contains('amenity'));
      expect(query, contains('fuel'));
      expect(query, contains('18.48'));
      expect(query, contains('18.52'));
      expect(query, contains('73.88'));
      expect(query, contains('73.92'));
    });
  });
}
