import 'package:flutter_test/flutter_test.dart';
import 'package:navora/features/navigation/valhalla_models.dart';

/// Parsing coverage retained for W2-3 (Valhalla revives for avoid options —
/// OSRM cannot express `exclude`). The orchestration around it is deleted:
/// no HTTP, no fallback chain; only the pure parser + polyline decoder.
void main() {
  group('decodePolyline', () {
    test('decodes the precision-5 reference vector', () {
      final points =
          decodePolyline('_p~iF~ps|U_ulLnnqC_mqNvxq`@', precision: 5);
      expect(points, hasLength(3));
      expect(points.first.latitude, closeTo(38.5, 0.0001));
      expect(points.first.longitude, closeTo(-120.2, 0.0001));
    });

    test('defaults to precision 6 (Valhalla shape encoding)', () {
      // Same encoded point read at 1e6 instead of 1e5.
      final points = decodePolyline('_p~iF~ps|U');
      expect(points, hasLength(1));
      expect(points.first.latitude, closeTo(3.85, 1e-9));
      expect(points.first.longitude, closeTo(-12.02, 1e-9));
    });

    test('empty string yields empty', () {
      expect(decodePolyline(''), isEmpty);
      expect(decodePolyline('', precision: 5), isEmpty);
    });
  });

  group('parseValhallaRoute', () {
    test('reads shape, summary totals and maneuvers', () {
      final route = parseValhallaRoute({
        'trip': {
          'summary': {'length': 1.2, 'time': 120},
          'legs': [
            {
              'shape': '_p~iF~ps|U',
              'maneuvers': [
                {'instruction': 'Head east', 'length': 0.5},
                {'instruction': 'Arrive at destination', 'length': 0.7},
              ],
            }
          ],
        }
      });
      expect(route, isNotNull);
      expect(route!.engine, 'valhalla');
      expect(route.points, hasLength(1));
      // Summary length is kilometres -> metres; time stays seconds.
      expect(route.distanceM, closeTo(1200, 1e-6));
      expect(route.durationS, closeTo(120, 1e-6));
      expect(route.maneuvers, hasLength(2));
      expect(route.maneuvers.first.instruction, 'Head east');
      expect(route.maneuvers.first.distanceM, closeTo(500, 1e-6));
      // Maneuver indexes stay sequential for the itinerary list.
      expect(route.maneuvers[1].index, 1);
    });

    test('null on a missing or empty shape', () {
      expect(parseValhallaRoute({'trip': {}}), isNull);
      expect(
        parseValhallaRoute({
          'trip': {
            'legs': [
              {'shape': ''}
            ]
          }
        }),
        isNull,
      );
      expect(parseValhallaRoute(const {}), isNull);
    });

    test('never throws on malformed payloads', () {
      expect(
        parseValhallaRoute({
          'trip': {
            'legs': [
              {'shape': 42, 'maneuvers': 'nope'}
            ]
          }
        }),
        isNull,
      );
      expect(parseValhallaRoute({'trip': 'nope' as dynamic}), isNull);
    });
  });
}
