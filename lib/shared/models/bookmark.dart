import 'package:latlong2/latlong.dart';

/// Local bookmarks / favorites for Navora (W1-3).
///
/// Plain Dart (no Flutter imports): the model is persisted as versioned JSON
/// in shared_preferences and unit-tested without a widget tree. Decoding is
/// deliberately TOLERANT — unknown fields are ignored, malformed rows are
/// dropped, and nothing is fabricated (a stored `osmId` of null stays null).
/// That is the charter §3.3 graceful-degradation rule for local data.

/// Current stored schema version. Bump on any incompatible JSON change.
///
/// A payload written by a NEWER app version (`schema > bookmarkSchemaVersion`)
/// is treated as unreadable (empty state) rather than half-parsed — the store
/// must never silently reinterpret fields it does not understand.
const int bookmarkSchemaVersion = 1;

/// Caps that keep the prefs payload bounded (shared_preferences is not a DB).
const int maxBookmarks = 500;
const int maxCollections = 50;
const int maxSavedRoutes = 50;

/// Text caps (characters, trimmed on decode and on save).
const int maxBookmarkNameLength = 120;
const int maxBookmarkNoteLength = 500;
const int maxCollectionNameLength = 80;
const int maxSavedRouteNameLength = 120;

/// Saved routes keep at most the 3 intermediate stops the router accepts
/// (OSRM path segment cap — see `maxWaypoints` in route_providers.dart).
const int maxSavedRouteWaypoints = 3;

/// Valid travel modes for a saved route, in `RouteMode.name` form.
/// Stored as a string so this shared model does not import feature code.
const Set<String> savedRouteModes = {'drive', 'bike', 'foot'};

/// Default route mode when a stored value is unknown (honest fallback).
const String savedRouteDefaultMode = 'drive';

/// Bookmark color token. The UI maps tokens to Material colors; the JSON
/// keeps the stable enum [name], so palettes can change without migration.
enum BookmarkColor { red, orange, yellow, green, blue, purple, grey }

extension BookmarkColorLabel on BookmarkColor {
  /// Accessible text label (used by the color picker + row semantics).
  String get label => switch (this) {
        BookmarkColor.red => 'Red',
        BookmarkColor.orange => 'Orange',
        BookmarkColor.yellow => 'Yellow',
        BookmarkColor.green => 'Green',
        BookmarkColor.blue => 'Blue',
        BookmarkColor.purple => 'Purple',
        BookmarkColor.grey => 'Grey',
      };
}

/// Bookmark icon token (see [BookmarkColorLabel] for the same rationale).
enum BookmarkIcon { star, home, work, food, fuel, park, camera, flag }

extension BookmarkIconLabel on BookmarkIcon {
  /// Accessible text label (used by the icon picker + row semantics).
  String get label => switch (this) {
        BookmarkIcon.star => 'Star',
        BookmarkIcon.home => 'Home',
        BookmarkIcon.work => 'Work',
        BookmarkIcon.food => 'Food',
        BookmarkIcon.fuel => 'Fuel',
        BookmarkIcon.park => 'Park',
        BookmarkIcon.camera => 'Camera',
        BookmarkIcon.flag => 'Flag',
      };
}

/// Sort order for the bookmarks list (deterministic; see [sortBookmarks]).
enum BookmarkSort { name, created, distance }

/// A place the user saved, optionally in a collection and/or trip scope.
///
/// [osmType]/[osmId] are set only when the bookmark came from an OSM POI (or
/// a place sheet that knows its identity); a map-coordinate bookmark leaves
/// them null. [tripId] makes the bookmark a trip-scoped favorite (W1-3
/// convoy differentiator); null means "not trip scoped".
class Bookmark {
  final String id;
  final String name;
  final double lat;
  final double lng;
  final String? osmType;
  final int? osmId;
  final BookmarkColor color;
  final BookmarkIcon icon;
  final String? collectionId;
  final String note;
  final String? tripId;
  final DateTime createdAt;

