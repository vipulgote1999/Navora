import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:navora/features/home/places/nominatim_lookup.dart';
import 'package:navora/features/home/places/place_details.dart';
import 'package:navora/features/home/places/place_poi.dart';
import 'package:navora/features/home/places/place_selection.dart';
import 'package:navora/features/home/providers/map_ui_providers.dart';
import 'package:navora/features/home/widgets/convoy_map.dart';
import 'package:navora/features/home/widgets/place_details_sheet.dart';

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

class _FakeLookup implements PlaceLookup {
  _FakeLookup({this.label});

  final String? label;
  int reverseCalls = 0;

  @override
  Future<PlaceDetails?> fetchPlaceDetails(PlacePoi poi) async => null;

  @override
  Future<String?> reverseLabel(double lat, double lng) async {
    reverseCalls++;
    return label;
  }
}

Future<WidgetRef> _widgetRef(WidgetTester t, ProviderContainer c) async {
  WidgetRef? captured;
  await t.pumpWidget(
    UncontrolledProviderScope(
      container: c,
      child: Consumer(
        builder: (context, ref, _) {
          captured = ref;
          return const SizedBox();
        },
      ),
    ),
  );
  return captured!;
}

void main() {
  group('poiForTapAction (tap POI opens the sheet seam)', () {
    test('resolves the tapped POI by stable symbol key', () {
      final index = {'poi-0': _poi};
      expect(
        poiForTapAction({'kind': 'poi', 'key': 'poi-0'}, index),
        same(_poi),
      );
    });

    test('non-poi actions and unknown keys resolve to null', () {
      final index = {'poi-0': _poi};
      expect(poiForTapAction({'kind': 'trip'}, index), isNull);
      expect(poiForTapAction({'kind': 'poi', 'key': 'poi-9'}, index), isNull);
      expect(poiForTapAction(const {}, index), isNull);
    });
  });

  group('dropped pins', () {
    testWidgets('long-press drops a pin and opens the sheet with a geocoded label',
        (t) async {
      final container = ProviderContainer(
        overrides: [
          placeLookupProvider
              .overrideWithValue(_FakeLookup(label: 'MG Road, Pune')),
        ],
      );
      addTearDown(container.dispose);
      final ref = await _widgetRef(t, container);

      await dropPinAt(ref, const LatLng(18.52, 73.85));

      final pin = container.read(droppedPinProvider);
      expect(pin, isNotNull);
      expect(pin!.name, 'Dropped pin');
      expect(pin.address, 'MG Road, Pune');
      expect(pin.hasOsmElement, isFalse);
      // The same pin is what the details sheet renders.
      expect(container.read(selectedPlaceProvider), same(pin));
    });

    testWidgets('offline reverse geocode keeps the honest Dropped pin label',
        (t) async {
      final container = ProviderContainer(
        overrides: [
          placeLookupProvider.overrideWithValue(_FakeLookup()),
        ],
      );
      addTearDown(container.dispose);
      final ref = await _widgetRef(t, container);

      await dropPinAt(ref, const LatLng(18.52, 73.85));

      final pin = container.read(droppedPinProvider)!;
      expect(pin.name, 'Dropped pin');
      expect(pin.address, isNull);
      expect(container.read(selectedPlaceProvider), same(pin));
      expect(t.takeException(), isNull);
    });

    testWidgets('closing the sheet clears the dropped pin (no leaked marker)',
        (t) async {
      final container = ProviderContainer(
        overrides: [
          placeLookupProvider
              .overrideWithValue(_FakeLookup(label: 'MG Road')),
        ],
      );
      addTearDown(container.dispose);
      final ref = await _widgetRef(t, container);
      await dropPinAt(ref, const LatLng(18.52, 73.85));
      expect(container.read(droppedPinProvider), isNotNull);

      closePlaceDetails(ref);
      expect(container.read(droppedPinProvider), isNull);
      expect(container.read(selectedPlaceProvider), isNull);
    });

    testWidgets('map pan closes the sheet and drops the marker state',
        (t) async {
      final container = ProviderContainer(
        overrides: [
          placeLookupProvider
              .overrideWithValue(_FakeLookup(label: 'MG Road')),
        ],
      );
      addTearDown(container.dispose);
      final ref = await _widgetRef(t, container);
      await dropPinAt(ref, const LatLng(18.52, 73.85));
      closePlaceSheetOnMapPan(ref);
      expect(container.read(selectedPlaceProvider), isNull);
      expect(container.read(droppedPinProvider), isNull);
    });
  });

  group('ConvoyMap integration', () {
    testWidgets('POI tap selection renders the place sheet (not just a SnackBar)',
        (t) async {
      final container = ProviderContainer(
        overrides: [
          mapNativeProvider.overrideWith((ref) => false),
          placeLookupProvider.overrideWithValue(_FakeLookup()),
        ],
      );
      addTearDown(container.dispose);
      showPlaceForPoi(
        await _widgetRef(t, container),
        _poi,
      );
      await t.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: Scaffold(body: ConvoyMap())),
        ),
      );
      await t.pump();
      await t.pump(const Duration(milliseconds: 16));
      expect(find.byType(PlaceDetailsSheetHost), findsOneWidget);
      expect(find.text('Sharma Hotel'), findsOneWidget);

      // Closing removes the sheet from the map stack.
      container.read(selectedPlaceProvider.notifier).state = null;
      await t.pump();
      await t.pump(const Duration(milliseconds: 16));
      expect(find.byType(PlaceDetailsSheetHost), findsNothing);
      await t.pump(const Duration(seconds: 6));
    });

    testWidgets('placeholder long-press drops a pin and opens the sheet',
        (t) async {
      final container = ProviderContainer(
        overrides: [
          mapNativeProvider.overrideWith((ref) => false),
          placeLookupProvider
              .overrideWithValue(_FakeLookup(label: 'MG Road, Pune')),
        ],
      );
      addTearDown(container.dispose);
      await t.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: Scaffold(body: ConvoyMap())),
        ),
      );
      await t.pump();
      await t.longPress(find.bySemanticsLabel('Trip destination'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 16));
      final pin = container.read(droppedPinProvider);
      expect(pin, isNotNull);
      expect(pin!.address, 'MG Road, Pune');
      expect(find.byType(PlaceDetailsSheetHost), findsOneWidget);
      await t.pump(const Duration(seconds: 6));
    });
  });

  group('placeDetailsProvider is on-demand', () {
    testWidgets('no lookup happens until the sheet asks for details',
        (t) async {
      final fake = _FakeLookup();
      final container = ProviderContainer(
        overrides: [placeLookupProvider.overrideWithValue(fake)],
      );
      addTearDown(container.dispose);
      // Rendering nothing that needs details must not hit the network.
      final ref = await _widgetRef(t, container);
      container.read(selectedPlaceProvider.notifier).state = _poi;
      await t.pump();
      // Note: the provider is autoDispose and read by the sheet only; a bare
      // selection without the sheet mounted does not fetch.
      expect(fake.reverseCalls, 0);
      expect(ref.read(selectedPlaceProvider), isNotNull);
    });
  });
}
