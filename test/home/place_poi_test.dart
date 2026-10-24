import 'package:flutter_test/flutter_test.dart';
import 'package:navora/features/home/places/category_taxonomy.dart';
import 'package:navora/features/home/places/photon_repository.dart';
import 'package:navora/features/home/places/place_poi.dart';

const _restaurant = Category(
  id: 'restaurant',
  label: 'Restaurants',
  group: 'eat',
  icon: 'restaurant',
  color: '#E53935',
  marks: [OsmTag('amenity', 'restaurant')],
);

void main() {
  group('poiKindFromTags', () {
    test('maps known amenities', () {
      expect(poiKindFromTags({'amenity': 'restaurant'}), 'Restaurant');
      expect(poiKindFromTags({'amenity': 'cafe'}), 'Cafe');
      expect(poiKindFromTags({'amenity': 'fuel'}), 'Fuel');
      expect(poiKindFromTags({'amenity': 'atm'}), 'ATM');
      expect(poiKindFromTags({'amenity': 'hospital'}), 'Hospital');
    });

    test('capitalizes shop values, falls back to Place', () {
      expect(poiKindFromTags({'shop': 'bakery'}), 'Bakery');
      expect(poiKindFromTags({'tourism': 'hotel'}), 'Hotel');
      expect(poiKindFromTags({'highway': 'bus_stop'}), 'Place');
      expect(poiKindFromTags({}), 'Place');
    });
  });

  group('parsePois', () {
    test('keeps named nodes, drops unnamed and tagless', () {
      final pois = parsePois({
        'elements': [
          {
            'type': 'node',
            'lat': 18.65,
            'lon': 73.94,
            'tags': {'name': 'Sharma Hotel', 'amenity': 'restaurant'},
          },
          {
            'type': 'node',
            'lat': 18.66,
            'lon': 73.95,
            'tags': {'amenity': 'atm'},
          },
          {'type': 'node', 'lat': 18.67, 'lon': 73.96},
        ],
      });
      expect(pois, hasLength(1));
      expect(pois.first.name, 'Sharma Hotel');
      expect(pois.first.kind, 'Restaurant');
      expect(pois.first.lat, 18.65);
    });

    test('caps results and ignores malformed payloads', () {
      expect(parsePois({}), isEmpty);
      expect(parsePois({'elements': 'nope'}), isEmpty);
      final many = List.generate(
        80,
        (i) => {
          'type': 'node',
          'lat': 18.0 + i * 0.001,
          'lon': 73.0,
          'tags': {'name': 'Shop $i', 'shop': 'clothes'},
        },
      );
      expect(parsePois({'elements': many}), hasLength(60));
    });

    test('captures OSM identity, address and curated detail tags', () {
      final pois = parsePois({
        'elements': [
          {
            'type': 'node',
            'id': 123456,
            'lat': 18.65,
            'lon': 73.94,
            'tags': {
              'name': 'Sharma Hotel',
              'amenity': 'restaurant',
              'opening_hours': 'Mo-Su 10:00-23:00',
              'phone': '+91 1234',
              'website': 'https://sharma.example',
              'contact:instagram': 'sharmahotel',
              'cuisine': 'indian',
              'wheelchair': 'yes',
              'wikipedia': 'en:Sharma Hotel',
              'wikidata': 'Q1234',
              'addr:street': 'MG Road',
              'addr:housenumber': '12',
              'addr:city': 'Pune',
            },
          },
        ],
      });
      final poi = pois.single;
      expect(poi.osmType, 'N');
      expect(poi.osmId, 123456);
      expect(poi.hasOsmElement, isTrue);
      expect(poi.osmRef, 'N123456');
      expect(poi.tags?['opening_hours'], 'Mo-Su 10:00-23:00');
      expect(poi.tags?['phone'], '+91 1234');
      expect(poi.tags?['website'], 'https://sharma.example');
      expect(poi.tags?['contact:instagram'], 'sharmahotel');
      expect(poi.tags?['cuisine'], 'indian');
      expect(poi.tags?['wheelchair'], 'yes');
      expect(poi.wikipedia, 'en:Sharma Hotel');
      expect(poi.wikidata, 'Q1234');
      expect(poi.address, contains('MG Road'));
      expect(poi.address, contains('12'));
      expect(poi.address, contains('Pune'));
    });

    test('missing tags stay null (never fabricated)', () {
      final pois = parsePois({
        'elements': [
          {
            'type': 'node',
            'id': 7,
            'lat': 18.65,
            'lon': 73.94,
            'tags': {'name': 'Plain Shop', 'shop': 'convenience'},
          },
        ],
      });
      final poi = pois.single;
      expect(poi.tags?['opening_hours'], isNull);
      expect(poi.tags?['phone'], isNull);
      expect(poi.address, isNull);
      expect(poi.wikipedia, isNull);
    });
  });

  group('parsePhotonPois OSM identity', () {
    test('keeps osm_type/osm_id and the address line', () {
      final pois = parsePhotonPois(
        {
          'features': [
            {
              'geometry': {
                'coordinates': [73.9421, 18.6546]
              },
              'properties': {
                'name': 'HP Petrol Pump',
                'osm_type': 'N',
                'osm_id': 4242,
                'street': 'Nagar Road',
                'city': 'Pune',
                'country': 'India',
              },
            }
          ]
        },
        category: _restaurant,
      );
      final poi = pois.single;
      expect(poi.osmType, 'N');
      expect(poi.osmId, 4242);
      expect(poi.osmRef, 'N4242');
      expect(poi.address, contains('Nagar Road'));
      expect(poi.address, contains('Pune'));
    });

    test('photon feature without osm id still renders honestly', () {
      final pois = parsePhotonPois(
        {
          'features': [
            {
              'geometry': {
                'coordinates': [73.9, 18.5]
              },
              'properties': {'name': 'Nameless Element'},
            }
          ]
        },
        category: _restaurant,
      );
      expect(pois.single.hasOsmElement, isFalse);
      expect(pois.single.osmId, isNull);
    });
  });

  group('dropped pins', () {
    test('have no OSM element and an honest label', () {
      final pin = PlacePoi.droppedPin(lat: 18.5, lng: 73.9);
      expect(pin.name, 'Dropped pin');
      expect(pin.kind, 'Dropped pin');
      expect(pin.hasOsmElement, isFalse);
      expect(pin.osmRef, isEmpty);
      expect(pin.address, isNull);
      expect(pin.lat, 18.5);
      expect(pin.lng, 73.9);
    });

    test('geocoded label is kept as the address', () {
      final pin = PlacePoi.droppedPin(
        lat: 18.5,
        lng: 73.9,
        label: 'MG Road, Pune',
      );
      expect(pin.name, 'Dropped pin');
      expect(pin.address, 'MG Road, Pune');
    });
  });
}
