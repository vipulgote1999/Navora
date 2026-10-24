import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navora/features/bookmarks/data/bookmark_store.dart';
import 'package:navora/features/bookmarks/providers/bookmark_providers.dart';
import 'package:navora/features/bookmarks/ui/bookmarks_screen.dart';
import 'package:navora/features/home/places/nominatim_lookup.dart';
import 'package:navora/features/home/places/place_details.dart';
import 'package:navora/features/home/places/place_poi.dart';
import 'package:navora/features/home/places/place_selection.dart';
import 'package:navora/features/home/places/wiki_repository.dart';
import 'package:navora/features/home/widgets/place_details_sheet.dart';
import 'package:navora/features/settings/keep_screen_on.dart';
import 'package:navora/features/settings/settings_providers.dart';
import 'package:navora/features/settings/settings_screen.dart';
import 'package:navora/features/tracks/data/track_models.dart';
import 'package:navora/features/tracks/data/track_store.dart';
import 'package:navora/features/tracks/providers/track_providers.dart';
import 'package:navora/features/tracks/ui/tracks_screen.dart';
import 'package:navora/features/navigation/voice/voice_guidance_controller.dart';
import 'package:navora/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../bookmarks/test_support.dart';

/// W2-4 accessibility sweep (charter §3.4 / plan card W2-4).
///
/// Renders every new W1/W2 surface at 2x text scale and asserts:
/// - no RenderFlex/overflow exception is reported while laying out + painting;
/// - every tappable semantics node has a >= 48 dp hit rect;
/// - every tappable node carries a spoken label/tooltip/value (icon-only
///   buttons included).

const double _minTarget = 48;

Future<void> _pumpSurface(
  WidgetTester t,
  ProviderContainer container,
  Widget home, {
  double scale = 2.0,
  Size logicalSize = const Size(412, 915),
}) async {
  t.view.physicalSize = logicalSize;
  t.view.devicePixelRatio = 1.0;
  addTearDown(() {
    t.view.resetPhysicalSize();
    t.view.resetDevicePixelRatio();
  });
  await t.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: home,
      ),
    ),
  );
  await t.pump();
  await t.pump(const Duration(milliseconds: 100));
  await t.pump(const Duration(milliseconds: 100));
  await t.pump(const Duration(milliseconds: 100));
}

/// Fails when layout/paint reported any overflow exception.
void _expectNoOverflow(WidgetTester t, String surface) {
  final errors = <Object>[];
  Object? error;
  while ((error = t.takeException()) != null) {
    errors.add(error!);
  }
  expect(errors, isEmpty, reason: '$surface overflowed at 2x text scale: $errors');
}

