import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navora/features/bookmarks/data/bookmark_store.dart';
import 'package:navora/features/bookmarks/providers/bookmark_providers.dart';
import 'package:navora/features/home/places/nominatim_lookup.dart';
import 'package:navora/features/home/places/place_details.dart';
import 'package:navora/features/home/places/place_poi.dart';
import 'package:navora/features/home/places/place_selection.dart';
import 'package:navora/features/home/places/wiki_repository.dart';
import 'package:navora/features/home/widgets/place_details_sheet.dart';

/// W2-4 golden: the place sheet at 1x with freezegun-style deterministic
/// inputs (fixed clock, fixed OSM details, fixed wiki summary, in-memory
/// bookmark storage, fixed viewport).
///
/// Fonts are intentionally NOT loaded (the flutter_test test font renders all
/// text as deterministic boxes): the golden pins layout/structure, not glyph
/// shapes, which keeps it stable across hosts (documented W2-4 decision).
///
/// Regenerate with:
///   flutter test test/home/golden/place_sheet_golden_test.dart --update-goldens
void main() {
  const poi = PlacePoi(
    name: 'Sharma Hotel',
    lat: 18.65,
    lng: 73.94,
    kind: 'Restaurant',
    categoryId: 'restaurant',
    icon: 'restaurant',
    color: '#E53935',
    osmType: 'N',
    osmId: 123456,
    tags: {'wikipedia': 'en:Sharma Hotel'},
    wikipedia: 'en:Sharma Hotel',
  );

  testWidgets('place sheet golden at 1x (deterministic fonts/clock/inputs)',
      (t) async {
    t.view.physicalSize = const Size(420, 760);
    t.view.devicePixelRatio = 1.0;
    addTearDown(() {
      t.view.resetPhysicalSize();
      t.view.resetDevicePixelRatio();
    });
    final container = ProviderContainer(overrides: [
      placeLookupProvider.overrideWithValue(_FakeLookup()),
      bookmarkStorageProvider.overrideWithValue(_MemoryBookmarkStorage()),
      wikiRepositoryProvider.overrideWithValue(_FakeWiki()),
    ]);
    addTearDown(container.dispose);
    // Full-height sheet (no 55% draggable peek) so the golden pins all
    // sections rather than a partially revealed sheet.
    final scrollController = ScrollController();
    addTearDown(scrollController.dispose);

    await t.pumpWidget(
      RepaintBoundary(
        key: const ValueKey<String>('golden-place-sheet'),
        child: UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: ThemeData(
              useMaterial3: true,
              colorSchemeSeed: const Color(0xFF188038),
            ),
            home: Scaffold(
              body: PlaceDetailsSheet(
                poi: poi,
                scrollController: scrollController,
                now: () => DateTime(2026, 10, 21, 12),
              ),
            ),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();

    // Structural sanity before the pixels: the wiki teaser is deterministic.
    expect(find.byKey(const ValueKey<String>('wiki-teaser')), findsOneWidget);
    expect(find.text('Sharma Hotel'), findsWidgets);

    await expectLater(
      find.byKey(const ValueKey<String>('golden-place-sheet')),
      matchesGoldenFile('goldens/place_sheet_1x.png'),
    );
  });
}

class _FakeLookup implements PlaceLookup {
  @override
  Future<PlaceDetails?> fetchPlaceDetails(PlacePoi poi) async => PlaceDetails(
        osmType: 'N',
        osmId: 123456,
        name: poi.name,
        address: 'Sharma Hotel, MG Road, Pune, India',
        openingHours: 'Mo-Su 10:00-23:00',
        phone: '+91 1234',
        website: 'https://sharma.example',
        cuisine: 'indian',
        wheelchair: 'yes',
        wikipedia: 'en:Sharma Hotel',
        wikidata: 'Q1234',
      );

  @override
  Future<String?> reverseLabel(double lat, double lng) async => null;
}

class _FakeWiki implements WikiRepository {
  @override
  Duration get timeout => wikiTimeout;

  @override
  Future<WikiSummary?> fetchWikiSummary(Map<String, String> tags) async =>
      const WikiSummary(
        title: 'Sharma Hotel',
        extract: 'A landmark restaurant on MG Road, Pune, open since 1962.',
        language: 'en',
        url: 'https://en.wikipedia.org/wiki/Sharma_Hotel',
      );
}

/// In-memory bookmark seam: no plugin channel, deterministic golden.
class _MemoryBookmarkStorage implements BookmarkStorage {
  @override
  Future<String?> read() async => null;

  @override
  Future<void> write(String encoded) async {}
}
