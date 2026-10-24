import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navora/features/bookmarks/data/bookmark_store.dart';
import 'package:navora/features/bookmarks/providers/bookmark_providers.dart';
import 'package:navora/features/bookmarks/ui/bookmarks_screen.dart';
import 'package:navora/features/home/providers/map_ui_providers.dart';
import 'package:navora/shared/models/bookmark.dart';

import 'test_support.dart';

ProviderContainer _containerWith(BookmarkState? state) {
  final storage =
      MemoryBookmarkStorage(state == null ? null : encodeBookmarkPayload(state));
  final container = ProviderContainer(
    overrides: [bookmarkStorageProvider.overrideWithValue(storage)],
  );
  addTearDown(container.dispose);
  return container;
}

void main() {
  test('a place saved from an active trip carries its tripId', () async {
    final container = _containerWith(null);
    await container.read(bookmarksProvider.future);
    final saved = await container
        .read(bookmarksProvider.notifier)
        .savePlaceBookmark(
          name: 'Camp site',
          lat: 18.6000,
          lng: 73.9000,
          tripId: 'trip-a',
        );
    expect(saved, isNotNull);
    expect(saved!.tripId, 'trip-a');
    expect(
      container.read(tripBookmarksProvider('trip-a')).map((b) => b.id),
      [saved.id],
    );
    // Other trips never see it.
    expect(container.read(tripBookmarksProvider('trip-b')), isEmpty);
    // The all-bookmarks view still contains it.
    expect(container.read(bookmarkPinsProvider), hasLength(1));
  });

  test('unscoping a bookmark keeps the all-bookmarks view intact', () async {
    final container = _containerWith(BookmarkState(
      bookmarks: [
        bookmark('a', name: 'Trip point', tripId: 'trip-a'),
        bookmark('b', name: 'Free point'),
      ],
      collections: const [],
      routes: const [],
    ));
    await container.read(bookmarksProvider.future);
    expect(container.read(tripBookmarksProvider('trip-a')), hasLength(1));

    final point = container.read(bookmarkPinsProvider)
        .firstWhere((b) => b.id == 'a');
    await container
        .read(bookmarksProvider.notifier)
        .updateBookmark(point.copyWith(tripId: null));

    // Trip tab loses it; the all view keeps both bookmarks.
    expect(container.read(tripBookmarksProvider('trip-a')), isEmpty);
    expect(container.read(bookmarkPinsProvider), hasLength(2));
  });

  test('two trips never leak bookmarks into each other', () async {
    final container = _containerWith(BookmarkState(
      bookmarks: [
        bookmark('a1', name: 'A one', tripId: 'trip-a'),
        bookmark('a2', name: 'A two', tripId: 'trip-a'),
        bookmark('b1', name: 'B one', tripId: 'trip-b'),
      ],
      collections: const [],
      routes: const [],
    ));
    await container.read(bookmarksProvider.future);
    expect(container.read(tripBookmarksProvider('trip-a')).map((b) => b.id),
        ['a1', 'a2']);
    expect(container.read(tripBookmarksProvider('trip-b')).map((b) => b.id),
        ['b1']);
    expect(container.read(tripBookmarksProvider('trip-c')), isEmpty);
    expect(container.read(bookmarkPinsProvider), hasLength(3));
  });

  testWidgets('the trip tab shows only the active trip favorites', (t) async {
    final storage = MemoryBookmarkStorage(encodeBookmarkPayload(BookmarkState(
      bookmarks: [
        bookmark('a1', name: 'Trip A point', tripId: 'trip-a'),
        bookmark('b1', name: 'Trip B point', tripId: 'trip-b'),
        bookmark('free', name: 'Free point'),
      ],
      collections: const [],
      routes: const [],
    )));
    t.view.physicalSize = const Size(800, 1200);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final container = ProviderContainer(overrides: [
      bookmarkStorageProvider.overrideWithValue(storage),
      selectedTripIdProvider.overrideWith((ref) => 'trip-a'),
    ]);
    addTearDown(container.dispose);
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: BookmarksScreen()),
      ),
    );
    await t.pump();
    await t.pump();

    await t.tap(find.text('Trip'));
    await t.pumpAndSettle();
    expect(find.text('Trip A point'), findsOneWidget);
    expect(find.text('Trip B point'), findsNothing);
    expect(find.text('Free point'), findsNothing);
  });
}
