import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:navora/features/bookmarks/data/bookmark_store.dart';
import 'package:navora/features/bookmarks/providers/bookmark_providers.dart';
import 'package:navora/features/home/places/nominatim_lookup.dart';
import 'package:navora/features/home/places/place_details.dart';
import 'package:navora/features/home/places/place_poi.dart';
import 'package:navora/features/home/places/place_selection.dart';
import 'package:navora/features/home/widgets/place_details_sheet.dart';
import 'package:navora/features/navigation/route_providers.dart';

const _poi = PlacePoi(
  name: 'Sharma Hotel',
  lat: 18.65,
  lng: 73.94,
  kind: 'Restaurant',
  categoryId: 'restaurant',
  icon: 'restaurant',
  color: '#E53935',
  osmType: 'N',
  osmId: 123456,
);

/// Lookup JSON exactly as Nominatim /lookup?format=jsonv2 returns it.
String _lookupBody({
  Map<String, dynamic>? extratags,
  String name = 'Sharma Hotel',
  String displayName = 'Sharma Hotel, MG Road, Pune, India',
}) =>
    jsonEncode([
      {
        'place_id': 1,
        'osm_type': 'node',
        'osm_id': 123456,
        'lat': '18.65',
        'lon': '73.94',
        'category': 'amenity',
        'type': 'restaurant',
        'name': name,
        'display_name': displayName,
        'address': {'road': 'MG Road', 'city': 'Pune'},
        'extratags': extratags ?? const <String, dynamic>{},
      }
    ]);

