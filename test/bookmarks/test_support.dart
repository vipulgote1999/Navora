import 'package:navora/features/bookmarks/data/bookmark_store.dart';
import 'package:latlong2/latlong.dart';
import 'package:navora/shared/models/bookmark.dart';

/// In-memory [BookmarkStorage] for the bookmark widget/unit tests.
class MemoryBookmarkStorage implements BookmarkStorage {
  String? raw;
  bool failWrites = false;

  MemoryBookmarkStorage([this.raw]);

  @override
  Future<String?> read() async => raw;

  @override
  Future<void> write(String encoded) async {
    if (failWrites) throw StateError('write failed');
    raw = encoded;
  }
}

DateTime _at(int ms) => DateTime.fromMillisecondsSinceEpoch(ms);

Bookmark bookmark(
  String id, {
  String? name,
  double lat = 18.6545,
  double lng = 73.9412,
  String? collectionId,
  String? tripId,
  BookmarkIcon icon = BookmarkIcon.star,
  BookmarkColor color = BookmarkColor.red,
  int createdMs = 1000,
}) =>
    Bookmark(
      id: id,
      name: name ?? 'Bookmark $id',
      lat: lat,
      lng: lng,
      osmType: 'node',
      osmId: 100 + id.hashCode.abs() % 1000,
      color: color,
      icon: icon,
      collectionId: collectionId,
      note: 'note $id',
      tripId: tripId,
      createdAt: _at(createdMs),
    );

BookmarkCollection collection(String id,
        {String? name, BookmarkColor color = BookmarkColor.blue}) =>
    BookmarkCollection(
      id: id,
      name: name ?? 'Collection $id',
      color: color,
      createdAt: _at(1000),
    );

SavedRoute savedRoute(String id,
        {String? name, String mode = 'foot', List<LatLng>? waypoints}) =>
    SavedRoute(
      id: id,
      name: name ?? 'Route $id',
      origin: const LatLng(18.6545, 73.9412),
      destination: const LatLng(18.5204, 73.8567),
      waypoints: waypoints ?? const [LatLng(18.6000, 73.9000)],
      mode: mode,
      createdAt: _at(1000),
    );

BookmarkState sampleState({
  List<Bookmark>? bookmarks,
  List<BookmarkCollection>? collections,
  List<SavedRoute>? routes,
}) =>
    BookmarkState(
      bookmarks: bookmarks ?? [bookmark('a'), bookmark('b', createdMs: 2000)],
      collections: collections ?? [collection('c1', name: 'Food')],
      routes: routes ?? [savedRoute('r1', name: 'Home run')],
    );
