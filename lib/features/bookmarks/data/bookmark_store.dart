import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'package:navora/shared/models/bookmark.dart';
import 'package:navora/shared/services/telemetry.dart';

/// Raw JSON storage seam for the local bookmark store.
///
/// Production uses [PrefsBookmarkStorage]; tests inject an in-memory fake so
/// persistence, caps and corruption handling are unit-tested without the
/// shared_preferences plugin (and without a widget tree).
abstract class BookmarkStorage {
  Future<String?> read();
  Future<void> write(String encoded);
}

/// shared_preferences implementation. One versioned JSON string, no secrets.
class PrefsBookmarkStorage implements BookmarkStorage {
  /// Prefs key. The `v1` suffix tracks [bookmarkSchemaVersion]; a future
  /// incompatible format lands under a new key and migrates once.
  static const String storageKey = 'navora_bookmarks_v1';

  @override
  Future<String?> read() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(storageKey);
  }

  @override
  Future<void> write(String encoded) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(storageKey, encoded);
  }
}

/// Result of decoding a stored payload.
class DecodedBookmarkPayload {
  /// Best-effort state (empty when [corrupt]).
  final BookmarkState state;

  /// True when the stored text was unreadable/wrong-shaped. The store reports
  /// this once per load via telemetry and continues with an empty state.
  final bool corrupt;

  const DecodedBookmarkPayload(this.state, {required this.corrupt});
}

/// Pure payload decode. Never throws: corrupt text/shape degrades to an empty
/// state with [DecodedBookmarkPayload.corrupt] set.
DecodedBookmarkPayload decodeBookmarkPayload(String? raw) {
  if (raw == null || raw.trim().isEmpty) {
    return const DecodedBookmarkPayload(BookmarkState.empty,
        corrupt: false);
  }
  try {
    final decoded = jsonDecode(raw);
    final state = BookmarkState.fromJson(decoded);
    // Valid JSON but not our object shape is still corrupt (e.g. a bare list).
    return DecodedBookmarkPayload(state, corrupt: decoded is! Map);
  } catch (_) {
    return const DecodedBookmarkPayload(BookmarkState.empty, corrupt: true);
  }
}

/// Encodes the state with its schema version.
String encodeBookmarkPayload(BookmarkState state) => jsonEncode(state.toJson());

