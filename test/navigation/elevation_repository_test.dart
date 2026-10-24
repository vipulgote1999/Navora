import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:navora/features/navigation/elevation_repository.dart';

/// Fake lookup: counts calls, records the sampled points, returns rising
/// elevations by default. Tests never hit the network.
class _FakeLookup implements ElevationLookup {
  int calls = 0;
  List<LatLng> lastPoints = const [];
  Object? error;
  List<double?>? response;

  @override
  Future<List<double?>> elevationsFor(List<LatLng> points) async {
    calls += 1;
    lastPoints = List<LatLng>.of(points);
    if (error != null) throw error!;
    return response ?? [for (var i = 0; i < points.length; i++) 500.0 + i];
  }
}

List<LatLng> _route(int count) => [
      for (var i = 0; i < count; i++)
        LatLng(18.5 + i * 0.0005, 73.9 + i * 0.0005),
    ];

void main() {
  group('ElevationRepository', () {
    test('samples the polyline to <=100 points in ONE lookup call', () async {
      final lookup = _FakeLookup();
      final repo = ElevationRepository(lookup: lookup);
      final points = _route(250);

      final profile = await repo.profileForRoute(points: points);

      expect(lookup.calls, 1);
      expect(lookup.lastPoints.length, lessThanOrEqualTo(100));
      expect(lookup.lastPoints.length, greaterThan(2));
      expect(lookup.lastPoints.first, points.first);
      expect(lookup.lastPoints.last, points.last);
      expect(profile, isNotNull);
      expect(profile!.samples.length, lookup.lastPoints.length);
      expect(profile.ascentM, greaterThan(0));
    });

    test('caches a profile for the same route signature (no refetch)', () async {
      final lookup = _FakeLookup();
      final repo = ElevationRepository(lookup: lookup);
      final points = _route(50);

      final first = await repo.profileForRoute(points: points);
      final second = await repo.profileForRoute(points: points);

      expect(lookup.calls, 1);
      expect(second, same(first));
    });

    test('a different route signature fetches again', () async {
      final lookup = _FakeLookup();
      final repo = ElevationRepository(lookup: lookup);
      await repo.profileForRoute(points: _route(20));
      await repo.profileForRoute(points: _route(21));
      expect(lookup.calls, 2);
    });

    test('concurrent calls for one signature share a single request', () async {
      final lookup = _FakeLookup();
      final repo = ElevationRepository(lookup: lookup);
      final points = _route(30);
      final results = await Future.wait([
        repo.profileForRoute(points: points),
        repo.profileForRoute(points: points),
      ]);
      expect(lookup.calls, 1);
      expect(results[0], same(results[1]));
    });

    test('cache expires after 10 minutes (injectable clock)', () async {
      var now = DateTime(2026, 1, 1, 12);
      final lookup = _FakeLookup();
      final repo = ElevationRepository(
        lookup: lookup,
        clock: () => now,
      );
      final points = _route(20);
      await repo.profileForRoute(points: points);
      now = now.add(const Duration(minutes: 9, seconds: 59));
      await repo.profileForRoute(points: points);
      expect(lookup.calls, 1);
      now = now.add(const Duration(minutes: 10));
      await repo.profileForRoute(points: points);
      expect(lookup.calls, 2);
    });

    test('failure degrades to null and is cached (quota honesty)', () async {
      final lookup = _FakeLookup()..error = Exception('offline');
      final repo = ElevationRepository(lookup: lookup);
      final points = _route(20);

      expect(await repo.profileForRoute(points: points), isNull);
      expect(await repo.profileForRoute(points: points), isNull);
      // The failed lookup is cached, so a quota-limited free API is not
      // hammered by every sheet rebuild.
      expect(lookup.calls, 1);
    });

    test('all-null elevations degrade to a null profile', () async {
      final lookup = _FakeLookup()
        ..response = List<double?>.filled(20, null);
      final repo = ElevationRepository(lookup: lookup);
      expect(await repo.profileForRoute(points: _route(20)), isNull);
    });

    test('a degenerate route needs no request at all', () async {
      final lookup = _FakeLookup();
      final repo = ElevationRepository(lookup: lookup);
      expect(await repo.profileForRoute(points: const []), isNull);
      expect(
        await repo.profileForRoute(points: const [LatLng(18.5, 73.9)]),
        isNull,
      );
      expect(lookup.calls, 0);
    });
  });

  group('OpenTopoDataElevationLookup', () {
    test('builds ONE keyless request with <=100 locations', () async {
      Uri? seen;
      var requests = 0;
      final client = MockClient((request) async {
        requests += 1;
        seen = request.url;
        return http.Response(
          jsonEncode({
            'status': 'OK',
            'results': [
              {'elevation': 559.0},
              {'elevation': 553.0},
              {'elevation': 561.0},
            ],
          }),
          200,
        );
      });
      final lookup = OpenTopoDataElevationLookup(client: client);

      final elevations = await lookup.elevationsFor(const [
        LatLng(18.5, 73.9),
        LatLng(18.6, 74.0),
        LatLng(18.7, 74.1),
      ]);

      expect(requests, 1);
      expect(seen!.host, 'api.opentopodata.org');
      expect(seen!.path, '/v1/srtm30m');
      final locations = seen!.queryParameters['locations']!.split('|');
      expect(locations, hasLength(3));
      expect(locations.first, '18.500000,73.900000');
      expect(elevations, [559.0, 553.0, 561.0]);
    });

    test('caps oversized input at 100 locations in the same request', () async {
      Uri? seen;
      var requests = 0;
      final client = MockClient((request) async {
        requests += 1;
        seen = request.url;
        final count =
            request.url.queryParameters['locations']!.split('|').length;
        return http.Response(
          jsonEncode({
            'status': 'OK',
            'results': [
              for (var i = 0; i < count; i++) {'elevation': 500.0 + i},
            ],
          }),
          200,
        );
      });
      final lookup = OpenTopoDataElevationLookup(client: client);
      final points = [
        for (var i = 0; i < 150; i++) LatLng(18.5 + i * 0.0005, 73.9),
      ];
      final elevations = await lookup.elevationsFor(points);
      expect(requests, 1);
      expect(seen!.queryParameters['locations']!.split('|'), hasLength(100));
      expect(elevations, hasLength(100));
    });

    test('non-200, malformed and network errors yield nulls (never throws)',
        () async {
      final serverError = OpenTopoDataElevationLookup(
        client: MockClient((_) async => http.Response('quota', 429)),
      );
      expect(
        await serverError.elevationsFor(const [LatLng(18.5, 73.9)]),
        [null],
      );

      final malformed = OpenTopoDataElevationLookup(
        client: MockClient((_) async => http.Response('not json', 200)),
      );
      expect(
        await malformed.elevationsFor(const [LatLng(18.5, 73.9)]),
        [null],
      );

      final emptyResults = OpenTopoDataElevationLookup(
        client: MockClient(
          (_) async => http.Response(
            jsonEncode({'status': 'OK', 'results': []}),
            200,
          ),
        ),
      );
      expect(
        await emptyResults.elevationsFor(
          const [LatLng(18.5, 73.9), LatLng(18.6, 74.0)],
        ),
        [null, null],
      );

      final offline = OpenTopoDataElevationLookup(
        client: MockClient((_) async => throw Exception('offline')),
      );
      expect(
        await offline.elevationsFor(const [LatLng(18.5, 73.9)]),
        [null],
      );
    });

    test('missing per-point elevation stays null (no fabricated value)',
        () async {
      final lookup = OpenTopoDataElevationLookup(
        client: MockClient(
          (_) async => http.Response(
            jsonEncode({
              'status': 'OK',
              'results': [
                {'elevation': 559.0},
                <String, Object?>{},
                {'elevation': null},
              ],
            }),
            200,
          ),
        ),
      );
      expect(
        await lookup.elevationsFor(const [
          LatLng(18.5, 73.9),
          LatLng(18.6, 74.0),
          LatLng(18.7, 74.1),
        ]),
        [559.0, null, null],
      );
    });
  });

  group('profile integration', () {
    test('lookup elevations pair with cumulative route distances', () async {
      final lookup = _FakeLookup();
      final repo = ElevationRepository(lookup: lookup);
      final profile =
          await repo.profileForRoute(points: _route(10));
      expect(profile, isNotNull);
      expect(profile!.samples.first.distanceM, 0);
      expect(profile.samples.last.distanceM, greaterThan(0));
      for (var i = 1; i < profile.samples.length; i++) {
        expect(profile.samples[i].distanceM,
            greaterThan(profile.samples[i - 1].distanceM));
      }
    });
  });
}
