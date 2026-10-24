import 'package:latlong2/latlong.dart';
import 'package:navora/core/utils/join_code.dart';

/// Travel mode carried by a [RouteLink]. Mirrors the drive/bike/foot scope of
/// the in-app route card (transit is out of scope: no free GTFS wiring).
enum LinkTravelMode { drive, bike, foot }

/// A parsed, validated deep link. Sealed so routing must handle every case.
sealed class AppLink {
  const AppLink();
}

/// `navora://join/<CODE>` — join a trip by its code.
class JoinLink extends AppLink {
  /// Normalised uppercase `TRIP-XXXX` code (validated on parse).
  final String code;

  const JoinLink(this.code);
}

/// `https://navora.app/place?lat=..&lng=..[&name=..]` — open a place.
class PlaceLink extends AppLink {
  final double lat;
  final double lng;
  final String? name;

  const PlaceLink({required this.lat, required this.lng, this.name});
}

/// `https://navora.app/route?origin=lat,lng&destination=lat,lng`
/// `[&waypoints=lat,lng|lat,lng][&mode=drive|bike|foot]` — route preview.
class RouteLink extends AppLink {
  final LatLng origin;
  final LatLng destination;

  /// Intermediate stops, capped at [maxRouteLinkWaypoints] (extra dropped).
  final List<LatLng> waypoints;
  final LinkTravelMode mode;

  const RouteLink({
    required this.origin,
    required this.destination,
    this.waypoints = const [],
    this.mode = LinkTravelMode.drive,
  });
}

/// `geo:lat,lng[?q=lat,lng|label]` — Android's standard coordinate scheme.
class GeoLink extends AppLink {
  final double lat;
  final double lng;
  final String? label;

  const GeoLink({required this.lat, required this.lng, this.label});
}

/// Maximum intermediate stops accepted from a route link (same P0 cap as the
/// route card).
const int maxRouteLinkWaypoints = 3;

/// Canonical web host for shared Navora links.
const String navoraWebHost = 'navora.app';

/// Six decimals is ~0.1 m: enough to recreate the exact route request.
String _formatCoordinate(double value) => value.toStringAsFixed(6);

/// `lat,lng` pair used by the route link query.
String _formatLatLng(LatLng point) =>
    '${_formatCoordinate(point.latitude)},${_formatCoordinate(point.longitude)}';

/// Query parameters of a route link (stops capped at [maxRouteLinkWaypoints]).
Map<String, String> routeQueryParameters(RouteLink link) {
  final waypoints = link.waypoints.take(maxRouteLinkWaypoints).map(_formatLatLng);
  return {
    'origin': _formatLatLng(link.origin),
    'destination': _formatLatLng(link.destination),
    if (waypoints.isNotEmpty) 'waypoints': waypoints.join('|'),
    'mode': link.mode.name,
  };
}

/// Canonical shareable route link: `https://navora.app/route?...`.
///
/// This is what the share action sends; the receiving device parses it with
/// [parseAppLink] and previews the exact same route request (same origin,
/// destination, stops and mode) with one fetch.
String buildRouteShareLink(RouteLink link) =>
    Uri.https(navoraWebHost, '/route', routeQueryParameters(link)).toString();

/// In-app native alias `navora://route?...` carrying the same request.
///
/// Used where the OS hands URIs straight to the app (Android VIEW intents);
/// the parser accepts it alongside the web link.
Uri buildRouteNativeUri(RouteLink link) => Uri(
      scheme: 'navora',
      host: 'route',
      queryParameters: routeQueryParameters(link),
    );

/// Parses a deep link into a validated [AppLink].
///
/// Strict by design: unknown schemes/hosts/paths, malformed coordinates,
/// out-of-range lat/lng and invalid join codes all return null. Never throws
/// — a hostile or truncated link must not crash the app.
AppLink? parseAppLink(Uri uri) {
  try {
    switch (uri.scheme.toLowerCase()) {
      case 'navora':
        return _parseNavora(uri);
      case 'geo':
        return _parseGeo(uri);
      case 'https':
        return _parseWeb(uri);
      default:
        return null;
    }
  } catch (_) {
    return null;
  }
}

