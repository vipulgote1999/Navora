import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:navora/shared/models/bookmark.dart';

/// W1-3 model contract: versioned, tolerant JSON. Unknown fields are ignored,
/// malformed rows are DROPPED (never thrown), and nothing is fabricated on
/// decode (a missing osmId stays null).
Bookmark _fullBookmark() => Bookmark(
      id: 'bm-1',
      name: 'Sunrise point',
      lat: 18.6545,
      lng: 73.9412,
      osmType: 'node',
      osmId: 123456,
      color: BookmarkColor.green,
      icon: BookmarkIcon.camera,
      collectionId: 'col-1',
      note: 'Best at 6am',
      tripId: 'trip-a',
      createdAt: DateTime.fromMillisecondsSinceEpoch(1700000000000),
    );

void main() {
  test('Bookmark JSON round-trip keeps every field', () {
    final bookmark = _fullBookmark();
    final json = bookmark.toJson();
    expect(json['osmType'], 'node');
    expect(json['osmId'], 123456);
    expect(json['tripId'], 'trip-a');
    final decoded = Bookmark.fromJson(json);
    expect(decoded, isNotNull);
    expect(decoded, bookmark);
  });

  test('Bookmark round-trips null osmId/tripId without inventing values', () {
    final bookmark = Bookmark(
      id: 'bm-2',
      name: 'Map center',
      lat: 18.5,
      lng: 73.9,
      color: BookmarkColor.red,
      icon: BookmarkIcon.star,
      createdAt: DateTime.fromMillisecondsSinceEpoch(1700000000000),
    );
    final json = bookmark.toJson();
    expect(json['osmType'], isNull);
    expect(json['osmId'], isNull);
    expect(json['tripId'], isNull);
    expect(json['collectionId'], isNull);
    final decoded = Bookmark.fromJson(json);
    expect(decoded, bookmark);
    expect(decoded!.osmType, isNull);
    expect(decoded.osmId, isNull);
    expect(decoded.tripId, isNull);
    expect(decoded.collectionId, isNull);
  });

  test('SavedRoute JSON round-trip keeps endpoints, stops and mode', () {
    final route = SavedRoute(
      id: 'sr-1',
      name: 'Wagholi to Bhosari',
      origin: const LatLng(18.6545, 73.9412),
      destination: const LatLng(18.5204, 73.8567),
      waypoints: const [
        LatLng(18.60, 73.90),
        LatLng(18.56, 73.88),
      ],
      mode: 'foot',
      createdAt: DateTime.fromMillisecondsSinceEpoch(1700000000000),
    );
    final decoded = SavedRoute.fromJson(route.toJson());
    expect(decoded, route);
    expect(decoded!.mode, 'foot');
    expect(decoded.waypoints, hasLength(2));
  });

  test('BookmarkState JSON carries the schema version and round-trips', () {
    final state = BookmarkState(
      bookmarks: [_fullBookmark()],
      collections: [
        BookmarkCollection(
          id: 'col-1',
          name: 'Food',
          color: BookmarkColor.orange,
          createdAt: DateTime.fromMillisecondsSinceEpoch(1700000000000),
        ),
      ],
      routes: [
        SavedRoute(
          id: 'sr-1',
          name: 'Home run',
          origin: const LatLng(18.65, 73.94),
          destination: const LatLng(18.52, 73.85),
          waypoints: const [],
          mode: 'drive',
          createdAt: DateTime.fromMillisecondsSinceEpoch(1700000000000),
        ),
      ],
    );
    final json = state.toJson();
    expect(json['schema'], bookmarkSchemaVersion);
    expect(json['bookmarks'], hasLength(1));
    expect(json['collections'], hasLength(1));
    expect(json['routes'], hasLength(1));
    expect(BookmarkState.fromJson(json), state);
  });

  test('unknown fields are ignored at every level', () {
    final json = <String, dynamic>{
      'schema': bookmarkSchemaVersion,
      'futureTopLevel': {'x': 1},
      'bookmarks': [
        {
          ..._fullBookmark().toJson(),
          'elevation': 1200,
          'photo': 'nope',
        }
      ],
      'collections': [
        {
          'id': 'col-1',
          'name': 'Food',
          'color': 'orange',
          'createdAt': 1700000000000,
          'futureField': true,
        }
      ],
      'routes': <dynamic>[],
    };
    final state = BookmarkState.fromJson(json);
    expect(state.bookmarks, hasLength(1));
    expect(state.bookmarks.single.name, 'Sunrise point');
    expect(state.collections.single.color, BookmarkColor.orange);
  });

  test('a future schema is not trusted (empty store, no throw)', () {
    final json = {
      'schema': bookmarkSchemaVersion + 1,
      'bookmarks': [_fullBookmark().toJson()],
    };
    expect(BookmarkState.fromJson(json), BookmarkState.empty);
    expect(BookmarkState.fromJson({'schema': 'nope'}), BookmarkState.empty);
  });

  test('malformed entries are dropped, not thrown', () {
    final state = BookmarkState.fromJson({
      'schema': bookmarkSchemaVersion,
      'bookmarks': [
        _fullBookmark().toJson(),
        {'id': '', 'name': 'no id', 'lat': 1, 'lng': 2},
        {'id': 'bm-x', 'name': '', 'lat': 1, 'lng': 2},
        {'id': 'bm-y', 'name': 'bad lat', 'lat': 200, 'lng': 2},
        'junk',
        null,
      ],
      'collections': [
        {'id': 'col-ok', 'name': 'Keep'},
        {'id': '', 'name': 'drop'},
      ],
      'routes': [
        {
          'id': 'sr-ok',
          'name': 'Keep route',
          'origin': {'lat': 18.65, 'lng': 73.94},
          'destination': {'lat': 18.52, 'lng': 73.85},
          'mode': 'drive',
        },
        {'id': 'sr-bad', 'name': 'no endpoints'},
      ],
    });
    expect(state.bookmarks, hasLength(1));
    expect(state.bookmarks.single.id, 'bm-1');
    expect(state.collections.map((c) => c.id), ['col-ok']);
    expect(state.routes.map((r) => r.id), ['sr-ok']);
  });

  test('unknown colors/icons/modes fall back to honest defaults', () {
    final bookmark = Bookmark.fromJson({
      'id': 'bm-3',
      'name': 'Weird',
      'lat': 18.5,
      'lng': 73.9,
      'color': 'rainbow',
      'icon': 'spaceship',
    });
    expect(bookmark!.color, BookmarkColor.red);
    expect(bookmark.icon, BookmarkIcon.star);
    final route = SavedRoute.fromJson({
      'id': 'sr-3',
      'name': 'Weird route',
      'origin': {'lat': 18.5, 'lng': 73.9},
      'destination': {'lat': 18.6, 'lng': 74.0},
      'mode': 'teleport',
    });
    expect(route!.mode, 'drive');
  });

  test('oversized text is trimmed on decode', () {
    final longName = 'x' * 400;
    final longNote = 'y' * 2000;
    final bookmark = Bookmark.fromJson({
      'id': 'bm-4',
      'name': longName,
      'lat': 18.5,
      'lng': 73.9,
      'note': longNote,
    });
    expect(bookmark!.name.length, lessThanOrEqualTo(maxBookmarkNameLength));
    expect(bookmark.note.length, lessThanOrEqualTo(maxBookmarkNoteLength));
  });

  test('duplicate ids collapse to the first occurrence', () {
    final first = _fullBookmark().toJson();
    final second = {...first, 'name': 'Copy'};
    final state = BookmarkState.fromJson({
      'schema': bookmarkSchemaVersion,
      'bookmarks': [first, second],
    });
    expect(state.bookmarks, hasLength(1));
    expect(state.bookmarks.single.name, 'Sunrise point');
  });

  test('sorting is deterministic (name, created, distance)', () {
    final a = Bookmark(
      id: 'a',
      name: 'Alpha',
      lat: 18.5000,
      lng: 73.8000,
      createdAt: DateTime.fromMillisecondsSinceEpoch(3000),
    );
    final b = Bookmark(
      id: 'b',
      name: 'Bravo',
      lat: 18.6500,
      lng: 73.9400,
      createdAt: DateTime.fromMillisecondsSinceEpoch(1000),
    );
    final c = Bookmark(
      id: 'c',
      name: 'Charlie',
      lat: 18.5200,
      lng: 73.8600,
      createdAt: DateTime.fromMillisecondsSinceEpoch(2000),
    );
    final byName = sortBookmarks([b, c, a], BookmarkSort.name);
    expect(byName.map((x) => x.name), ['Alpha', 'Bravo', 'Charlie']);
    // Newest first ("Recently added").
    final byCreated = sortBookmarks([b, c, a], BookmarkSort.created);
    expect(byCreated.map((x) => x.name), ['Alpha', 'Charlie', 'Bravo']);
    final byDistance = sortBookmarks(
      [b, c, a],
      BookmarkSort.distance,
      from: const LatLng(18.6545, 73.9412),
    );
    expect(byDistance.map((x) => x.name), ['Bravo', 'Charlie', 'Alpha']);
    // Distance without a position falls back to the name order (honest
    // deterministic fallback, never a crash).
    expect(
      sortBookmarks([b, c, a], BookmarkSort.distance).map((x) => x.name),
      ['Alpha', 'Bravo', 'Charlie'],
    );
  });

  test('trip scope helpers never leak across trips', () {
    Bookmark inTrip(String id, String trip) => Bookmark(
          id: id,
          name: id,
          lat: 18.5,
          lng: 73.9,
          tripId: trip,
        );
    final list = [
      inTrip('a1', 'trip-a'),
      inTrip('a2', 'trip-a'),
      inTrip('b1', 'trip-b'),
      Bookmark(id: 'free', name: 'free', lat: 18.5, lng: 73.9),
    ];
    expect(bookmarksForTrip(list, 'trip-a').map((b) => b.id), ['a1', 'a2']);
    expect(bookmarksForTrip(list, 'trip-b').map((b) => b.id), ['b1']);
    expect(bookmarksForTrip(list, 'trip-c'), isEmpty);
    // The all-bookmarks view is untouched by scoping.
    expect(list, hasLength(4));
  });
}
