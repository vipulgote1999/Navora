import 'place_poi.dart';

/// Real OSM details for a place, fetched on demand from Nominatim.
///
/// Every field is `null` unless OSM actually has the tag: the sheet renders
/// only what exists (charter §3.2 — no fabricated hours/phone/website).
class PlaceDetails {
  final String? osmType;
  final int? osmId;
  final String? name;

  /// Human address line (Nominatim `display_name`).
  final String? address;

  /// Coordinates from the lookup payload; null when the payload lacks them.
  final double? lat;
  final double? lng;

  final String? openingHours;
  final String? phone;
  final String? website;
  final String? instagram;
  final String? facebook;
  final String? cuisine;
  final String? wheelchair;
  final String? wikipedia;
  final String? wikidata;

  /// Raw `extratags` map (unmodified) for future rows; never rendered as-is.
  final Map<String, String> extratags;

  const PlaceDetails({
    this.osmType,
    this.osmId,
    this.name,
    this.address,
    this.lat,
    this.lng,
    this.openingHours,
    this.phone,
    this.website,
    this.instagram,
    this.facebook,
    this.cuisine,
    this.wheelchair,
    this.wikipedia,
    this.wikidata,
    this.extratags = const {},
  });

  /// True when OSM supplied at least one *detail* row (identity/address are
  /// always shown separately, so they do not count as extra details).
  bool get hasDetails =>
      (openingHours?.isNotEmpty ?? false) ||
      (phone?.isNotEmpty ?? false) ||
      (website?.isNotEmpty ?? false) ||
      (instagram?.isNotEmpty ?? false) ||
      (facebook?.isNotEmpty ?? false) ||
      (cuisine?.isNotEmpty ?? false) ||
      (wheelchair?.isNotEmpty ?? false) ||
      (wikipedia?.isNotEmpty ?? false) ||
      (wikidata?.isNotEmpty ?? false);
}

String? _nonEmpty(dynamic value) {
  final text = value?.toString().trim();
  return (text == null || text.isEmpty) ? null : text;
}

/// Parses a Nominatim `/lookup` response (an array with one place object).
///
/// Pure and lenient: malformed payloads return null, absent tags stay null.
PlaceDetails? parsePlaceDetailsLookup(dynamic json) {
  if (json is! List || json.isEmpty) return null;
  final first = json.first;
  if (first is! Map<String, dynamic>) return null;

  final lat = double.tryParse('${first['lat']}');
  final lng = double.tryParse('${first['lon']}');
  final rawId = first['osm_id'];
  final osmId = rawId is num ? rawId.toInt() : int.tryParse('$rawId');
  if (lat == null || lng == null || osmId == null) return null;

  final rawExtratags = first['extratags'];
  final extratags = <String, String>{};
  if (rawExtratags is Map) {
    for (final entry in rawExtratags.entries) {
      final value = entry.value?.toString().trim();
      if (value != null && value.isNotEmpty) {
        extratags['${entry.key}'] = value;
      }
    }
  }

  String? tag(String key) => _nonEmpty(extratags[key]);

  final namedetails = first['namedetails'];
  final localizedName =
      namedetails is Map ? _nonEmpty(namedetails['name']) : null;

  return PlaceDetails(
    osmType: normalizeOsmType(first['osm_type']),
    osmId: osmId,
    name: _nonEmpty(first['name']) ?? localizedName,
    address: _nonEmpty(first['display_name']),
    lat: lat,
    lng: lng,
    openingHours: tag('opening_hours'),
    phone: tag('phone') ?? tag('contact:phone'),
    website: tag('website') ?? tag('contact:website'),
    instagram: tag('contact:instagram'),
    facebook: tag('contact:facebook'),
    cuisine: tag('cuisine'),
    wheelchair: tag('wheelchair'),
    wikipedia: tag('wikipedia'),
    wikidata: tag('wikidata'),
    extratags: Map.unmodifiable(extratags),
  );
}
