import 'dart:math';

import 'package:latlong2/latlong.dart';

/// Valhalla response models retained for W2-3 (avoid options).
///
/// The legacy Valhalla-primary / OSRM-fallback orchestration was deleted in
/// W0-1 because nothing reachable from the UI called it — the app routes
/// exclusively through `RoutingRepository.fetchRoutesForMode`.
/// (See docs/parity/01-navora-audit.md §3.5 for the removed surface.)
///
/// The PURE parser and the precision-6 polyline decoder are kept (and
/// retested) because W2-3 revives Valhalla for the avoid-option path: the
/// free OSRM hosts cannot express `exclude=motorway`/`exclude=toll`, while
/// Valhalla can. Keeping the parser here (not in `routing_repository.dart`)
/// means the routing repository only owns the live OSRM path.
///
/// NOTE: this is a Valhalla-shaped result, not [TripRoute]. W2-3 maps it onto
/// [TripRoute] when it wires the avoid-option route path; until then nothing
/// constructs a `RouteResult` outside the parser and its tests.

/// A route as returned by the Valhalla `/route` endpoint.
class RouteResult {
  final List<LatLng> points;
  final double distanceM;
  final double durationS;
  final List<RouteManeuver> maneuvers;
  final String engine;

  const RouteResult({
    required this.points,
    required this.distanceM,
    required this.durationS,
    required this.maneuvers,
    required this.engine,
  });
}

/// One Valhalla maneuver (instruction + length + position in the list).
class RouteManeuver {
  final String instruction;
  final double distanceM;
  final int index;

  const RouteManeuver({
    required this.instruction,
    required this.distanceM,
    required this.index,
  });
}

/// Pure Google-encoded-polyline decoder.
///
/// [precision] is the decimal precision of the encoding: 6 for Valhalla
/// `shape`, 5 for OSRM `geometry` (polyline). The default is Valhalla's 6
/// because this file is the Valhalla path; OSRM responses are parsed as
/// GeoJSON by `route_models.dart` and never reach this decoder.
List<LatLng> decodePolyline(String encoded, {int precision = 6}) {
  if (encoded.isEmpty) return <LatLng>[];
  final double factor = pow(10, precision).toDouble();
  final List<LatLng> points = <LatLng>[];
  int index = 0;
  int lat = 0;
  int lng = 0;
  while (index < encoded.length) {
    int shift = 0;
    int result = 0;
    int byte;
    do {
      byte = encoded.codeUnitAt(index++) - 63;
      result |= (byte & 0x1f) << shift;
      shift += 5;
    } while (byte >= 0x20);
    final int deltaLat = ((result & 1) != 0) ? ~(result >> 1) : (result >> 1);
    lat += deltaLat;

    shift = 0;
    result = 0;
    do {
      byte = encoded.codeUnitAt(index++) - 63;
      result |= (byte & 0x1f) << shift;
      shift += 5;
    } while (byte >= 0x20);
    final int deltaLng = ((result & 1) != 0) ? ~(result >> 1) : (result >> 1);
    lng += deltaLng;

    points.add(LatLng(lat / factor, lng / factor));
  }
  return points;
}

/// Parses a Valhalla `/route` response. Returns null on missing shape.
///
/// Summary `length` and maneuver `length` are kilometres → converted to
/// metres; `time` is seconds. Shape uses precision 6. Never throws.
RouteResult? parseValhallaRoute(Map<String, dynamic> json) {
  try {
    final Map<String, dynamic>? trip = json['trip'] as Map<String, dynamic>?;
    if (trip == null) return null;
    final List<dynamic>? legs = trip['legs'] as List<dynamic>?;
    if (legs == null || legs.isEmpty) return null;
    final Map<String, dynamic> leg = legs[0] as Map<String, dynamic>;
    final String? shape = leg['shape'] as String?;
    if (shape == null || shape.isEmpty) return null;
    final List<LatLng> points = decodePolyline(shape, precision: 6);

    final Map<String, dynamic>? summary =
        trip['summary'] as Map<String, dynamic>?;
    final double lengthKm =
        ((summary?['length'] as num?)?.toDouble()) ?? 0.0;
    final double timeS = ((summary?['time'] as num?)?.toDouble()) ?? 0.0;

    final List<dynamic> rawManeuvers =
        (leg['maneuvers'] as List<dynamic>?) ?? <dynamic>[];
    final List<RouteManeuver> maneuvers = <RouteManeuver>[];
    for (int i = 0; i < rawManeuvers.length; i++) {
      final Map<String, dynamic> m =
          rawManeuvers[i] as Map<String, dynamic>;
      maneuvers.add(RouteManeuver(
        instruction: (m['instruction'] as String?) ?? '',
        distanceM: (((m['length'] as num?)?.toDouble()) ?? 0.0) * 1000.0,
        index: i,
      ));
    }

    return RouteResult(
      points: points,
      distanceM: lengthKm * 1000.0,
      durationS: timeS,
      maneuvers: maneuvers,
      engine: 'valhalla',
    );
  } catch (_) {
    return null;
  }
}
