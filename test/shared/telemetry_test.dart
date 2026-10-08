import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:navora/features/home/places/places_repository.dart';
import 'package:navora/features/navigation/routing_repository.dart';
import 'package:navora/shared/services/telemetry.dart';

void main() {
  late List<Map<String, Object?>> logged;
  setUp(() {
    logged = [];
    Telemetry.sink = (name, fields) =>
        logged.add({'event': name, ...fields});
  });
  tearDown(() {
    Telemetry.sink = Telemetry.debugSink;
  });

  test('failed route fetch logs once and returns empty', () async {
    final repo = RoutingRepository();
    final routes = await repo.fetchRoutes(
      origin: const LatLng(18.65, 73.94),
      destination: const LatLng(18.52, 73.85),
      client: MockClient((_) async => http.Response('x', 500)),
    );
    expect(routes, isEmpty);
    final fetches =
        logged.where((e) => e['event'] == 'route_fetch').toList();
    expect(fetches, hasLength(1));
    expect(fetches.first['ok'], isFalse);
  });

  test('successful route fetch logs ok with result count', () async {
    final repo = RoutingRepository();
    final routes = await repo.fetchRoutes(
      origin: const LatLng(18.65, 73.94),
      destination: const LatLng(18.66, 73.95),
      client: MockClient((_) async => http.Response(
          jsonEncode({
            'code': 'Ok',
            'routes': [
              {
                'distance': 100.0,
                'duration': 60.0,
                'geometry': {
                  'type': 'LineString',
                  'coordinates': [
                    [73.94, 18.65],
                    [73.95, 18.66]
                  ],
                },
                'legs': [
                  {
                    'steps': [
                      {
                        'distance': 100.0,
                        'duration': 60.0,
                        'name': 'MG Road',
                        'maneuver': {
                          'type': 'depart',
                          'modifier': 'north',
                          'location': [73.94, 18.65],
                        },
                        'geometry': {
                          'type': 'LineString',
                          'coordinates': [
                            [73.94, 18.65],
                            [73.95, 18.66]
                          ],
                        },
                      }
                    ]
                  }
                ],
              }
            ]
          }),
          200)),
    );
    expect(routes, hasLength(1));
    final fetches =
        logged.where((e) => e['event'] == 'route_fetch').toList();
    expect(fetches, hasLength(1));
    expect(fetches.first['ok'], isTrue);
    expect(fetches.first['count'], 1);
  });

  test('throwing sink never breaks the fetch', () async {
    Telemetry.sink = (_, _) => throw StateError('sink boom');
    final repo = RoutingRepository();
    final routes = await repo.fetchRoutes(
      origin: const LatLng(18.65, 73.94),
      destination: const LatLng(18.66, 73.95),
      client: MockClient((_) async => http.Response('x', 500)),
    );
    expect(routes, isEmpty);
  });

  test('failed place search logs once and returns empty', () async {
    final repo = PlacesRepository();
    final results = await repo.searchPlaces(
      query: 'pune',
      client: MockClient((_) async => http.Response('x', 500)),
    );
    expect(results, isEmpty);
    final searches =
        logged.where((e) => e['event'] == 'place_search').toList();
    expect(searches, hasLength(1));
    expect(searches.first['source'], 'nominatim');
    expect(searches.first['ok'], isFalse);
  });

  test('photon failure never logs a healthy ok:true', () async {
    final repo = PlacesRepository();
    final results = await repo.searchPhoton(
      query: 'pune',
      client: MockClient((_) async => http.Response('x', 500)),
    );
    expect(results, isEmpty);
    final searches =
        logged.where((e) => e['event'] == 'place_search').toList();
    expect(searches, hasLength(1));
    expect(searches.first['source'], 'photon');
    // autocomplete swallows transport failures to [], so ok:true would be
    // a lie during a throttle/ban — only the result count is reported.
    expect(searches.first.containsKey('ok'), isFalse);
    expect(searches.first['count'], 0);
  });
}