  Bookmark({
    required this.id,
    required this.name,
    required this.lat,
    required this.lng,
    this.osmType,
    this.osmId,
    this.color = BookmarkColor.red,
    this.icon = BookmarkIcon.star,
    this.collectionId,
    this.note = '',
    this.tripId,
    DateTime? createdAt,
  }) : createdAt = createdAt ?? DateTime.now();

  /// Field-level validity (store refuses to persist anything invalid).
  bool get isValid =>
      id.trim().isNotEmpty &&
      name.trim().isNotEmpty &&
      lat.isFinite &&
      lng.isFinite &&
      lat.abs() <= 90 &&
      lng.abs() <= 180;

  /// Rough map distance from [from] in metres (row captions + distance sort).
  double distanceFrom(LatLng from) =>
      const Distance().as(LengthUnit.Meter, from, LatLng(lat, lng));

  Bookmark copyWith({
    String? id,
    String? name,
    double? lat,
    double? lng,
    Object? osmType = _unset,
    Object? osmId = _unset,
    BookmarkColor? color,
    BookmarkIcon? icon,
    Object? collectionId = _unset,
    String? note,
    Object? tripId = _unset,
    DateTime? createdAt,
  }) {
    return Bookmark(
      id: id ?? this.id,
      name: name ?? this.name,
      lat: lat ?? this.lat,
      lng: lng ?? this.lng,
      osmType: identical(osmType, _unset) ? this.osmType : osmType as String?,
      osmId: identical(osmId, _unset) ? this.osmId : osmId as int?,
      color: color ?? this.color,
      icon: icon ?? this.icon,
      collectionId: identical(collectionId, _unset)
          ? this.collectionId
          : collectionId as String?,
      note: note ?? this.note,
      tripId: identical(tripId, _unset) ? this.tripId : tripId as String?,
      createdAt: createdAt ?? this.createdAt,
    );
  }

  Map<String, Object?> toJson() => {
        'id': id,
        'name': name,
        'lat': lat,
        'lng': lng,
        'osmType': osmType,
        'osmId': osmId,
        'color': color.name,
        'icon': icon.name,
        'collectionId': collectionId,
        'note': note,
        'tripId': tripId,
        'createdAt': createdAt.millisecondsSinceEpoch,
      };

  /// Parses one stored bookmark; null when the row is unusable (never throws).
  static Bookmark? fromJson(dynamic json) {
    if (json is! Map) return null;
    final map = json.cast<Object?, Object?>();
    final id = _string(map['id'], maxLength: null);
    if (id == null || id.isEmpty) return null;
    final name = _string(map['name'], maxLength: maxBookmarkNameLength);
    if (name == null || name.isEmpty) return null;
    final lat = _finite(map['lat']);
    final lng = _finite(map['lng']);
    if (lat == null || lng == null) return null;
    if (lat.abs() > 90 || lng.abs() > 180) return null;
    return Bookmark(
      id: id,
      name: name,
      lat: lat,
      lng: lng,
      osmType: _string(map['osmType'], maxLength: 16),
      osmId: _int(map['osmId']),
      color: BookmarkColor.values.asNameMap()[map['color']] ??
          BookmarkColor.red,
      icon: BookmarkIcon.values.asNameMap()[map['icon']] ?? BookmarkIcon.star,
      collectionId: _string(map['collectionId'], maxLength: null),
      note: _string(map['note'], maxLength: maxBookmarkNoteLength) ?? '',
      tripId: _string(map['tripId'], maxLength: null),
      createdAt: _date(map['createdAt']),
    );
  }

  @override
  bool operator ==(Object other) {
    if (other is! Bookmark) return false;
    return other.id == id &&
        other.name == name &&
        other.lat == lat &&
        other.lng == lng &&
        other.osmType == osmType &&
        other.osmId == osmId &&
        other.color == color &&
        other.icon == icon &&
        other.collectionId == collectionId &&
        other.note == note &&
        other.tripId == tripId &&
        other.createdAt == createdAt;
  }

  @override
  int get hashCode => Object.hash(id, name, lat, lng, osmType, osmId, color,
      icon, collectionId, note, tripId, createdAt);

  @override
  String toString() => 'Bookmark($id, $name @ $lat,$lng)';
}

