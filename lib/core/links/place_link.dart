import 'package:latlong2/latlong.dart';
import 'package:navora/features/home/places/place_details.dart';
import 'package:navora/features/home/places/place_poi.dart';

/// Deep-link scheme/host for a shared Navora place.
const placeLinkScheme = 'navora';
const placeLinkHost = 'place';

/// Decimal places used to encode coordinates (~1 m). Enough for a place pin,
/// and stable across the navora:// / OSM round trip.
const placeLinkDecimals = 5;

/// A parsed `navora://place` link.
class PlaceLinkData {
  final double lat;
  final double lng;
  final String? name;
  final String? osmType;
  final int? osmId;

  const PlaceLinkData({
    required this.lat,
    required this.lng,
    this.name,
    this.osmType,
    this.osmId,
  });
}

String _coord(double value) => value.toStringAsFixed(placeLinkDecimals);

/// Builds `navora://place?lat=..&lng=..[&name=..][&osm=N123]`.
Uri buildPlaceLink({
  required double lat,
  required double lng,
  String? name,
  String? osmType,
  int? osmId,
}) {
  final params = <String, String>{
    'lat': _coord(lat),
    'lng': _coord(lng),
  };
  final trimmedName = name?.trim();
  if (trimmedName != null && trimmedName.isNotEmpty) {
    params['name'] = trimmedName;
  }
  if (osmType != null && osmId != null) {
    params['osm'] = '$osmType$osmId';
  }
  return Uri(scheme: placeLinkScheme, host: placeLinkHost, queryParameters: params);
}

/// Place link for a POI pin (osm metadata carried when present).
Uri buildPlaceLinkForPoi(PlacePoi poi) => buildPlaceLink(
      lat: poi.lat,
      lng: poi.lng,
      name: poi.name,
      osmType: poi.osmType,
      osmId: poi.osmId,
    );

/// Place link for looked-up [PlaceDetails] (falls back to POI coords).
Uri buildPlaceLinkForDetails(PlaceDetails details) => buildPlaceLink(
      lat: details.lat ?? 0,
      lng: details.lng ?? 0,
      name: details.name,
      osmType: details.osmType,
      osmId: details.osmId,
    );

/// Parses a `navora://place` link; null for anything else (never throws).
PlaceLinkData? parsePlaceLink(Uri uri) {
  try {
    if (uri.scheme.toLowerCase() != placeLinkScheme) return null;
    if (uri.host.toLowerCase() != placeLinkHost) return null;
    final params = uri.queryParameters;
    final lat = double.tryParse(params['lat'] ?? '');
    final lng = double.tryParse(params['lng'] ?? '');
    if (lat == null || lng == null) return null;
    if (lat.abs() > 90 || lng.abs() > 180) return null;
    final name = params['name']?.trim();
    final osm = params['osm']?.trim();
    String? osmType;
    int? osmId;
    if (osm != null && osm.length > 1) {
      final type = normalizeOsmType(osm.substring(0, 1));
      final id = int.tryParse(osm.substring(1));
      if (type != null && id != null && id > 0) {
        osmType = type;
        osmId = id;
      }
    }
    return PlaceLinkData(
      lat: lat,
      lng: lng,
      name: (name == null || name.isEmpty) ? null : name,
      osmType: osmType,
      osmId: osmId,
    );
  } catch (_) {
    return null;
  }
}

/// Public OSM URL for older share targets (keyless, no account).
///
/// Uses the canonical element URL when the OSM id is known, else the
/// coordinate map link.
Uri buildOsmFallbackLink({
  required double lat,
  required double lng,
  String? osmType,
  int? osmId,
}) {
  if (osmType != null && osmId != null) {
    final type = normalizeOsmType(osmType);
    if (type != null) {
      final segment = switch (type) {
        'W' => 'way',
        'R' => 'relation',
        _ => 'node',
      };
      return Uri.parse('https://www.openstreetmap.org/$segment/$osmId');
    }
  }
  return Uri(
    scheme: 'https',
    host: 'www.openstreetmap.org',
    path: '/',
    queryParameters: {'mlat': _coord(lat), 'mlon': _coord(lng)},
    fragment: 'map=17/${_coord(lat)}/${_coord(lng)}',
  );
}

/// Share text for a place: name (when known) + Navora link + OSM fallback.
///
/// Only fields we actually have are included — no fabricated contact/hours.
String buildPlaceShareText({
  required double lat,
  required double lng,
  String? name,
  String? address,
  String? osmType,
  int? osmId,
}) {
  final trimmedName = name?.trim();
  final trimmedAddress = address?.trim();
  final buffer = StringBuffer();
  if (trimmedName != null && trimmedName.isNotEmpty) {
    buffer.writeln(trimmedName);
  }
  final navora =
      buildPlaceLink(lat: lat, lng: lng, name: name, osmType: osmType, osmId: osmId);
  final osm =
      buildOsmFallbackLink(lat: lat, lng: lng, osmType: osmType, osmId: osmId);
  buffer.writeln(navora.toString());
  if (trimmedAddress != null && trimmedAddress.isNotEmpty) {
    buffer.writeln(trimmedAddress);
  }
  buffer.write(osm.toString());
  return buffer.toString();
}

/// Convenience: share text for a POI pin (screen coordinates as fallback).
String buildPlaceShareTextForPoi(PlacePoi poi) => buildPlaceShareText(
      lat: poi.lat,
      lng: poi.lng,
      name: poi.name,
      address: poi.address,
      osmType: poi.osmType,
      osmId: poi.osmId,
    );

/// Share text for the rider's live position: an OSM coordinate link plus the
/// trip name when known. Coordinates are the only data we have — never invent
/// a place name or address. Used by the drawer's "Share my location" action.
String buildLocationShareText({
  required double lat,
  required double lng,
  String? tripName,
}) {
  final trimmed = tripName?.trim();
  final header = trimmed == null || trimmed.isEmpty
      ? 'My live location'
      : 'My live location on $trimmed';
  final osm = buildOsmFallbackLink(lat: lat, lng: lng);
  return '$header\n$osm\nShared from Navora';
}

/// Distance helper used by tests/UI when showing a place: metres from [from].
double placeDistanceM(LatLng from, double lat, double lng) => const Distance()
    .as(LengthUnit.Meter, from, LatLng(lat, lng));