/// Walks the semantics tree and asserts 48 dp targets + labels.
void _expectSemanticsSweep(WidgetTester t, String surface) {
  // RenderView.owner exposes the live semantics tree without the deprecated
  // RendererBinding.pipelineOwner accessor.
  SemanticsNode? root;
  for (final view in t.binding.renderViews) {
    root = view.owner?.semanticsOwner?.rootSemanticsNode;
    if (root != null) break;
  }
  expect(root, isNotNull, reason: 'no semantics tree for $surface');

  final smallTargets = <String>[];
  final unlabelled = <String>[];
  void visit(SemanticsNode node) {
    final data = node.getSemanticsData();
    final tappable = data.hasAction(ui.SemanticsAction.tap) ||
        data.hasAction(ui.SemanticsAction.longPress);
    if (tappable) {
      final size = node.rect.size;
      final name = data.label.isNotEmpty
          ? data.label
          : (data.tooltip.isNotEmpty ? data.tooltip : '<unlabelled>');
      if (size.width + 0.5 < _minTarget || size.height + 0.5 < _minTarget) {
        smallTargets.add(
          '$name (${size.width.toStringAsFixed(1)}x'
          '${size.height.toStringAsFixed(1)})',
        );
      }
      final spoken = data.label.trim().isNotEmpty ||
          data.tooltip.trim().isNotEmpty ||
          data.value.trim().isNotEmpty ||
          data.hint.trim().isNotEmpty;
      if (!spoken) unlabelled.add('${node.rect}');
    }
    node.visitChildren((child) {
      visit(child);
      return true;
    });
  }

  visit(root!);
  expect(smallTargets, isEmpty,
      reason: '$surface has tap targets below 48 dp: $smallTargets');
  expect(unlabelled, isEmpty,
      reason: '$surface has unlabelled tap targets: $unlabelled');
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

class _FakeTts implements TtsAdapter {
  @override
  Future<bool> isAvailable() async => false;

  @override
  Future<bool> isLanguageAvailable(String language) async => false;

  @override
  Future<void> setLanguage(String language) async {}

  @override
  Future<void> setSpeechRate(double rate) async {}

  @override
  Future<void> speak(String text) async {}

  @override
  Future<void> flush() async {}
}

class _FakeWake implements ScreenWakeAdapter {
  @override
  Future<void> disable() async {}

  @override
  Future<void> enable() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('place details sheet at 2x', () {
    testWidgets('renders without overflow and passes the 48dp/label sweep',
        (t) async {
      final semantics = t.ensureSemantics();
      final container = ProviderContainer(overrides: [
        placeLookupProvider.overrideWithValue(_FakeLookup()),
        bookmarkStorageProvider.overrideWithValue(MemoryBookmarkStorage()),
        wikiRepositoryProvider.overrideWithValue(_FakeWiki()),
      ]);
      addTearDown(container.dispose);
      await _pumpSurface(
        t,
        container,
        Scaffold(
          body: SizedBox(
            width: 412,
            height: 915,
            child: PlaceDetailsSheetHost(
              poi: const PlacePoi(
                name: 'Sharma Hotel',
                lat: 18.65,
                lng: 73.94,
                kind: 'Restaurant',
                osmType: 'N',
                osmId: 123456,
                tags: {'wikipedia': 'en:Sharma Hotel'},
                wikipedia: 'en:Sharma Hotel',
              ),
              now: () => DateTime(2026, 10, 21, 12),
            ),
          ),
        ),
      );
      _expectNoOverflow(t, 'place details');
      _expectSemanticsSweep(t, 'place details');
      semantics.dispose();
    });
  });

  group('bookmarks screen at 2x', () {
    testWidgets('renders without overflow and passes the 48dp/label sweep',
        (t) async {
      final semantics = t.ensureSemantics();
      final storage = MemoryBookmarkStorage(
        encodeBookmarkPayload(sampleState()),
      );
      final container = ProviderContainer(overrides: [
        bookmarkStorageProvider.overrideWithValue(storage),
      ]);
      addTearDown(container.dispose);
      await _pumpSurface(t, container, const BookmarksScreen());
      _expectNoOverflow(t, 'bookmarks');
      _expectSemanticsSweep(t, 'bookmarks');
      semantics.dispose();
    });
  });

  group('settings screen at 2x', () {
    testWidgets('renders without overflow and passes the 48dp/label sweep',
        (t) async {
      final semantics = t.ensureSemantics();
      SharedPreferences.setMockInitialValues({});
      final container = ProviderContainer(overrides: [
        ttsAdapterProvider.overrideWithValue(_FakeTts()),
        screenWakeAdapterProvider.overrideWithValue(_FakeWake()),
      ]);
      addTearDown(container.dispose);
      await container.read(settingsProvider.notifier).load();
      await _pumpSurface(t, container, const SettingsScreen());
      _expectNoOverflow(t, 'settings');
      _expectSemanticsSweep(t, 'settings');
      semantics.dispose();
    });
  });

  group('tracks screen at 2x', () {
    testWidgets('renders without overflow and passes the 48dp/label sweep',
        (t) async {
      final semantics = t.ensureSemantics();
      SharedPreferences.setMockInitialValues({});
      final store = TrackStore();
      await store.save([
        Track.fromPoints(
          id: 'track_a',
          name: 'Morning Ride',
          points: [
            TrackPoint(
              lat: 18.6500,
              lng: 73.9400,
              speedMps: 6,
              time: DateTime.utc(2026, 10, 24, 6, 0, 0),
            ),
            TrackPoint(
              lat: 18.6550,
              lng: 73.9450,
              speedMps: 8,
              time: DateTime.utc(2026, 10, 24, 6, 0, 20),
            ),
          ],
        ),
      ]);
      final container = ProviderContainer(overrides: [
        trackStoreProvider.overrideWithValue(store),
      ]);
      addTearDown(container.dispose);
      await _pumpSurface(t, container, const TracksScreen());
      _expectNoOverflow(t, 'tracks');
      _expectSemanticsSweep(t, 'tracks');
      semantics.dispose();
    });
  });
}