/// A user-visible bookmark collection ("Food", "Camp sites", ...).
///
/// [BookmarkCollection]s are ordered by their position in the stored list
/// (stable order: adding appends, editing keeps the index).
class BookmarkCollection {
  final String id;
  final String name;
  final BookmarkColor color;
  final DateTime createdAt;

  BookmarkCollection({
    required this.id,
    required this.name,
    this.color = BookmarkColor.blue,
    DateTime? createdAt,
  }) : createdAt = createdAt ?? DateTime.now();

  bool get isValid => id.trim().isNotEmpty && name.trim().isNotEmpty;

  BookmarkCollection copyWith({
    String? id,
    String? name,
    BookmarkColor? color,
    DateTime? createdAt,
  }) =>
      BookmarkCollection(
        id: id ?? this.id,
        name: name ?? this.name,
        color: color ?? this.color,
        createdAt: createdAt ?? this.createdAt,
      );

  Map<String, Object?> toJson() => {
        'id': id,
        'name': name,
        'color': color.name,
        'createdAt': createdAt.millisecondsSinceEpoch,
      };

  static BookmarkCollection? fromJson(dynamic json) {
    if (json is! Map) return null;
    final map = json.cast<Object?, Object?>();
    final id = _string(map['id'], maxLength: null);
    if (id == null || id.isEmpty) return null;
    final name = _string(map['name'], maxLength: maxCollectionNameLength);
    if (name == null || name.isEmpty) return null;
    return BookmarkCollection(
      id: id,
      name: name,
      color: BookmarkColor.values.asNameMap()[map['color']] ??
          BookmarkColor.blue,
      createdAt: _date(map['createdAt']),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is BookmarkCollection &&
      other.id == id &&
      other.name == name &&
      other.color == color &&
      other.createdAt == createdAt;

  @override
  int get hashCode => Object.hash(id, name, color, createdAt);
}

/// A route the user saved for later (routing.saved_routes parity).
///
/// [mode] is a `RouteMode.name` string ('drive' | 'bike' | 'foot'); the
/// preview maps it back, falling back to drive for unknown values.
class SavedRoute {
  final String id;
  final String name;
  final LatLng origin;
  final LatLng destination;
  final List<LatLng> waypoints;
  final String mode;
  final DateTime createdAt;

  SavedRoute({
    required this.id,
    required this.name,
    required this.origin,
    required this.destination,
    List<LatLng>? waypoints,
    this.mode = savedRouteDefaultMode,
    DateTime? createdAt,
  })  : waypoints = List<LatLng>.unmodifiable(
          (waypoints ?? const <LatLng>[])
              .take(maxSavedRouteWaypoints)
              .toList(growable: false),
        ),
        createdAt = createdAt ?? DateTime.now();

  bool get isValid =>
      id.trim().isNotEmpty && name.trim().isNotEmpty && _validPoint(origin) && _validPoint(destination);

  SavedRoute copyWith({
    String? id,
    String? name,
    LatLng? origin,
    LatLng? destination,
    List<LatLng>? waypoints,
    String? mode,
    DateTime? createdAt,
  }) =>
      SavedRoute(
        id: id ?? this.id,
        name: name ?? this.name,
        origin: origin ?? this.origin,
        destination: destination ?? this.destination,
        waypoints: waypoints ?? this.waypoints,
        mode: mode ?? this.mode,
        createdAt: createdAt ?? this.createdAt,
      );

  Map<String, Object?> toJson() => {
        'id': id,
        'name': name,
        'origin': _pointToJson(origin),
        'destination': _pointToJson(destination),
        'waypoints': [for (final p in waypoints) _pointToJson(p)],
        'mode': mode,
        'createdAt': createdAt.millisecondsSinceEpoch,
      };

  static SavedRoute? fromJson(dynamic json) {
    if (json is! Map) return null;
    final map = json.cast<Object?, Object?>();
    final id = _string(map['id'], maxLength: null);
    if (id == null || id.isEmpty) return null;
    final name = _string(map['name'], maxLength: maxSavedRouteNameLength);
    if (name == null || name.isEmpty) return null;
    final origin = _pointFromJson(map['origin']);
    final destination = _pointFromJson(map['destination']);
    if (origin == null || destination == null) return null;
    final rawWaypoints = map['waypoints'];
    final waypoints = <LatLng>[];
    if (rawWaypoints is List) {
      for (final raw in rawWaypoints) {
        if (waypoints.length >= maxSavedRouteWaypoints) break;
        final point = _pointFromJson(raw);
        if (point != null) waypoints.add(point);
      }
    }
    final modeName = map['mode'];
    final mode = modeName is String && savedRouteModes.contains(modeName)
        ? modeName
        : savedRouteDefaultMode;
    return SavedRoute(
      id: id,
      name: name,
      origin: origin,
      destination: destination,
      waypoints: waypoints,
      mode: mode,
      createdAt: _date(map['createdAt']),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is SavedRoute &&
      other.id == id &&
      other.name == name &&
      other.origin == origin &&
      other.destination == destination &&
      other.mode == mode &&
      other.createdAt == createdAt &&
      _listEquals(other.waypoints, waypoints);

  @override
  int get hashCode => Object.hash(id, name, origin, destination, mode,
      createdAt, Object.hashAll(waypoints));
}

/// Everything the local bookmark store owns: bookmarks, collections and
/// saved routes. Immutable snapshot; mutations go through BookmarkStore.
class BookmarkState {
  final List<Bookmark> bookmarks;
  final List<BookmarkCollection> collections;
  final List<SavedRoute> routes;

  const BookmarkState({
    required this.bookmarks,
    required this.collections,
    required this.routes,
  });

  /// Empty store (also the degraded state for corrupt/unreadable payloads).
  static const BookmarkState empty = BookmarkState(
    bookmarks: <Bookmark>[],
    collections: <BookmarkCollection>[],
    routes: <SavedRoute>[],
  );

  bool get isEmpty =>
      bookmarks.isEmpty && collections.isEmpty && routes.isEmpty;

  Map<String, Object?> toJson() => {
        'schema': bookmarkSchemaVersion,
        'bookmarks': [for (final b in bookmarks) b.toJson()],
        'collections': [for (final c in collections) c.toJson()],
        'routes': [for (final r in routes) r.toJson()],
      };

  /// Tolerant decode: drops unusable rows, ignores unknown fields, caps the
  /// lists and refuses a payload from a newer schema. Never throws.
  static BookmarkState fromJson(dynamic json) {
    if (json is! Map) return empty;
    final map = json.cast<Object?, Object?>();
    if (map.containsKey('schema')) {
      final schema = map['schema'];
      if (schema is! num || schema.toInt() > bookmarkSchemaVersion) {
        return empty;
      }
    }
    return BookmarkState(
      bookmarks: _decodeList<Bookmark>(
        map['bookmarks'],
        maxBookmarks,
        Bookmark.fromJson,
        (b) => b.id,
      ),
      collections: _decodeList<BookmarkCollection>(
        map['collections'],
        maxCollections,
        BookmarkCollection.fromJson,
        (c) => c.id,
      ),
      routes: _decodeList<SavedRoute>(
        map['routes'],
        maxSavedRoutes,
        SavedRoute.fromJson,
        (r) => r.id,
      ),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is BookmarkState &&
      _listEquals(other.bookmarks, bookmarks) &&
      _listEquals(other.collections, collections) &&
      _listEquals(other.routes, routes);

  @override
  int get hashCode => Object.hash(Object.hashAll(bookmarks),
      Object.hashAll(collections), Object.hashAll(routes));
}

// --- Pure helpers (sorting / scoping / ids) -------------------------------

/// Deterministic bookmark sort. Returns a new list; never mutates [items].
///
/// [BookmarkSort.distance] needs a [from] position; without one it falls back
/// to the name order (honest deterministic fallback, never a crash).
List<Bookmark> sortBookmarks(
  List<Bookmark> items,
  BookmarkSort sort, {
  LatLng? from,
}) {
  final out = List<Bookmark>.of(items);
  switch (sort) {
    case BookmarkSort.name:
      out.sort(_byName);
    case BookmarkSort.created:
      // Newest first ("Recently added"); ties fall back to name order.
      out.sort((a, b) {
        final byDate = b.createdAt.compareTo(a.createdAt);
        return byDate != 0 ? byDate : _byName(a, b);
      });
    case BookmarkSort.distance:
      if (from == null) {
        out.sort(_byName);
      } else {
        out.sort((a, b) {
          final byDistance = a.distanceFrom(from).compareTo(b.distanceFrom(from));
          return byDistance != 0 ? byDistance : _byName(a, b);
        });
      }
  }
  return out;
}

int _byName(Bookmark a, Bookmark b) {
  final byName = a.name.toLowerCase().compareTo(b.name.toLowerCase());
  return byName != 0 ? byName : a.id.compareTo(b.id);
}

/// Bookmarks scoped to one trip (the trip tab). Empty [tripId] => empty.
List<Bookmark> bookmarksForTrip(List<Bookmark> items, String tripId) {
  if (tripId.isEmpty) return const [];
  return [for (final b in items) if (b.tripId == tripId) b];
}

/// Bookmarks filed in [collectionId]; null means unfiled bookmarks.
List<Bookmark> bookmarksInCollection(List<Bookmark> items, String? collectionId) =>
    [for (final b in items) if (b.collectionId == collectionId) b];

/// New unique-ish ids for locally created records. Seconds/microseconds make
/// collisions practically impossible for a single user; the store still
/// dedupes by id if one ever happens.
String newBookmarkId([DateTime? now]) =>
    'bm-${(now ?? DateTime.now()).microsecondsSinceEpoch}';
String newCollectionId([DateTime? now]) =>
    'col-${(now ?? DateTime.now()).microsecondsSinceEpoch}';
String newSavedRouteId([DateTime? now]) =>
    'sr-${(now ?? DateTime.now()).microsecondsSinceEpoch}';

// --- Decode helpers -------------------------------------------------------

const Object _unset = Object();

bool _validPoint(LatLng point) =>
    point.latitude.isFinite &&
    point.longitude.isFinite &&
    point.latitude.abs() <= 90 &&
    point.longitude.abs() <= 180;

double? _finite(dynamic value) {
  if (value is num) {
    final d = value.toDouble();
    return d.isFinite ? d : null;
  }
  if (value is String) {
    final d = double.tryParse(value);
    return d != null && d.isFinite ? d : null;
  }
  return null;
}

int? _int(dynamic value) => value is num ? value.toInt() : null;

String? _string(dynamic value, {required int? maxLength}) {
  if (value is! String) return null;
  final trimmed = value.trim();
  if (trimmed.isEmpty) return '';
  if (maxLength != null && trimmed.length > maxLength) {
    return trimmed.substring(0, maxLength);
  }
  return trimmed;
}

DateTime _date(dynamic value) {
  final ms = value is num ? value.toInt() : null;
  if (ms == null || ms < 0) return DateTime.fromMillisecondsSinceEpoch(0);
  return DateTime.fromMillisecondsSinceEpoch(ms);
}

Map<String, Object?> _pointToJson(LatLng point) => {
      'lat': point.latitude,
      'lng': point.longitude,
    };

LatLng? _pointFromJson(dynamic json) {
  if (json is! Map) return null;
  final map = json.cast<Object?, Object?>();
  final lat = _finite(map['lat']);
  final lng = _finite(map['lng']);
  if (lat == null || lng == null) return null;
  final point = LatLng(lat, lng);
  return _validPoint(point) ? point : null;
}

List<T> _decodeList<T>(
  dynamic raw,
  int max,
  T? Function(dynamic) decode,
  String Function(T) idOf,
) {
  if (raw is! List) return <T>[];
  final out = <T>[];
  final seen = <String>{};
  for (final item in raw) {
    if (out.length >= max) break;
    final decoded = decode(item);
    if (decoded == null) continue;
    final id = idOf(decoded);
    if (id.isEmpty || !seen.add(id)) continue;
    out.add(decoded);
  }
  return List.unmodifiable(out);
}

bool _listEquals<T>(List<T> a, List<T> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
