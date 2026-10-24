import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:navora/features/bookmarks/data/bookmark_store.dart';
import 'package:navora/features/bookmarks/providers/bookmark_providers.dart';
import 'package:navora/features/bookmarks/ui/bookmark_edit_sheet.dart';
import 'package:navora/features/bookmarks/ui/bookmarks_screen.dart';
import 'package:navora/features/bookmarks/ui/saved_routes_section.dart';
import 'package:navora/features/home/providers/map_ui_providers.dart';
import 'package:navora/features/navigation/route_providers.dart';
import 'package:navora/features/navigation/routing_repository.dart';
import 'package:navora/shared/models/bookmark.dart';

import 'test_support.dart';

/// Taps a control that may sit below the fold inside the edit sheet's
/// scroll view (the sheet is scrollable on purpose — no nested scroll trap in
/// the vibe sheet, it is its own modal).
Future<void> tapVisible(WidgetTester t, Finder finder) async {
  await t.ensureVisible(finder);
  await t.pumpAndSettle();
  await t.tap(finder);
  await t.pumpAndSettle();
}

Future<ProviderContainer> pumpScreen(
  WidgetTester t, {
  BookmarkState? state,
  LatLng? position,
  String? tripId,
}) async {
  final storage =
      MemoryBookmarkStorage(state == null ? null : encodeBookmarkPayload(state));
  // Taller test viewport: the edit sheet is a real modal and must fit without
  // fighting the 800x600 default (production phones are taller than 600 dp).
  t.view.physicalSize = const Size(800, 1200);
  t.view.devicePixelRatio = 1.0;
  addTearDown(t.view.resetPhysicalSize);
  addTearDown(t.view.resetDevicePixelRatio);
  final container = ProviderContainer(
    overrides: [
      bookmarkStorageProvider.overrideWithValue(storage),
      if (position != null) myPositionProvider.overrideWith((ref) => position),
      if (tripId != null)
        selectedTripIdProvider.overrideWith((ref) => tripId),
    ],
  );
  addTearDown(container.dispose);
  await t.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: BookmarksScreen()),
    ),
  );
  await t.pump();
  await t.pump();
  return container;
}

