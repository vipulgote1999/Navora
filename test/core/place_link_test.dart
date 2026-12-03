import 'package:flutter_test/flutter_test.dart';
import 'package:navora/core/links/place_link.dart';
import 'package:navora/features/home/places/place_details.dart';
import 'package:navora/features/home/places/place_poi.dart';

const _poi = PlacePoi(
  name: 'Sharma Hotel',
  lat: 18.651234,
  lng: 73.941234,
  kind: 'Restaurant',
  osmType: 'N',
  osmId: 123456,
);

void main() {
  group('buildPlaceLink', () {
    test('encodes coordinates, name and OSM id into navora://place', () {
      final uri = buildPlaceLink(
        lat: 18.651234,
        lng: 73.941234,
        name: 'Sharma Hotel',
        osmType: 'N',
        osmId: 123456,
      );
      expect(uri.scheme, 'navora');
      expect(uri.host, 'place');
      final qp = uri.queryParameters;
      expect(double.parse(qp['lat']!), closeTo(18.651234, 1e-3));
      expect(double.parse(qp['lng']!), closeTo(73.941234, 1e-3));
      expect(qp['name'], 'Sharma Hotel');
      expect(qp['osm'], 'N123456');
    });

    test('omits optional parts when unknown', () {
      final uri = buildPlaceLink(lat: 18.5, lng: 73.9);
      expect(uri.queryParameters.containsKey('name'), isFalse);
      expect(uri.queryParameters.containsKey('osm'), isFalse);
    });

    test('builds from a POI and from PlaceDetails', () {
      final fromPoi = buildPlaceLinkForPoi(_poi);
      expect(fromPoi.queryParameters['osm'], 'N123456');
      final details = PlaceDetails(
        name: _poi.name,
        lat: _poi.lat,
        lng: _poi.lng,
        osmType: 'N',
        osmId: 123456,
      );
      final fromDetails = buildPlaceLinkForDetails(details);
      expect(fromDetails.queryParameters['osm'], 'N123456');
      expect(fromDetails.queryParameters['name'], 'Sharma Hotel');
    });
  });

  group('parsePlaceLink round trip', () {
    test('round-trips coordinates within 3dp', () {
      final uri = buildPlaceLink(
        lat: 18.651234,
        lng: 73.941234,
        name: 'Sharma Hotel',
        osmType: 'W',
        osmId: 42,
      );
      final parsed = parsePlaceLink(uri);
      expect(parsed, isNotNull);
      expect(parsed!.lat, closeTo(18.651234, 1e-3));
      expect(parsed.lng, closeTo(73.941234, 1e-3));
      expect(parsed.name, 'Sharma Hotel');
      expect(parsed.osmType, 'W');
      expect(parsed.osmId, 42);
    });

    test('rejects other links and malformed coordinates (never throws)', () {
      expect(parsePlaceLink(Uri.parse('https://navora.app/place?lat=1&lng=2')),
          isNull);
      expect(parsePlaceLink(Uri.parse('navora://join/TRIP-ABCD')), isNull);
      expect(parsePlaceLink(Uri.parse('navora://place')), isNull);
      expect(parsePlaceLink(Uri.parse('navora://place?lat=x&lng=2')), isNull);
      expect(
        parsePlaceLink(Uri.parse('navora://place?lat=91&lng=2')),
        isNull,
      );
      expect(
        parsePlaceLink(Uri.parse('navora://place?lat=18&lng=200')),
        isNull,
      );
    });
  });

  group('OSM fallback', () {
    test('node/way/relation links when the OSM id is known', () {
      expect(
        buildOsmFallbackLink(lat: 1, lng: 2, osmType: 'N', osmId: 123)
            .toString(),
        'https://www.openstreetmap.org/node/123',
      );
      expect(
        buildOsmFallbackLink(lat: 1, lng: 2, osmType: 'W', osmId: 9)
            .toString(),
        'https://www.openstreetmap.org/way/9',
      );
      expect(
        buildOsmFallbackLink(lat: 1, lng: 2, osmType: 'R', osmId: 5)
            .toString(),
        'https://www.openstreetmap.org/relation/5',
      );
    });

    test('coordinate map link when no OSM element exists', () {
      final uri = buildOsmFallbackLink(lat: 18.5, lng: 73.9);
      expect(uri.host, 'www.openstreetmap.org');
      expect(double.parse(uri.queryParameters['mlat']!), closeTo(18.5, 1e-5));
      expect(double.parse(uri.queryParameters['mlon']!), closeTo(73.9, 1e-5));
      expect(uri.fragment, contains('map='));
    });
  });

  group('share text', () {
    test('carries the navora link + OSM fallback, never invented fields', () {
      final text = buildPlaceShareText(
        lat: 18.651234,
        lng: 73.941234,
        name: 'Sharma Hotel',
        address: 'MG Road, Pune',
        osmType: 'N',
        osmId: 123456,
      );
      expect(text, contains('Sharma Hotel'));
      expect(text, contains('MG Road, Pune'));
      expect(text, contains('navora://place'));
      expect(
        text,
        contains('https://www.openstreetmap.org/node/123456'),
      );
      expect(text, isNot(contains('Phone')));
      expect(text, isNot(contains('Open')));
    });

    test('unknown name falls back to coordinates only', () {
      final text = buildPlaceShareText(lat: 18.5, lng: 73.9);
      expect(text, contains('navora://place'));
      expect(text, contains('18.5'));
    });

    test('coordinate OSM fallback is a well-formed URL', () {
      final uri = buildOsmFallbackLink(lat: 18.5, lng: 73.9);
      expect(
        uri.toString(),
        'https://www.openstreetmap.org/?mlat=18.50000&mlon=73.90000'
        '#map=17/18.50000/73.90000',
      );
    });
  });

  group('buildLocationShareText', () {
    test('names the trip and carries an OSM coordinate link', () {
      final text = buildLocationShareText(
        lat: 18.5204,
        lng: 73.8567,
        tripName: 'Weekend Ride',
      );
      expect(text, contains('My live location on Weekend Ride'));
      expect(text, contains('https://www.openstreetmap.org/'));
      expect(text, contains('mlat=18.52040'));
      expect(text, contains('mlon=73.85670'));
      expect(text, contains('#map=17/18.52040/73.85670'));
      expect(text, contains('Shared from Navora'));
    });

    test('omits the trip clause when the name is unknown or blank', () {
      final text = buildLocationShareText(lat: 18.5, lng: 73.9, tripName: ' ');
      expect(text, startsWith('My live location\n'));
      expect(text, isNot(contains(' on ')));
    });
  });
}