AppLink? _parseNavora(Uri uri) {
  // navora://route?... -> same query contract as the shareable web link.
  if (uri.host.toLowerCase() == 'route') return _parseRouteQuery(uri);
  // navora://join/TRIP-ABCD -> host 'join', one path segment.
  if (uri.host.toLowerCase() != 'join') return null;
  final segments = uri.pathSegments;
  if (segments.length != 1) return null;
  final code = segments.single.trim().toUpperCase();
  if (!joinCodePattern.hasMatch(code)) return null;
  return JoinLink(code);
}

AppLink? _parseGeo(Uri uri) {
  // Opaque URI: the coordinate pair lives in the path.
  final pair = _parseLatLng(uri.path);
  if (pair == null) return null;
  final q = uri.queryParameters['q']?.trim();
  // Android convention: q=<lat>,<lng> repeats the position, not a label.
  final label = (q == null || q.isEmpty || _parseLatLng(q) != null) ? null : q;
  return GeoLink(lat: pair.latitude, lng: pair.longitude, label: label);
}

AppLink? _parseWeb(Uri uri) {
  if (uri.scheme.toLowerCase() != 'https') return null;
  if (uri.host.toLowerCase() != navoraWebHost) return null;
  switch (uri.path.toLowerCase()) {
    case '/place':
      final lat = _validatedLatitude(uri.queryParameters['lat']);
      final lng = _validatedLongitude(uri.queryParameters['lng']);
      if (lat == null || lng == null) return null;
      final name = uri.queryParameters['name']?.trim();
      return PlaceLink(
        lat: lat,
        lng: lng,
        name: (name == null || name.isEmpty) ? null : name,
      );
    case '/route':
      return _parseRouteQuery(uri);
    default:
      return null;
  }
}

/// Parses the shared route-link query (origin, destination, stops, mode).
///
/// Shared by the web link and the navora://route alias so both stay identical.
/// Strict: missing/malformed endpoints or an unknown mode return null; extra
/// stops beyond [maxRouteLinkWaypoints] are dropped, never an error.
RouteLink? _parseRouteQuery(Uri uri) {
  final origin = _parseLatLng(uri.queryParameters['origin']);
  final destination = _parseLatLng(uri.queryParameters['destination']);
  if (origin == null || destination == null) return null;
  final mode = _parseMode(uri.queryParameters['mode']);
  if (mode == null) return null;
  final waypoints = <LatLng>[];
  final rawWaypoints = uri.queryParameters['waypoints'];
  if (rawWaypoints != null && rawWaypoints.trim().isNotEmpty) {
    for (final raw in rawWaypoints.split('|')) {
      if (waypoints.length >= maxRouteLinkWaypoints) break;
      final point = _parseLatLng(raw);
      if (point != null) waypoints.add(point);
    }
  }
  return RouteLink(
    origin: origin,
    destination: destination,
    waypoints: List.unmodifiable(waypoints),
    mode: mode,
  );
}

/// Parses `lat,lng` into a valid [LatLng], or null.
LatLng? _parseLatLng(String? raw) {
  if (raw == null) return null;
  final parts = raw.trim().split(',');
  if (parts.length != 2) return null;
  final lat = _validatedLatitude(parts[0]);
  final lng = _validatedLongitude(parts[1]);
  if (lat == null || lng == null) return null;
  return LatLng(lat, lng);
}

/// Parses one coordinate and enforces the WGS84 range.
double? _parseCoordinate(String? raw) {
  if (raw == null) return null;
  final value = double.tryParse(raw.trim());
  if (value == null || !value.isFinite) return null;
  return value;
}

double? _validatedLatitude(String? raw) {
  final value = _parseCoordinate(raw);
  if (value == null || value < -90 || value > 90) return null;
  return value;
}

double? _validatedLongitude(String? raw) {
  final value = _parseCoordinate(raw);
  if (value == null || value < -180 || value > 180) return null;
  return value;
}

LinkTravelMode? _parseMode(String? raw) {
  if (raw == null || raw.trim().isEmpty) return LinkTravelMode.drive;
  switch (raw.trim().toLowerCase()) {
    case 'drive':
      return LinkTravelMode.drive;
    case 'bike':
      return LinkTravelMode.bike;
    case 'foot':
    case 'walk':
      return LinkTravelMode.foot;
    default:
      return null;
  }
}
