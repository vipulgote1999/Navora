import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:navora/features/bookmarks/data/bookmark_store.dart';
import 'package:navora/shared/models/bookmark.dart';
import 'package:navora/shared/services/telemetry.dart';

/// In-memory [BookmarkStorage] so the tests never touch the plugin/prefs.
class _MemoryStorage implements BookmarkStorage {
  String? raw;
  bool failWrites = false;
  bool failReads = false;

  _MemoryStorage([this.raw]);

  @override
  Future<String?> read() async {
    if (failReads) throw StateError('read failed');
    return raw;
  }

  @override
  Future<void> write(String encoded) async {
    if (failWrites) throw StateError('write failed');
    raw = encoded;
  }
}

Bookmark _bookmark(String id, {String? collectionId, String? tripId}) =>
    Bookmark(
      id: id,
      name: 'Bookmark $id',
      lat: 18.6545,
      lng: 73.9412,
      collectionId: collectionId,
      tripId: tripId,
      createdAt: DateTime.fromMillisecondsSinceEpoch(1700000000000),
    );

BookmarkStore _store(_MemoryStorage storage) => BookmarkStore(
      storage: storage,
      clock: () => DateTime.fromMillisecondsSinceEpoch(1700000000000),
    );

void main() {
  late TelemetrySink originalSink;
  late List<(String, Map<String, Object?>)> events;

  setUp(() {
    originalSink = Telemetry.sink;
    events = [];
    Telemetry.sink = (name, fields) => events.add((name, fields));
  });

  tearDown(() {
    Telemetry.sink = originalSink;
  });

  test('add/edit/delete/move persist across a store reload', () async {
    final storage = _MemoryStorage();
    final store = _store(storage);

    await store.load();
    expect(store.state, BookmarkState.empty);

    await store.addCollection(BookmarkCollection(
      id: 'col-1',
      name: 'Food',
      color: BookmarkColor.orange,
      createdAt: DateTime.fromMillisecondsSinceEpoch(1700000000000),
    ));
    await store.addBookmark(_bookmark('bm-1'));
    await store.addBookmark(_bookmark('bm-2'));
    expect(store.state.bookmarks, hasLength(2));

    await store.updateBookmark(_bookmark('bm-1').copyWith(name: 'Renamed'));
    await store.moveBookmark('bm-1', 'col-1');
    await store.deleteBookmark('bm-2');

    // Reload from the same bytes: a real restart.
    final reloaded = _store(storage);
    await reloaded.load();
    expect(reloaded.state.bookmarks, hasLength(1));
    final kept = reloaded.state.bookmarks.single;
    expect(kept.id, 'bm-1');
    expect(kept.name, 'Renamed');
    expect(kept.collectionId, 'col-1');
    expect(reloaded.state.collections.map((c) => c.id), ['col-1']);
  });

  test('collections CRUD keeps stable order and never orphans silently',
      () async {
    final storage = _MemoryStorage();
    final store = _store(storage);
    await store.load();

    DateTime at(int ms) => DateTime.fromMillisecondsSinceEpoch(ms);
    await store.addCollection(BookmarkCollection(
        id: 'c1', name: 'One', createdAt: at(1)));
    await store.addCollection(BookmarkCollection(
        id: 'c2', name: 'Two', createdAt: at(2)));
    await store.addCollection(BookmarkCollection(
        id: 'c3', name: 'Three', createdAt: at(3)));
    expect(store.state.collections.map((c) => c.id), ['c1', 'c2', 'c3']);

    // Editing a collection updates in place (stable order).
    await store.updateCollection(BookmarkCollection(
        id: 'c2', name: 'Two renamed', createdAt: at(2)));
    expect(store.state.collections.map((c) => c.id), ['c1', 'c2', 'c3']);
    expect(store.state.collections[1].name, 'Two renamed');

    // Deleting a collection unfiles its children by default (explicit choice:
    // keep the bookmarks, drop the container).
    await store.addBookmark(_bookmark('bm-c2', collectionId: 'c2'));
    await store.deleteCollection('c2');
    expect(store.state.collections.map((c) => c.id), ['c1', 'c3']);
    expect(store.state.bookmarks.single.collectionId, isNull);

    // Explicit choice the other way: delete this collection's children, while
    // bookmarks unfiled by the earlier delete survive.
    await store.addBookmark(_bookmark('bm-c3', collectionId: 'c3'));
    await store.deleteCollection('c3', deleteBookmarks: true);
    expect(store.state.collections.map((c) => c.id), ['c1']);
    expect(store.state.bookmarks.map((b) => b.id), ['bm-c2']);
  });

  test('deleting an absent id is a no-op that never throws', () async {
    final store = _store(_MemoryStorage());
    await store.load();
    await store.addBookmark(_bookmark('bm-1'));
    expect(await store.deleteBookmark('missing'), store.state);
    expect(await store.moveBookmark('missing', null), store.state);
    expect(await store.deleteCollection('missing'), store.state);
    expect(await store.deleteRoute('missing'), store.state);
    expect(store.state.bookmarks, hasLength(1));
  });

  test('corrupt JSON loads as empty state and reports telemetry once',
      () async {
    final storage = _MemoryStorage('{not json at all');
    final store = _store(storage);
    final state = await store.load();
    expect(state, BookmarkState.empty);
    expect(store.state, BookmarkState.empty);
    expect(
      events.where((e) => e.$1 == 'bookmark_store_corrupt'),
      hasLength(1),
    );
  });

  test('an unreadable storage degrades to empty and reports once', () async {
    final storage = _MemoryStorage()..failReads = true;
    final store = _store(storage);
    expect(await store.load(), BookmarkState.empty);
    expect(
      events.where((e) => e.$1 == 'bookmark_store_corrupt'),
      hasLength(1),
    );
  });

  test('oversized payloads are capped and trimmed safely', () async {
    final storage = _MemoryStorage();
    final store = _store(storage);
    await store.load();

    // Over-cap adds are rejected rather than growing the payload forever.
    for (var i = 0; i < maxBookmarks + 5; i++) {
      await store.addBookmark(_bookmark('bm-$i'));
    }
    expect(store.state.bookmarks, hasLength(maxBookmarks));

    for (var i = 0; i < maxCollections + 5; i++) {
      await store.addCollection(BookmarkCollection(
        id: 'c-$i',
        name: 'C$i',
        createdAt: DateTime.fromMillisecondsSinceEpoch(i),
      ));
    }
    expect(store.state.collections, hasLength(maxCollections));

    // A payload already over the cap (e.g. written by an older build) is
    // bounded on decode too.
    final oversized = BookmarkState(
      bookmarks: [for (var i = 0; i < maxBookmarks + 10; i++) _bookmark('x-$i')],
      collections: const [],
      routes: const [],
    );
    final capped = BookmarkState.fromJson(oversized.toJson());
    expect(capped.bookmarks, hasLength(maxBookmarks));
  });

  test('mutations survive a failing write (memory stays honest)', () async {
    final storage = _MemoryStorage()..failWrites = true;
    final store = _store(storage);
    await store.load();
    await store.addBookmark(_bookmark('bm-1'));
    expect(store.state.bookmarks, hasLength(1));
    expect(store.state.bookmarks.single.id, 'bm-1');
    // Persist failure is silent, never thrown to the UI.
    expect(events.where((e) => e.$1 == 'bookmark_store_write_failed'),
        hasLength(1));
  });

  test('savePlace upserts OSM places instead of duplicating them', () async {
    final store = _store(_MemoryStorage());
    await store.load();
    final first = await store.savePlace(
      name: 'Alandi',
      lat: 18.6777,
      lng: 73.8989,
      osmType: 'node',
      osmId: 42,
    );
    expect(first, isNotNull);
    expect(store.state.bookmarks, hasLength(1));

    final second = await store.savePlace(
      name: 'Alandi (renamed)',
      lat: 18.6777,
      lng: 73.8989,
      osmType: 'node',
      osmId: 42,
    );
    expect(second!.id, first!.id);
    expect(store.state.bookmarks, hasLength(1));
    expect(store.state.bookmarks.single.name, 'Alandi (renamed)');

    final different = await store.savePlace(
      name: 'Another place',
      lat: 18.6,
      lng: 73.8,
      osmType: 'node',
      osmId: 43,
    );
    expect(different!.id, isNot(first.id));
    expect(store.state.bookmarks, hasLength(2));
  });

  test('invalid bookmarks are rejected without throwing', () async {
    final store = _store(_MemoryStorage());
    await store.load();
    await store.addBookmark(
      Bookmark(id: '', name: 'no id', lat: 18.5, lng: 73.9),
    );
    await store.addBookmark(
      Bookmark(id: 'bm-bad', name: '', lat: 18.5, lng: 73.9),
    );
    await store.addBookmark(
      Bookmark(id: 'bm-lat', name: 'bad', lat: 200, lng: 73.9),
    );
    expect(store.state.bookmarks, isEmpty);
  });

  test('saved routes CRUD round-trips through the storage', () async {
    final storage = _MemoryStorage();
    final store = _store(storage);
    await store.load();
    final route = SavedRoute(
      id: 'sr-1',
      name: 'Home run',
      origin: const LatLng(18.65, 73.94),
      destination: const LatLng(18.52, 73.85),
      waypoints: const [LatLng(18.60, 73.90)],
      mode: 'bike',
      createdAt: DateTime.fromMillisecondsSinceEpoch(1700000000000),
    );
    await store.addRoute(route);
    final reloaded = _store(storage);
    await reloaded.load();
    expect(reloaded.state.routes, hasLength(1));
    expect(reloaded.state.routes.single, route);
    await reloaded.deleteRoute('sr-1');
    expect(reloaded.state.routes, isEmpty);
  });
}
