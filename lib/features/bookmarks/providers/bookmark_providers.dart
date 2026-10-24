import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import 'package:navora/features/bookmarks/data/bookmark_store.dart';
import 'package:navora/shared/models/bookmark.dart';

/// Local bookmark stack for W1-3: a versioned-JSON store behind an
/// [AsyncNotifier], plus the derived lists the map and screens consume.

/// Raw storage seam. Production persists one versioned JSON string in
/// shared_preferences; tests override this with an in-memory fake.
final bookmarkStorageProvider =
    Provider<BookmarkStorage>((ref) => PrefsBookmarkStorage());

/// The local bookmark store (single instance for the container).
final bookmarkStoreProvider = Provider<BookmarkStore>((ref) {
  return BookmarkStore(storage: ref.watch(bookmarkStorageProvider));
});

/// Current sort order for the bookmarks list (UI state, not persisted: it is
/// a view preference, not user data).
final bookmarkSortProvider =
    StateProvider<BookmarkSort>((ref) => BookmarkSort.created);

/// Bookmarks/collections/routes state.
///
/// Mutations go through the store (offline-first, best-effort persistence) and
/// publish the new snapshot. A load/decode failure degrades to an empty state
/// with telemetry — the UI shows the honest empty state, never an exception.
class BookmarksNotifier extends AsyncNotifier<BookmarkState> {
  BookmarkStore get _store => ref.read(bookmarkStoreProvider);

  @override
  Future<BookmarkState> build() => _store.load();

  Future<BookmarkState> _apply(Future<BookmarkState> operation) async {
    final next = await operation;
    state = AsyncData(next);
    return next;
  }

  Future<BookmarkState> addBookmark(Bookmark bookmark) =>
      _apply(_store.addBookmark(bookmark));

  Future<BookmarkState> updateBookmark(Bookmark bookmark) =>
      _apply(_store.updateBookmark(bookmark));

  Future<BookmarkState> deleteBookmark(String id) =>
      _apply(_store.deleteBookmark(id));

  Future<BookmarkState> moveBookmark(String id, String? collectionId) =>
      _apply(_store.moveBookmark(id, collectionId));

  Future<BookmarkState> addCollection(BookmarkCollection collection) =>
      _apply(_store.addCollection(collection));

  Future<BookmarkState> updateCollection(BookmarkCollection collection) =>
      _apply(_store.updateCollection(collection));

  Future<BookmarkState> deleteCollection(String id,
          {bool deleteBookmarks = false}) =>
      _apply(_store.deleteCollection(id, deleteBookmarks: deleteBookmarks));

  Future<BookmarkState> addRoute(SavedRoute route) =>
      _apply(_store.addRoute(route));

  Future<BookmarkState> deleteRoute(String id) =>
      _apply(_store.deleteRoute(id));

  /// Saves/updates a place bookmark (deduped by OSM identity). Returns the
  /// stored record, or null when the input is unusable — never throws.
  Future<Bookmark?> savePlaceBookmark({
    required String name,
    required double lat,
    required double lng,
    String? osmType,
    int? osmId,
    String? tripId,
    String? collectionId,
    String note = '',
    BookmarkColor color = BookmarkColor.red,
    BookmarkIcon icon = BookmarkIcon.star,
  }) async {
    final saved = await _store.savePlace(
      name: name,
      lat: lat,
      lng: lng,
      osmType: osmType,
      osmId: osmId,
      tripId: tripId,
      collectionId: collectionId,
      note: note,
      color: color,
      icon: icon,
    );
    state = AsyncData(_store.state);
    return saved;
  }
}

/// Consumer entry point for the local bookmark stack.
final bookmarksProvider =
    AsyncNotifierProvider<BookmarksNotifier, BookmarkState>(
  BookmarksNotifier.new,
);

/// All bookmarks (empty while loading/failed). Map pins and trip tabs share
/// this list; the UI applies sorting/scope without re-reading the store.
final bookmarkPinsProvider = Provider<List<Bookmark>>((ref) {
  return ref.watch(bookmarksProvider).value?.bookmarks ?? const <Bookmark>[];
});

/// Collections in stable stored order (empty while loading).
final bookmarkCollectionsProvider = Provider<List<BookmarkCollection>>((ref) {
  return ref.watch(bookmarksProvider).value?.collections ??
      const <BookmarkCollection>[];
});

/// Saved routes, newest first (the section renders this order).
final savedRoutesProvider = Provider<List<SavedRoute>>((ref) {
  final routes =
      ref.watch(bookmarksProvider).value?.routes ?? const <SavedRoute>[];
  return List<SavedRoute>.unmodifiable(routes.reversed);
});

/// Bookmarks scoped to one trip (the trip favorites tab). Two trips never
/// see each other's bookmarks — the scope is an exact tripId match.
final tripBookmarksProvider =
    Provider.family<List<Bookmark>, String>((ref, String tripId) {
  return bookmarksForTrip(ref.watch(bookmarkPinsProvider), tripId);
});

/// Save seam for W1-1's place details sheet (and any other surface that
/// knows a place): creates/updates a bookmark and returns the stored record.
///
/// W1-1 only needs:
/// ```dart
/// await savePlaceBookmark(ref, name: place.name, lat: place.lat, lng: place.lng,
///     osmType: place.osmType, osmId: place.osmId);
/// ```
/// Trip-scoped favorites pass the active [tripId]. Never throws; null means the
/// place could not be saved (invalid name/coordinates).
Future<Bookmark?> savePlaceBookmark(
  WidgetRef ref, {
  required String name,
  required double lat,
  required double lng,
  String? osmType,
  int? osmId,
  String? tripId,
  String? collectionId,
  String note = '',
  BookmarkColor color = BookmarkColor.red,
  BookmarkIcon icon = BookmarkIcon.star,
}) {
  return ref.read(bookmarksProvider.notifier).savePlaceBookmark(
        name: name,
        lat: lat,
        lng: lng,
        osmType: osmType,
        osmId: osmId,
        tripId: tripId,
        collectionId: collectionId,
        note: note,
        color: color,
        icon: icon,
      );
}