/// Offline-first store for bookmarks, collections and saved routes (W1-3).
///
/// All mutations are synchronous in memory and persisted best-effort: a
/// failed write keeps the in-memory state (the user still sees their change)
/// and reports telemetry — it never throws to the UI (charter §3.3).
/// Invalid records and over-cap payloads are refused rather than growing the
/// prefs blob without bound.
class BookmarkStore {
  BookmarkStore({
    required this.storage,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final BookmarkStorage storage;
  final DateTime Function() _clock;
  BookmarkState _state = BookmarkState.empty;

  /// Current in-memory snapshot (empty until [load] completes).
  BookmarkState get state => _state;

  /// Loads and decodes the stored payload. Corrupt/unreadable data degrades
  /// to [BookmarkState.empty] with exactly one telemetry event per load.
  Future<BookmarkState> load() async {
    String? raw;
    try {
      raw = await storage.read();
    } catch (_) {
      Telemetry.event('bookmark_store_corrupt', <String, Object?>{'bytes': 0});
      _state = BookmarkState.empty;
      return _state;
    }
    final decoded = decodeBookmarkPayload(raw);
    if (decoded.corrupt) {
      Telemetry.event('bookmark_store_corrupt', <String, Object?>{
        'bytes': raw?.length ?? 0,
      });
    }
    _state = decoded.state;
    return _state;
  }

  // --- Bookmarks ---------------------------------------------------------

  Future<BookmarkState> addBookmark(Bookmark bookmark) async {
    if (!bookmark.isValid) return _state;
    if (_state.bookmarks.length >= maxBookmarks) return _state;
    if (_state.bookmarks.any((b) => b.id == bookmark.id)) return _state;
    return _commit(BookmarkState(
      bookmarks: List.unmodifiable([..._state.bookmarks, bookmark]),
      collections: _state.collections,
      routes: _state.routes,
    ));
  }

  /// Replaces the bookmark with the same id (no-op when it is absent).
  Future<BookmarkState> updateBookmark(Bookmark bookmark) async {
    if (!bookmark.isValid) return _state;
    final index = _state.bookmarks.indexWhere((b) => b.id == bookmark.id);
    if (index < 0) return _state;
    final next = List<Bookmark>.of(_state.bookmarks)..[index] = bookmark;
    return _commit(BookmarkState(
      bookmarks: List.unmodifiable(next),
      collections: _state.collections,
      routes: _state.routes,
    ));
  }

  Future<BookmarkState> deleteBookmark(String id) async {
    if (!_state.bookmarks.any((b) => b.id == id)) return _state;
    return _commit(BookmarkState(
      bookmarks: List.unmodifiable(
          [for (final b in _state.bookmarks) if (b.id != id) b]),
      collections: _state.collections,
      routes: _state.routes,
    ));
  }

  /// Files [id] into [collectionId] (null = unfiled). Unknown ids are no-ops;
  /// an unknown collection id files the bookmark as unfiled (honest fallback
  /// instead of a dangling reference).
  Future<BookmarkState> moveBookmark(String id, String? collectionId) async {
    final index = _state.bookmarks.indexWhere((b) => b.id == id);
    if (index < 0) return _state;
    final target = collectionId != null &&
            _state.collections.any((c) => c.id == collectionId)
        ? collectionId
        : null;
    final moved = List<Bookmark>.of(_state.bookmarks)
      ..[index] = _state.bookmarks[index].copyWith(collectionId: target);
    return _commit(BookmarkState(
      bookmarks: List.unmodifiable(moved),
      collections: _state.collections,
      routes: _state.routes,
    ));
  }

  /// Upserts a place bookmark by OSM identity, so tapping Save twice from a
  /// place sheet updates one bookmark instead of duplicating it. Returns the
  /// stored bookmark, or null when the input is unusable (never throws).
  Future<Bookmark?> savePlace({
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
    final cleanName = _clip(name, maxBookmarkNameLength);
    if (cleanName.isEmpty) return null;
    final cleanNote = _clip(note, maxBookmarkNoteLength);
    final existing = _findByOsm(osmType, osmId);
    if (existing != null) {
      final updated = existing.copyWith(
        name: cleanName,
        lat: lat,
        lng: lng,
        note: cleanNote,
        tripId: tripId ?? existing.tripId,
        collectionId: collectionId ?? existing.collectionId,
      );
      if (!updated.isValid) return null;
      await updateBookmark(updated);
      return updated;
    }
    final bookmark = Bookmark(
      id: _newId(newBookmarkId),
      name: cleanName,
      lat: lat,
      lng: lng,
      osmType: osmType,
      osmId: osmId,
      color: color,
      icon: icon,
      collectionId:
          collectionId != null && _collectionExists(collectionId)
              ? collectionId
              : null,
      note: cleanNote,
      tripId: tripId,
      createdAt: _clock(),
    );
    if (!bookmark.isValid) return null;
    await addBookmark(bookmark);
    return _state.bookmarks.any((b) => b.id == bookmark.id) ? bookmark : null;
  }

  // --- Collections -------------------------------------------------------

  Future<BookmarkState> addCollection(BookmarkCollection collection) async {
    if (!collection.isValid) return _state;
    if (_state.collections.length >= maxCollections) return _state;
    if (_state.collections.any((c) => c.id == collection.id)) return _state;
    return _commit(BookmarkState(
      bookmarks: _state.bookmarks,
      collections:
          List.unmodifiable([..._state.collections, collection]),
      routes: _state.routes,
    ));
  }

  /// Replaces the collection in place (stable list order).
  Future<BookmarkState> updateCollection(BookmarkCollection collection) async {
    if (!collection.isValid) return _state;
    final index =
        _state.collections.indexWhere((c) => c.id == collection.id);
    if (index < 0) return _state;
    final next = List<BookmarkCollection>.of(_state.collections)
      ..[index] = collection;
    return _commit(BookmarkState(
      bookmarks: _state.bookmarks,
      collections: List.unmodifiable(next),
      routes: _state.routes,
    ));
  }

  /// Deletes a collection. Children are unfiled by default; pass
  /// [deleteBookmarks] to delete them explicitly (never both silently).
  Future<BookmarkState> deleteCollection(
    String id, {
    bool deleteBookmarks = false,
  }) async {
    if (!_state.collections.any((c) => c.id == id)) return _state;
    final collections = List<BookmarkCollection>.unmodifiable(
        [for (final c in _state.collections) if (c.id != id) c]);
    final bookmarks = deleteBookmarks
        ? List<Bookmark>.unmodifiable(
            [for (final b in _state.bookmarks) if (b.collectionId != id) b])
        : List<Bookmark>.unmodifiable([
            for (final b in _state.bookmarks)
              if (b.collectionId == id) b.copyWith(collectionId: null) else b,
          ]);
    return _commit(BookmarkState(
      bookmarks: bookmarks,
      collections: collections,
      routes: _state.routes,
    ));
  }

  // --- Saved routes ------------------------------------------------------

  Future<BookmarkState> addRoute(SavedRoute route) async {
    if (!route.isValid) return _state;
    if (_state.routes.length >= maxSavedRoutes) return _state;
    if (_state.routes.any((r) => r.id == route.id)) return _state;
    return _commit(BookmarkState(
      bookmarks: _state.bookmarks,
      collections: _state.collections,
      routes: List.unmodifiable([..._state.routes, route]),
    ));
  }

  Future<BookmarkState> deleteRoute(String id) async {
    if (!_state.routes.any((r) => r.id == id)) return _state;
    return _commit(BookmarkState(
      bookmarks: _state.bookmarks,
      collections: _state.collections,
      routes: List.unmodifiable(
          [for (final r in _state.routes) if (r.id != id) r]),
    ));
  }

  // --- Internals ---------------------------------------------------------

  Future<BookmarkState> _commit(BookmarkState next) async {
    _state = next;
    try {
      await storage.write(encodeBookmarkPayload(next));
    } catch (_) {
      Telemetry.event('bookmark_store_write_failed', <String, Object?>{
        'bookmarks': next.bookmarks.length,
      });
    }
    return _state;
  }

  bool _collectionExists(String id) =>
      _state.collections.any((c) => c.id == id);

  Bookmark? _findByOsm(String? osmType, int? osmId) {
    if (osmType == null || osmId == null) return null;
    for (final bookmark in _state.bookmarks) {
      if (bookmark.osmType == osmType && bookmark.osmId == osmId) {
        return bookmark;
      }
    }
    return null;
  }

  /// Generates an id, appending a counter if the clock lands on a duplicate.
  String _newId(String Function(DateTime) generator) {
    var candidate = generator(_clock());
    var suffix = 0;
    while (_state.bookmarks.any((b) => b.id == candidate) ||
        _state.collections.any((c) => c.id == candidate) ||
        _state.routes.any((r) => r.id == candidate)) {
      candidate = '${generator(_clock())}-${++suffix}';
    }
    return candidate;
  }

  static String _clip(String value, int maxLength) {
    final trimmed = value.trim();
    if (trimmed.length <= maxLength) return trimmed;
    return trimmed.substring(0, maxLength);
  }
}
