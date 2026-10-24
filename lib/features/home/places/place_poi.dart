import 'package:latlong2/latlong.dart';

/// OSM detail tags kept on a pin — exactly the fields the place sheet renders.
///
/// Only tags present in the OSM payload are copied (never synthesised), so a
/// missing tag renders nothing (charter §3.2 — no fabricated data).
const poiDetailTagKeys = [
  'opening_hours',
  'phone',
  'contact:phone',
  'website',
  'contact:website',
  'contact:instagram',
  'contact:facebook',
  'cuisine',
  'wheelchair',
  'wikipedia',
  'wikidata',
  'brand',
  'operator',
];

/// Normalises Photon/Overpass OSM type tokens to `N`/`W`/`R`.
///
/// Accepts `N`, `node`, `way`, `relation`; anything else returns null.
String? normalizeOsmType(dynamic raw) {
  final value = raw?.toString().trim().toUpperCase();
  if (value == null || value.isEmpty) return null;
  switch (value) {
    case 'N':
    case 'NODE':
      return 'N';
    case 'W':
    case 'WAY':
      return 'W';
    case 'R':
    case 'RELATION':
      return 'R';
    default:
      return null;
  }
}

/// Picks the curated OSM detail tags out of [tags]; null when none exist.
Map<String, String>? poiDetailTagsFrom(Map<String, dynamic> tags) {
  final out = <String, String>{};
  for (final key in poiDetailTagKeys) {
    final value = tags[key]?.toString().trim();
    if (value != null && value.isNotEmpty) out[key] = value;
  }
  return out.isEmpty ? null : Map.unmodifiable(out);
}

/// Composes a human address from OSM `addr:*` tags; null when untagged.
String? poiAddressFromTags(Map<String, dynamic> tags) {
  String? part(String key) {
    final v = tags[key]?.toString().trim();
    return (v == null || v.isEmpty) ? null : v;
  }

  final street = part('addr:street');
  final number = part('addr:housenumber');
  final city = part('addr:city');
  final postcode = part('addr:postcode');
  final line = <String>[];
  if (street != null && number != null) {
    line.add('$number $street');
  } else if (street != null) {
    line.add(street);
  }
  if (city != null) line.add(city);
  if (postcode != null) line.add(postcode);
  return line.isEmpty ? null : line.join(', ');
}

/// Nearby place (POI) from OpenStreetMap, via Photon/Overpass.
///
/// Keyless and offline-safe: unnamed elements are dropped, results are
/// capped, and any transport failure surfaces as an empty list (never a
/// throw past the repository boundary).
class PlacePoi {
  final String name;
  final double lat;
  final double lng;

  /// Human kind label: `Restaurant`, `Cafe`, `Fuel`, `ATM`, `Shop`, …
  final String kind;

  /// Taxonomy category id when the pin came from a category search
  /// (`fuel`, `restaurant`, …). Null for raw Overpass pins.
  final String? categoryId;

  /// Material icon name from the taxonomy (`local_gas_station`, …).
  /// Null for raw Overpass pins, which derive the icon from [kind].
  final String? icon;

  /// Pin tint as `#RRGGBB` from the taxonomy. Null for raw Overpass pins.
  final String? color;

  /// OSM element type `N`/`W`/`R` (Photon `osm_type` / Overpass `type`).
  /// Null for dropped pins (no OSM element behind them).
  final String? osmType;

  /// OSM element id (Photon `osm_id` / Overpass `id`). Null for dropped pins.
  final int? osmId;

  /// Curated raw OSM tags backing the place sheet (see [poiDetailTagKeys]).
  final Map<String, String>? tags;

  /// Human address line (Photon street/city, OSM `addr:*`, or the reverse
  /// geocoded label for a dropped pin).
  final String? address;

  /// Wikipedia reference from tags (e.g. `en:Sharma Hotel`), if any.
  final String? wikipedia;

  /// Wikidata id from tags (e.g. `Q1234`), if any.
  final String? wikidata;

  const PlacePoi({
    required this.name,
    required this.lat,
    required this.lng,
    required this.kind,
    this.categoryId,
    this.icon,
    this.color,
    this.osmType,
    this.osmId,
    this.tags,
    this.address,
    this.wikipedia,
    this.wikidata,
  });

  /// A user-dropped pin: no OSM element, honest fallback label.
  ///
  /// [label] is the reverse-geocoded address when the lookup succeeded; it is
  /// stored as [address] so the sheet can show it (null = offline, and the
  /// sheet shows the plain `Dropped pin` title only).
  factory PlacePoi.droppedPin({
    required double lat,
    required double lng,
    String? label,
  }) {
    final resolved = label?.trim();
    return PlacePoi(
      name: 'Dropped pin',
      lat: lat,
      lng: lng,
      kind: 'Dropped pin',
      address: (resolved == null || resolved.isEmpty) ? null : resolved,
    );
  }

  /// True when the pin is backed by a real OSM element (details can be
  /// looked up by id).
  bool get hasOsmElement => osmType != null && osmId != null;

  /// Nominatim `osm_ids` token, e.g. `N123456`; empty when unknown.
  String get osmRef => hasOsmElement ? '$osmType$osmId' : '';

