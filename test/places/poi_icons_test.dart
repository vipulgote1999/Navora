import 'package:flutter/material.dart' show Icons;
import 'package:flutter_test/flutter_test.dart';
import 'package:navora/features/home/places/place_poi.dart';
import 'package:navora/features/home/places/poi_icons.dart';

/// POI-004 parity: per-kind Material icon + colour on POI pins with no new
/// sprite assets (glyphs are rendered to runtime MapLibre images).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('taxonomy icon names map to Material icons', () {
    expect(categoryIconData('restaurant').codePoint,
        Icons.restaurant.codePoint);
    expect(categoryIconData('local_gas_station').codePoint,
        Icons.local_gas_station.codePoint);
    expect(categoryIconData('local_parking').codePoint,
        Icons.local_parking.codePoint);
    expect(categoryIconData('local_pharmacy').codePoint,
        Icons.local_pharmacy.codePoint);
    // Unknown names degrade to a neutral pin, never throw.
    expect(categoryIconData('not-a-real-icon').codePoint,
        Icons.place.codePoint);
    expect(categoryIconData('').codePoint, Icons.place.codePoint);
  });

  test('category POIs carry their taxonomy icon + colour', () {
    const poi = PlacePoi(
      name: 'Cafe X',
      lat: 18.5,
      lng: 73.9,
      kind: 'Caf\u00e9s',
      categoryId: 'cafe',
      icon: 'local_cafe',
      color: '#E53935',
    );
    expect(poiIconName(poi), 'local_cafe');
    expect(poiColorHex(poi), '#E53935');
  });

  test('raw Overpass kinds get a per-kind Material icon/colour', () {
    const cafe = PlacePoi(name: 'C', lat: 0, lng: 0, kind: 'Cafe');
    expect(poiIconName(cafe), 'local_cafe');
    const fuel = PlacePoi(name: 'F', lat: 0, lng: 0, kind: 'Fuel');
    expect(poiIconName(fuel), 'local_gas_station');
    expect(poiColorHex(fuel), startsWith('#'));
    const atm = PlacePoi(name: 'A', lat: 0, lng: 0, kind: 'ATM');
    expect(poiIconName(atm), 'atm');
    // Unknown kind never breaks rendering.
    const odd = PlacePoi(name: 'O', lat: 0, lng: 0, kind: 'Intergalactic');
    expect(poiIconName(odd), 'place');
    expect(poiColorHex(odd), startsWith('#'));
  });

  test('every authored kind icon resolves to a Material icon', () {
    for (final entry in poiKindIcons.entries) {
      expect(poiCategoryIcons.containsKey(entry.value), isTrue,
          reason: 'kind "${entry.key}" maps to unknown icon "${entry.value}"');
    }
    for (final entry in poiKindColors.entries) {
      expect(RegExp(r'^#[0-9A-Fa-f]{6}$').hasMatch(entry.value), isTrue,
          reason: 'kind "${entry.key}" colour "${entry.value}"');
    }
  });

  test('image names are stable and unique per icon + colour', () {
    expect(poiIconImageName('local_cafe', '#E53935'),
        poiIconImageName('local_cafe', '#E53935'));
    expect(
      poiIconImageName('local_cafe', '#E53935'),
      isNot(poiIconImageName('local_cafe', '#1E88E5')),
    );
    expect(
      poiIconImageName('local_cafe', '#E53935'),
      isNot(poiIconImageName('restaurant', '#E53935')),
    );
    expect(poiIconImageName('local_cafe', '#E53935'),
        startsWith('navora-poi-'));
  });

  test('poiIconPng renders a valid PNG badge', () async {
    final bytes = await poiIconPng(
      iconName: 'local_gas_station',
      colorHex: '#F4511E',
    );
    expect(bytes.lengthInBytes, greaterThan(100));
    expect(bytes.sublist(0, 4), [0x89, 0x50, 0x4E, 0x47]);
    final other = await poiIconPng(
      iconName: 'local_gas_station',
      colorHex: '#1E88E5',
    );
    expect(other.lengthInBytes, greaterThan(100));
    expect(identical(bytes, other), isFalse);
  });

  test('badge colour parses invalid hex to the neutral fallback', () async {
    // A malformed authored colour must not crash pin rendering.
    final bytes = await poiIconPng(iconName: 'place', colorHex: 'nope');
    expect(bytes.sublist(0, 4), [0x89, 0x50, 0x4E, 0x47]);
  });
}