void main() {
  group('parsePlaceDetailsLookup', () {
    test('maps extratags into PlaceDetails', () {
      final details = parsePlaceDetailsLookup(jsonDecode(_lookupBody(
        extratags: {
          'opening_hours': 'Mo-Su 10:00-23:00',
          'phone': '+91 1234',
          'website': 'https://sharma.example',
          'contact:instagram': 'sharmahotel',
          'contact:facebook': 'https://facebook.com/sharmahotel',
          'cuisine': 'indian',
          'wheelchair': 'yes',
          'wikipedia': 'en:Sharma Hotel',
          'wikidata': 'Q1234',
        },
      )));
      expect(details, isNotNull);
      expect(details!.name, 'Sharma Hotel');
      expect(details.address, contains('MG Road'));
      expect(details.lat, closeTo(18.65, 1e-9));
      expect(details.lng, closeTo(73.94, 1e-9));
      expect(details.openingHours, 'Mo-Su 10:00-23:00');
      expect(details.phone, '+91 1234');
      expect(details.website, 'https://sharma.example');
      expect(details.instagram, 'sharmahotel');
      expect(details.facebook, 'https://facebook.com/sharmahotel');
      expect(details.cuisine, 'indian');
      expect(details.wheelchair, 'yes');
      expect(details.wikipedia, 'en:Sharma Hotel');
      expect(details.wikidata, 'Q1234');
      expect(details.hasDetails, isTrue);
    });

    test('absent tags stay null (never fabricated)', () {
      final details = parsePlaceDetailsLookup(jsonDecode(_lookupBody()));
      expect(details, isNotNull);
      expect(details!.openingHours, isNull);
      expect(details.phone, isNull);
      expect(details.website, isNull);
      expect(details.instagram, isNull);
      expect(details.facebook, isNull);
      expect(details.cuisine, isNull);
      expect(details.wheelchair, isNull);
      expect(details.wikipedia, isNull);
      expect(details.hasDetails, isFalse);
    });

    test('malformed payloads return null, never throw', () {
      expect(parsePlaceDetailsLookup(null), isNull);
      expect(parsePlaceDetailsLookup({}), isNull);
      expect(parsePlaceDetailsLookup('nope'), isNull);
      expect(parsePlaceDetailsLookup([]), isNull);
      expect(parsePlaceDetailsLookup([42]), isNull);
      expect(parsePlaceDetailsLookup([{'osm_id': 'x'}]), isNull);
    });
  });

  group('PlaceDetailsSheet', () {
    Future<ProviderContainer> pumpSheet(
      WidgetTester t, {
      required PlacePoi poi,
      required PlaceLookup lookup,
      DateTime Function()? now,
      List<Override> overrides = const [],
    }) async {
      final container = ProviderContainer(
        overrides: [
          placeLookupProvider.overrideWithValue(lookup),
          // Bookmark saves use the in-memory seam: no shared_preferences
          // plugin in widget tests (and no platform-channel hang).
          bookmarkStorageProvider.overrideWithValue(_MemoryBookmarkStorage()),
          ...overrides,
        ],
      );
      addTearDown(container.dispose);
      await t.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 420,
                height: 640,
                child: PlaceDetailsSheetHost(poi: poi, now: now),
              ),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      return container;
    }

    testWidgets('renders OSM rows and honest blanks', (t) async {
      final details = parsePlaceDetailsLookup(jsonDecode(_lookupBody(
        extratags: {
          'opening_hours': 'Mo-Su 10:00-23:00',
          'phone': '+91 1234',
          'website': 'https://sharma.example',
          'contact:instagram': 'sharmahotel',
          'cuisine': 'indian',
          'wheelchair': 'yes',
        },
      )));
      final lookup = _FakeLookup(onFetch: (_) async => details);
      await pumpSheet(
        t,
        poi: _poi,
        lookup: lookup,
        now: () => DateTime(2026, 10, 21, 12), // Wednesday noon
      );
      expect(find.text('Sharma Hotel'), findsOneWidget);
      expect(find.textContaining('MG Road'), findsWidgets);
      expect(find.text('Open'), findsOneWidget);
      expect(find.text('+91 1234'), findsOneWidget);
      expect(find.text('https://sharma.example'), findsOneWidget);
      expect(find.text('indian'), findsOneWidget);
      expect(find.text('yes'), findsWidgets);
      // Only OSM knowledge is shown — no invented fields.
      expect(find.textContaining('Toll'), findsNothing);
    });

    testWidgets('unknown opening-hours syntax is shown as unknown, not guessed',
        (t) async {
      final details = parsePlaceDetailsLookup(jsonDecode(_lookupBody(
        extratags: {'opening_hours': 'by appointment'},
      )));
      final lookup = _FakeLookup(onFetch: (_) async => details);
      await pumpSheet(t, poi: _poi, lookup: lookup);
      expect(find.text('Hours unknown'), findsOneWidget);
      expect(find.text('by appointment'), findsOneWidget);
      expect(find.text('Open'), findsNothing);
      expect(find.text('Closed'), findsNothing);
    });

    testWidgets('failed lookup shows an honest retry row that refetches',
        (t) async {
      var calls = 0;
      final lookup = _FakeLookup(
        onFetch: (_) async {
          calls++;
          if (calls == 1) return null;
          return parsePlaceDetailsLookup(jsonDecode(_lookupBody()));
        },
      );
      await pumpSheet(t, poi: _poi, lookup: lookup);
      expect(find.textContaining('Details unavailable'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
      expect(calls, 1);
      await t.tap(find.text('Retry'));
      await t.pumpAndSettle();
      expect(calls, 2);
      expect(find.textContaining('Details unavailable'), findsNothing);
    });

    testWidgets('action bar is 48dp with semantics and wires providers',
        (t) async {
      final lookup = _FakeLookup(
        onFetch: (_) async => parsePlaceDetailsLookup(jsonDecode(_lookupBody())),
      );
      final container = await pumpSheet(t, poi: _poi, lookup: lookup);
      for (final label in ['Navigate', 'Save', 'Add to trip', 'Share']) {
        expect(find.text(label), findsOneWidget, reason: label);
        final size = t.getSize(
          find.byKey(ValueKey<String>('place-action-$label')),
        );
        expect(size.height, greaterThanOrEqualTo(48), reason: label);
      }
      // Navigate writes the existing route providers (audit §6.1/6.2).
      await t.tap(find.text('Navigate'));
      await t.pump();
      expect(
        container.read(routeDestinationProvider),
        const LatLng(18.65, 73.94),
      );
      expect(container.read(navigatingProvider), isTrue);
    });

    testWidgets('Add to trip appends a route stop through providers',
        (t) async {
      final lookup = _FakeLookup(
        onFetch: (_) async => parsePlaceDetailsLookup(jsonDecode(_lookupBody())),
      );
      final container = await pumpSheet(t, poi: _poi, lookup: lookup);
      await t.tap(find.text('Add to trip'));
      await t.pump();
      expect(container.read(waypointsProvider),
          contains(const LatLng(18.65, 73.94)));
    });

    testWidgets('Save writes the place into the bookmark store',
        (t) async {
      final lookup = _FakeLookup(
        onFetch: (_) async => parsePlaceDetailsLookup(jsonDecode(_lookupBody())),
      );
      final container = await pumpSheet(t, poi: _poi, lookup: lookup);
      await t.tap(find.text('Save'));
      await t.pumpAndSettle();
      // The bookmark now exists in the store the map/screens read.
      final pins = container.read(bookmarkPinsProvider);
      expect(pins.any((b) => b.lat == _poi.lat && b.lng == _poi.lng), isTrue);
      expect(find.textContaining('Saved to bookmarks'), findsOneWidget);
    });

    testWidgets('single scrollable (sheet gesture guard §6.5)', (t) async {
      final lookup = _FakeLookup(
        onFetch: (_) async => parsePlaceDetailsLookup(jsonDecode(_lookupBody())),
      );
      await pumpSheet(t, poi: _poi, lookup: lookup);
      expect(find.byType(SingleChildScrollView), findsOneWidget);
      expect(find.byType(ListView), findsNothing);
    });

    testWidgets('close action closes the sheet provider', (t) async {
      final lookup = _FakeLookup(
        onFetch: (_) async => parsePlaceDetailsLookup(jsonDecode(_lookupBody())),
      );
      final container = await pumpSheet(t, poi: _poi, lookup: lookup);
      container.read(selectedPlaceProvider.notifier).state = _poi;
      await t.pump();
      await t.tap(find.bySemanticsLabel('Close place details'));
      await t.pump();
      expect(container.read(selectedPlaceProvider), isNull);
    });

    testWidgets('dropped pin shows the honest fallback label without lookup',
        (t) async {
      final lookup = _FakeLookup(
        onFetch: (_) async => parsePlaceDetailsLookup(jsonDecode(_lookupBody())),
      );
      final pin = PlacePoi.droppedPin(lat: 18.5, lng: 73.9);
      await pumpSheet(t, poi: pin, lookup: lookup);
      expect(find.text('Dropped pin'), findsOneWidget);
      expect(find.textContaining('Details unavailable'), findsNothing);
      expect(lookup.fetchCalls, 0);
    });
  });
}

class _FakeLookup implements PlaceLookup {
  _FakeLookup({this.onFetch});

  final Future<PlaceDetails?> Function(PlacePoi)? onFetch;
  int fetchCalls = 0;
  int reverseCalls = 0;

  @override
  Future<PlaceDetails?> fetchPlaceDetails(PlacePoi poi) {
    fetchCalls++;
    return onFetch?.call(poi) ?? Future.value(null);
  }

  @override
  Future<String?> reverseLabel(double lat, double lng) async {
    reverseCalls++;
    return null;
  }
}

/// In-memory [BookmarkStorage] seam for widget tests (no plugin channel).
class _MemoryBookmarkStorage implements BookmarkStorage {
  String? _data;

  @override
  Future<String?> read() async => _data;

  @override
  Future<void> write(String encoded) async => _data = encoded;
}
