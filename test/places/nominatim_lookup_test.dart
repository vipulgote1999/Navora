import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:navora/features/home/places/nominatim_lookup.dart';
import 'package:navora/features/home/places/place_poi.dart';

const _poi = PlacePoi(
  name: 'Sharma Hotel',
  lat: 18.65,
  lng: 73.94,
  kind: 'Restaurant',
  osmType: 'N',
  osmId: 123456,
);

const _otherPoi = PlacePoi(
  name: 'Other Cafe',
  lat: 18.6,
  lng: 73.9,
  kind: 'Cafe',
  osmType: 'W',
  osmId: 99,
);

String _lookupBody({String name = 'Sharma Hotel'}) => jsonEncode([
      {
        'place_id': 1,
        'osm_type': 'node',
        'osm_id': 123456,
        'lat': '18.65',
        'lon': '73.94',
        'name': name,
        'display_name': 'Sharma Hotel, MG Road, Pune, India',
        'extratags': {'opening_hours': 'Mo-Su 10:00-23:00'},
      }
    ]);

void main() {
  group('NominatimLookup.fetchPlaceDetails', () {
    test('builds the probed /lookup URL with detail params and UA', () async {
      http.Request? seen;
      final lookup = NominatimLookup(
        client: MockClient((req) async {
          seen = req;
          return http.Response(_lookupBody(), 200);
        }),
      );
      final details = await lookup.fetchPlaceDetails(_poi);
      expect(details, isNotNull);
      expect(details!.openingHours, 'Mo-Su 10:00-23:00');
      expect(seen, isNotNull);
      expect(seen!.method, 'GET');
      expect(seen!.url.host, 'nominatim.openstreetmap.org');
      expect(seen!.url.path, '/lookup');
      final qp = seen!.url.queryParameters;
      expect(qp['osm_ids'], 'N123456');
      expect(qp['format'], 'jsonv2');
      expect(qp['extratags'], '1');
      expect(qp['addressdetails'], '1');
      expect(qp['namedetails'], '1');
      expect(seen!.headers['User-Agent'], contains('Navora/1.0'));
    });

    test('second tap on the same OSM id reuses the 10-min cache', () async {
      var calls = 0;
      final lookup = NominatimLookup(
        client: MockClient((_) async {
          calls++;
          return http.Response(_lookupBody(), 200);
        }),
      );
      final first = await lookup.fetchPlaceDetails(_poi);
      final second = await lookup.fetchPlaceDetails(_poi);
      expect(calls, 1, reason: 'on-demand per tap, cached by osm id');
      expect(second, same(first));
    });

    test('different OSM ids trigger separate lookups', () async {
      var calls = 0;
      final lookup = NominatimLookup(
        client: MockClient((req) async {
          calls++;
          return http.Response(
            _lookupBody(name: 'Place ${req.url.queryParameters['osm_ids']}'),
            200,
          );
        }),
      );
      await lookup.fetchPlaceDetails(_poi);
      await lookup.fetchPlaceDetails(_otherPoi);
      expect(calls, 2);
    });

    test('cache expires after the 10-min TTL', () async {
      var now = DateTime.fromMillisecondsSinceEpoch(1000);
      var calls = 0;
      final lookup = NominatimLookup(
        now: () => now,
        delay: (_) async {},
        client: MockClient((_) async {
          calls++;
          return http.Response(_lookupBody(), 200);
        }),
      );
      await lookup.fetchPlaceDetails(_poi);
      now = now.add(const Duration(minutes: 9));
      await lookup.fetchPlaceDetails(_poi);
      expect(calls, 1);
      now = now.add(const Duration(minutes: 2));
      await lookup.fetchPlaceDetails(_poi);
      expect(calls, 2);
    });

    test('network failure returns null and is not cached (retry re-hits)',
        () async {
      var calls = 0;
      final lookup = NominatimLookup(
        client: MockClient((_) async {
          calls++;
          return http.Response('rate limited', 500);
        }),
      );
      expect(await lookup.fetchPlaceDetails(_poi), isNull);
      expect(await lookup.fetchPlaceDetails(_poi), isNull);
      expect(calls, 2, reason: 'failures must not poison the cache');
    });

    test('thrown transport errors degrade to null', () async {
      final lookup = NominatimLookup(
        client: MockClient((_) async => throw StateError('offline')),
      );
      expect(await lookup.fetchPlaceDetails(_poi), isNull);
    });

    test('POI without an OSM element never hits the network', () async {
      var called = false;
      final lookup = NominatimLookup(
        client: MockClient((_) async {
          called = true;
          return http.Response(_lookupBody(), 200);
        }),
      );
      expect(
        await lookup.fetchPlaceDetails(
          PlacePoi.droppedPin(lat: 18.5, lng: 73.9),
        ),
        isNull,
      );
      expect(called, isFalse);
    });

    test('serialises requests to the 1 req/s Nominatim policy', () async {
      var now = DateTime.fromMillisecondsSinceEpoch(1000);
      final delays = <Duration>[];
      var calls = 0;
      final lookup = NominatimLookup(
        now: () => now,
        delay: (duration) async {
          delays.add(duration);
          now = now.add(duration);
        },
        client: MockClient((req) async {
          calls++;
          return http.Response(
            _lookupBody(name: 'Place ${req.url.queryParameters['osm_ids']}'),
            200,
          );
        }),
      );
      await lookup.fetchPlaceDetails(_poi);
      expect(delays, isEmpty);
      // 300 ms later a second (different) place is tapped: wait out the rest
      // of the 1.1 s window instead of bursting.
      now = now.add(const Duration(milliseconds: 300));
      await lookup.fetchPlaceDetails(_otherPoi);
      expect(calls, 2);
      expect(delays, hasLength(1));
      expect(delays.single, const Duration(milliseconds: 800));
    });
  });

  group('NominatimLookup.reverseLabel', () {
    test('builds the /reverse URL and returns a short label', () async {
      http.Request? seen;
      final lookup = NominatimLookup(
        client: MockClient((req) async {
          seen = req;
          return http.Response(
            jsonEncode({
              'name': 'MG Road',
              'display_name': 'MG Road, Shivajinagar, Pune, India',
            }),
            200,
          );
        }),
      );
      final label = await lookup.reverseLabel(18.5, 73.9);
      expect(label, 'MG Road');
      expect(seen!.url.path, '/reverse');
      expect(seen!.url.queryParameters['lat'], '18.5');
      expect(seen!.url.queryParameters['lon'], '73.9');
      expect(seen!.url.queryParameters['format'], 'jsonv2');
      expect(seen!.headers['User-Agent'], contains('Navora/1.0'));
    });

    test('falls back to the first two display-name segments', () async {
      final lookup = NominatimLookup(
        client: MockClient((_) async => http.Response(
              jsonEncode({
                'display_name': 'MG Road, Shivajinagar, Pune, India',
              }),
              200,
            )),
      );
      expect(await lookup.reverseLabel(18.5, 73.9), 'MG Road, Shivajinagar');
    });

    test('failure degrades to null (honest dropped-pin fallback)', () async {
      final lookup = NominatimLookup(
        client: MockClient((_) async => http.Response('boom', 500)),
      );
      expect(await lookup.reverseLabel(18.5, 73.9), isNull);
    });

    test('repeated reverse for the same 3dp point reuses the cache', () async {
      var calls = 0;
      final lookup = NominatimLookup(
        client: MockClient((_) async {
          calls++;
          return http.Response(
            jsonEncode({'display_name': 'MG Road, Pune, India'}),
            200,
          );
        }),
      );
      expect(await lookup.reverseLabel(18.5001, 73.9001), isNotNull);
      expect(await lookup.reverseLabel(18.5002, 73.9002), isNotNull);
      expect(calls, 1);
    });
  });

  group('shortReverseLabel', () {
    test('prefers the feature name, tolerates malformed payloads', () {
      expect(shortReverseLabel({'name': 'MG Road'}), 'MG Road');
      expect(shortReverseLabel({'display_name': 'A, B, C'}), 'A, B');
      expect(shortReverseLabel({}), isNull);
      expect(shortReverseLabel({'name': '   '}), isNull);
    });
  });
}