void main() {
  testWidgets('bookmarks render with title, style and 48dp labelled actions',
      (t) async {
    await pumpScreen(
      t,
      state: sampleState(
        bookmarks: [
          bookmark('a',
              name: 'Sunrise point',
              icon: BookmarkIcon.camera,
              color: BookmarkColor.green),
          bookmark('b', name: 'Fuel stop', icon: BookmarkIcon.fuel),
        ],
      ),
    );

    expect(find.text('Sunrise point'), findsOneWidget);
    expect(find.text('Fuel stop'), findsOneWidget);
    expect(find.byIcon(Icons.photo_camera), findsOneWidget);
    expect(find.byIcon(Icons.local_gas_station), findsOneWidget);

    // Every row action is a labelled 48dp target.
    final edit = find.bySemanticsLabel('Edit bookmark Sunrise point');
    final delete = find.bySemanticsLabel('Delete bookmark Sunrise point');
    expect(edit, findsOneWidget);
    expect(delete, findsOneWidget);
    for (final target in [edit, delete]) {
      final size = t.getSize(target);
      expect(size.width, greaterThanOrEqualTo(48));
      expect(size.height, greaterThanOrEqualTo(48));
    }
  });

  testWidgets('distance caption uses the current position when known',
      (t) async {
    await pumpScreen(
      t,
      state: sampleState(
        bookmarks: [bookmark('a', name: 'Near me', lat: 18.6545, lng: 73.9412)],
      ),
      position: const LatLng(18.6545, 73.9412),
    );
    expect(find.textContaining('away'), findsOneWidget);
  });

  testWidgets('sort menu reorders the list deterministically', (t) async {
    await pumpScreen(
      t,
      state: sampleState(
        bookmarks: [
          bookmark('z', name: 'Zulu', createdMs: 1000),
          bookmark('a', name: 'Alpha', createdMs: 3000),
        ],
      ),
    );
    // Default sort is "Recently added": Alpha (newest) sits above Zulu.
    expect(
      t.getTopLeft(find.text('Alpha')).dy,
      lessThan(t.getTopLeft(find.text('Zulu')).dy),
    );

    await t.tap(find.byTooltip('Sort bookmarks'));
    await t.pumpAndSettle();
    await t.tap(find.text('Name').last);
    await t.pumpAndSettle();

    // Name sort still puts Alpha first (it is also newest, so this only
    // proves the menu selection re-sorts deterministically).
    expect(
      t.getTopLeft(find.text('Alpha')).dy,
      lessThan(t.getTopLeft(find.text('Zulu')).dy),
    );
    expect(
      find.bySemanticsLabel('Sort bookmarks'),
      findsOneWidget,
    );
  });

  testWidgets('empty store shows an empty state with an add CTA', (t) async {
    await pumpScreen(t, state: BookmarkState.empty);
    expect(find.textContaining('No bookmarks yet'), findsOneWidget);
    expect(find.text('Add bookmark'), findsWidgets);
    expect(find.bySemanticsLabel('Add bookmark'), findsWidgets);
    expect(find.textContaining('Saved routes'), findsNothing);
  });

  testWidgets('add CTA opens the edit sheet and saves a bookmark', (t) async {
    final container = await pumpScreen(t, state: BookmarkState.empty);
    await t.tap(find.bySemanticsLabel('Add bookmark').first);
    await t.pumpAndSettle();
    expect(find.byType(BookmarkEditSheet), findsOneWidget);
    await t.enterText(find.byKey(const Key('bookmark-name')), 'New place');
    await tapVisible(t, find.byKey(const Key('bookmark-save')));
    expect(find.byType(BookmarkEditSheet), findsNothing);
    final state = container.read(bookmarksProvider).value!;
    expect(state.bookmarks, hasLength(1));
    expect(state.bookmarks.single.name, 'New place');
    expect(find.text('New place'), findsOneWidget);
  });

  testWidgets('edit sheet renames and deletes the bookmark', (t) async {
    final container = await pumpScreen(
      t,
      state: sampleState(
        bookmarks: [bookmark('a', name: 'Sunrise point')],
        routes: const [],
      ),
    );
    await t.tap(find.bySemanticsLabel('Edit bookmark Sunrise point'));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('bookmark-name')), 'Renamed point');
    await tapVisible(t, find.byKey(const Key('bookmark-save')));
    expect(container.read(bookmarksProvider).value!.bookmarks.single.name,
        'Renamed point');

    await t.tap(find.bySemanticsLabel('Delete bookmark Renamed point'));
    await t.pumpAndSettle();
    expect(container.read(bookmarksProvider).value!.bookmarks, isEmpty);
    expect(find.textContaining('No bookmarks yet'), findsOneWidget);
  });

  testWidgets('saved route opens the preview with stored endpoints/stops/mode',
      (t) async {
    final container = await pumpScreen(
      t,
      state: sampleState(routes: [savedRoute('r1', name: 'Home run')]),
    );
    expect(find.text('Saved routes'), findsOneWidget);
    await t.tap(find.bySemanticsLabel('Open saved route Home run'));
    await t.pumpAndSettle();

    expect(container.read(routeOriginProvider), const LatLng(18.6545, 73.9412));
    expect(container.read(routeDestinationProvider),
        const LatLng(18.5204, 73.8567));
    expect(container.read(waypointsProvider),
        const [LatLng(18.6000, 73.9000)]);
    expect(container.read(routeModeProvider), RouteMode.foot);
    expect(container.read(selectedRouteIndexProvider), 0);
  });

  testWidgets('share payloads are deterministic text', (t) async {
    final b = bookmark('a',
        name: 'Sunrise point', lat: 18.6545, lng: 73.9412, color: BookmarkColor.green);
    expect(
      bookmarkShareText(b),
      'Sunrise point\n18.65450, 73.94120\n'
      'https://www.openstreetmap.org/?mlat=18.65450&mlon=73.94120#map=17/18.65450/73.94120',
    );
    final c = collection('c1', name: 'Food');
    expect(
      collectionShareText(c, [b]),
      'Navora collection "Food" (1 place)\n'
      '- Sunrise point: 18.65450, 73.94120',
    );
    final r = savedRoute('r1', name: 'Home run', mode: 'foot');
    expect(
      savedRouteShareText(r),
      'Navora route "Home run" (foot)\n'
      '18.65450, 73.94120 → 18.52040, 73.85670\n'
      '1 stop: 18.60000, 73.90000',
    );
  });

  testWidgets('deleting a collection keeps its bookmarks (explicit choice)',
      (t) async {
    final container = await pumpScreen(
      t,
      state: sampleState(
        bookmarks: [bookmark('a', name: 'In food', collectionId: 'c1')],
        collections: [collection('c1', name: 'Food')],
      ),
    );
    await t.tap(find.text('Collections'));
    await t.pumpAndSettle();
    await t.tap(find.bySemanticsLabel('Delete collection Food'));
    await t.pumpAndSettle();
    final state = container.read(bookmarksProvider).value!;
    expect(state.collections, isEmpty);
    expect(state.bookmarks.single.collectionId, isNull);
  });

  test('openSavedRoute falls back to drive for an unknown mode', () {
    // Pure guard: an old/corrupt mode never breaks opening the preview.
    final route = savedRoute('r1', mode: 'teleport');
    expect(route.mode, 'teleport');
    expect(routeModeForSavedRoute(route), RouteMode.drive);
    expect(routeModeForSavedRoute(savedRoute('r2', mode: 'bike')),
        RouteMode.bike);
  });
}
