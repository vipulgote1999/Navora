import 'package:flutter_test/flutter_test.dart';
import 'package:navora/core/links/link_parser.dart';

void main() {
  group('parseAppLink join', () {
    test('navora://join/TRIP-ABCD parses to JoinLink', () {
      final link = parseAppLink(Uri.parse('navora://join/TRIP-ABCD'));
      expect(link, isA<JoinLink>());
      expect((link! as JoinLink).code, 'TRIP-ABCD');
    });

    test('lowercase code is normalised to uppercase', () {
      final link = parseAppLink(Uri.parse('navora://join/trip-ab12'));
      expect(link, isA<JoinLink>());
      expect((link! as JoinLink).code, 'TRIP-AB12');
    });

    test('bad codes return null', () {
      const uris = [
        'navora://join/TRIP-123',
        'navora://join/hello',
        'navora://join/',
        'navora://join',
        'navora://other/TRIP-ABCD',
      ];
      for (final raw in uris) {
        expect(parseAppLink(Uri.parse(raw)), isNull, reason: raw);
      }
    });
  });

  group('parseAppLink geo', () {
    test('geo:lat,lng?q=lat,lng parses to GeoLink', () {
      final link = parseAppLink(Uri.parse('geo:18.65,73.94?q=18.65,73.94'));
      expect(link, isA<GeoLink>());
      final geo = link! as GeoLink;
      expect(geo.lat, closeTo(18.65, 1e-9));
      expect(geo.lng, closeTo(73.94, 1e-9));
      expect(geo.label, isNull);
    });

    test('geo q label is kept when it is not a coordinate pair', () {
      final link = parseAppLink(
        Uri.parse('geo:18.65,73.94?q=Pune%20Station'),
      );
      expect((link! as GeoLink).label, 'Pune Station');
    });

    test('malformed geo returns null', () {
      const uris = [
        'geo:',
        'geo:abc',
        'geo:18.65',
        'geo:18.65,abc',
        'geo:91.0,73.94',
        'geo:18.65,200',
      ];
      for (final raw in uris) {
        expect(parseAppLink(Uri.parse(raw)), isNull, reason: raw);
      }
    });
  });

  group('parseAppLink https navora.app links', () {
    test('place link parses to PlaceLink with name', () {
      final link = parseAppLink(
        Uri.parse(
          'https://navora.app/place?lat=18.65&lng=73.94&name=Lonavala',
        ),
      );
      expect(link, isA<PlaceLink>());
      final place = link! as PlaceLink;
      expect(place.lat, closeTo(18.65, 1e-9));
      expect(place.lng, closeTo(73.94, 1e-9));
      expect(place.name, 'Lonavala');
    });

    test('place link without name parses', () {
      final link = parseAppLink(
        Uri.parse('https://navora.app/place?lat=18.65&lng=73.94'),
      );
      expect((link! as PlaceLink).name, isNull);
    });

    test('route link parses endpoints, mode and caps waypoints at 3', () {
      final link = parseAppLink(
        Uri.parse(
          'https://navora.app/route?origin=18.65,73.94'
          '&destination=18.75,73.84'
          '&waypoints=18.66,73.93|18.67,73.92|18.68,73.91|18.69,73.90'
          '&mode=bike',
        ),
      );
      expect(link, isA<RouteLink>());
      final route = link! as RouteLink;
      expect(route.origin.latitude, closeTo(18.65, 1e-9));
      expect(route.origin.longitude, closeTo(73.94, 1e-9));
      expect(route.destination.latitude, closeTo(18.75, 1e-9));
      expect(route.destination.longitude, closeTo(73.84, 1e-9));
      expect(route.waypoints, hasLength(3));
      expect(route.mode, LinkTravelMode.bike);
    });

    test('route defaults to drive with no waypoints', () {
      final link = parseAppLink(
        Uri.parse(
          'https://navora.app/route?origin=18.65,73.94'
          '&destination=18.75,73.84',
        ),
      );
      final route = link! as RouteLink;
      expect(route.mode, LinkTravelMode.drive);
      expect(route.waypoints, isEmpty);
    });

    test('route rejects missing or malformed endpoints', () {
      const uris = [
        'https://navora.app/route?destination=18.75,73.84',
        'https://navora.app/route?origin=18.65,73.94',
        'https://navora.app/route?origin=abc&destination=18.75,73.84',
        'https://navora.app/route?origin=18.65,73.94'
            '&destination=18.75,73.84&mode=teleport',
      ];
      for (final raw in uris) {
        expect(parseAppLink(Uri.parse(raw)), isNull, reason: raw);
      }
    });

    test('place rejects missing or malformed coordinates', () {
      const uris = [
        'https://navora.app/place?lat=18.65',
        'https://navora.app/place?lat=18.65&lng=abc',
        'https://navora.app/place?lat=91&lng=73.94',
      ];
      for (final raw in uris) {
        expect(parseAppLink(Uri.parse(raw)), isNull, reason: raw);
      }
    });

    test('unknown host or path returns null', () {
      const uris = [
        'https://example.com/place?lat=18.65&lng=73.94',
        'https://navora.app/unknown?lat=18.65&lng=73.94',
        'http://navora.app/place?lat=18.65&lng=73.94',
      ];
      for (final raw in uris) {
        expect(parseAppLink(Uri.parse(raw)), isNull, reason: raw);
      }
    });
  });

  group('parseAppLink strictness', () {
    test('unknown schemes return null and never throw', () {
      const uris = [
        'mailto:rider@example.com',
        'example://foo/bar',
        'not a uri',
        'navora://join/TRIP-ABCD/extra',
        'ftp://navora.app/place?lat=1&lng=2',
      ];
      for (final raw in uris) {
        expect(
          () => parseAppLink(Uri.parse(raw)),
          returnsNormally,
          reason: raw,
        );
        expect(parseAppLink(Uri.parse(raw)), isNull, reason: raw);
      }
    });
  });
}