  PlacePoi copyWith({
    String? name,
    String? address,
    Map<String, String>? tags,
    String? wikipedia,
    String? wikidata,
  }) =>
      PlacePoi(
        name: name ?? this.name,
        lat: lat,
        lng: lng,
        kind: kind,
        categoryId: categoryId,
        icon: icon,
        color: color,
        osmType: osmType,
        osmId: osmId,
        tags: tags ?? this.tags,
        address: address ?? this.address,
        wikipedia: wikipedia ?? this.wikipedia,
        wikidata: wikidata ?? this.wikidata,
      );
}

/// Maps raw OSM tags to a short display kind. Unknown tags → `Place`.
String poiKindFromTags(Map<String, dynamic> tags) {
  final amenity = (tags['amenity'] as String?)?.toLowerCase();
  const amenityKinds = {
    'restaurant': 'Restaurant',
    'cafe': 'Cafe',
    'fast_food': 'Fast food',
    'fuel': 'Fuel',
    'hospital': 'Hospital',
    'pharmacy': 'Pharmacy',
    'atm': 'ATM',
    'bank': 'Bank',
    'school': 'School',
    'place_of_worship': 'Worship',
  };
  if (amenity != null && amenityKinds.containsKey(amenity)) {
    return amenityKinds[amenity]!;
  }
  final shop = tags['shop'] as String?;
  if (shop != null && shop.isNotEmpty) {
    return shop.length > 14
        ? 'Shop'
        : '${shop[0].toUpperCase()}${shop.substring(1)}';
  }
  final tourism = (tags['tourism'] as String?)?.toLowerCase();
  const tourismKinds = {
    'hotel': 'Hotel',
    'guest_house': 'Guest house',
    'attraction': 'Attraction',
    'museum': 'Museum',
  };
  if (tourism != null && tourismKinds.containsKey(tourism)) {
    return tourismKinds[tourism]!;
  }
  return 'Place';
}

/// Parses an Overpass JSON response into displayable POIs.
///
/// Pure function (no I/O) so it unit-tests without network. Caps at
/// [maxResults] to bound marker count on dense streets. OSM identity and the
/// curated detail tags are preserved for the place sheet.
List<PlacePoi> parsePois(Map<String, dynamic> json, {int maxResults = 60}) {
  final elements = json['elements'];
  if (elements is! List) return const [];
  final out = <PlacePoi>[];
  for (final e in elements) {
    if (out.length >= maxResults) break;
    if (e is! Map<String, dynamic>) continue;
    final tags = e['tags'];
    if (tags is! Map<String, dynamic>) continue;
    final name = (tags['name'] as String?)?.trim();
    if (name == null || name.isEmpty) continue;
    final lat = (e['lat'] as num?)?.toDouble();
    final lng = (e['lon'] as num?)?.toDouble();
    if (lat == null || lng == null) continue;
    final tagsMap = <String, dynamic>{
      for (final entry in tags.entries) entry.key: entry.value,
    };
    final wikipedia = (tagsMap['wikipedia'] as String?)?.trim();
    final wikidata = (tagsMap['wikidata'] as String?)?.trim();
    out.add(PlacePoi(
      name: name,
      lat: lat,
      lng: lng,
      kind: poiKindFromTags(tags),
      osmType: normalizeOsmType(e['type']),
      osmId: (e['id'] as num?)?.toInt(),
      tags: poiDetailTagsFrom(tagsMap),
      address: poiAddressFromTags(tagsMap),
      wikipedia: (wikipedia == null || wikipedia.isEmpty) ? null : wikipedia,
      wikidata: (wikidata == null || wikidata.isEmpty) ? null : wikidata,
    ));
  }
  return out;
}

/// Next POI pin list after a refresh (pure; used by `ConvoyMap`).
///
/// Empty/failed fetches must not wipe pins already on screen
/// ([replace] false, the default "All" view). A category selection replaces
/// the list even when empty — the pins must then represent only that
/// category (W1-2 acceptance).
List<PlacePoi> nextPoiPins({
  required List<PlacePoi> previous,
  required List<PlacePoi> fetched,
  required bool replace,
}) {
  if (replace) return fetched;
  if (fetched.isNotEmpty) return fetched;
  return previous;
}

const _distance = Distance();

/// Sorts POIs by distance from [from], ascending (Photon is not sorted
/// server-side — PROBED 2026-10-24).
List<PlacePoi> sortPoisByDistance(List<PlacePoi> pois, LatLng from) {
  final out = List<PlacePoi>.of(pois);
  out.sort((a, b) => _distance
      .as(LengthUnit.Meter, from, LatLng(a.lat, a.lng))
      .compareTo(_distance.as(LengthUnit.Meter, from, LatLng(b.lat, b.lng))));
  return out;
}

/// Merges per-category result lists: dedupes by name + 5dp coordinates,
/// distance-sorts and caps the pin count.
List<PlacePoi> mergePoiPins(
  Iterable<PlacePoi> pois, {
  required LatLng from,
  int maxResults = 60,
}) {
  final seen = <String>{};
  final merged = <PlacePoi>[];
  for (final poi in pois) {
    final key = '${poi.name.toLowerCase()}|${poi.lat.toStringAsFixed(5)}|'
        '${poi.lng.toStringAsFixed(5)}';
    if (seen.add(key)) merged.add(poi);
  }
  final sorted = sortPoisByDistance(merged, from);
  if (sorted.length <= maxResults) return sorted;
  return sorted.sublist(0, maxResults);
}
