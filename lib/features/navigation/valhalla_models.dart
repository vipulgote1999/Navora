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

  /// Truthful summary flags (W2-3): null means the payload did not say, so
  /// the UI renders no badge instead of inventing one (audit §6.10).
  final bool? hasToll;
  final bool? hasHighway;
  final bool? hasFerry;

  const RouteResult({
    required this.points,
    required this.distanceM,
    required this.durationS,
    required this.maneuvers,
    required this.engine,
    this.hasToll,
    this.hasHighway,
    this.hasFerry,
  });
}

/// One Valhalla maneuver (instruction + length + position in the list).
class RouteManeuver {
  final String instruction;
  final double distanceM;
  final int index;

  /// Index into the route shape where this maneuver starts (used to give the
  /// derived TripRoute step a location for the banner/itinerary).
  final int beginShapeIndex;

  /// Raw Valhalla maneuver type (int) and modifier string, mapped to the
  /// OSRM-style strings by [osrmManeuverFromValhalla].
  final int? type;
  final String modifier;

  /// Maneuver duration in seconds (Valhalla time).
  final double timeS;

  const RouteManeuver({
    required this.instruction,
    required this.distanceM,
    required this.index,
    this.beginShapeIndex = 0,
    this.type,
    this.modifier = '',
    this.timeS = 0,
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
  return _parseTrip(json['trip']);
}

/// Parses the main trip plus `alternates` (best-first, capped at [maxRoutes]).
///
/// Valhalla returns alternates as `{trip: {...}}` entries. Malformed
/// entries are skipped, so an empty list means no usable route. Never throws.
List<RouteResult> parseValhallaRoutes(
  Map<String, dynamic> json, {
  int maxRoutes = 3,
}) {
  final out = <RouteResult>[];
  final main = _parseTrip(json['trip']);
  if (main != null) out.add(main);
  final alternates = json['alternates'];
  if (alternates is List) {
    for (final alternate in alternates) {
      if (out.length >= maxRoutes) break;
      if (alternate is! Map) continue;
      final parsed = _parseTrip(alternate['trip']);
      if (parsed != null) out.add(parsed);
    }
  }
  return out;
}

RouteResult? _parseTrip(Object? rawTrip) {
  try {
    if (rawTrip is! Map) return null;
    final trip = Map<String, dynamic>.from(rawTrip);
    final legs = trip['legs'] as List<dynamic>?;
    if (legs == null || legs.isEmpty) return null;
    final leg = legs[0] as Map<String, dynamic>;
    final shape = leg['shape'] as String?;
    if (shape == null || shape.isEmpty) return null;
    final points = decodePolyline(shape, precision: 6);

    final summary = trip['summary'] as Map<String, dynamic>?;
    final lengthKm = ((summary?['length'] as num?)?.toDouble()) ?? 0.0;
    final timeS = ((summary?['time'] as num?)?.toDouble()) ?? 0.0;

    final rawManeuvers =
        (leg['maneuvers'] as List<dynamic>?) ?? <dynamic>[];
    final maneuvers = <RouteManeuver>[];
    for (var i = 0; i < rawManeuvers.length; i++) {
      final raw = rawManeuvers[i];
      if (raw is! Map) continue;
      final m = Map<String, dynamic>.from(raw);
      maneuvers.add(RouteManeuver(
        instruction: (m['instruction'] as String?) ?? '',
        distanceM: (((m['length'] as num?)?.toDouble()) ?? 0.0) * 1000.0,
        index: i,
        beginShapeIndex:
            ((m['begin_shape_index'] as num?)?.toInt() ?? i).clamp(0, 1 << 20),
        type: (m['type'] as num?)?.toInt(),
        modifier: (m['modifier'] as String?) ?? '',
        timeS: ((m['time'] as num?)?.toDouble()) ?? 0.0,
      ));
    }

    return RouteResult(
      points: points,
      distanceM: lengthKm * 1000.0,
      durationS: timeS,
      maneuvers: maneuvers,
      engine: 'valhalla',
      hasToll: summary?['has_toll'] is bool
          ? summary!['has_toll'] as bool
          : null,
      hasHighway: summary?['has_highway'] is bool
          ? summary!['has_highway'] as bool
          : null,
      hasFerry: summary?['has_ferry'] is bool
          ? summary!['has_ferry'] as bool
          : null,
    );
  } catch (_) {
    return null;
  }
}

/// Maps a Valhalla maneuver type to the OSRM-style strings the app's icons,
/// banner and voice policy already understand.
///
/// Valhalla types: 1-3 start, 4-6 destination, 7-8 continue, 9-16 turns,
/// 17-21 ramps/exits, 22-24 stay, 25 merge, 26-27 roundabout, 28-29 ferry.
({String type, String modifier}) osrmManeuverFromValhalla(
  int? type,
  String modifier,
) {
  final m = modifier.trim().toLowerCase();
  String fallbackModifier(String value) => m.isEmpty ? value : m;
  switch (type) {
    case 1:
    case 2:
    case 3:
      return (type: 'depart', modifier: m);
    case 4:
    case 5:
    case 6:
      return (type: 'arrive', modifier: '');
    case 7:
    case 8:
    case 22:
    case 23:
    case 24:
      return (type: 'continue', modifier: m);
    case 12:
    case 13:
      return (type: 'turn', modifier: 'uturn');
    case 9:
    case 10:
    case 11:
    case 14:
    case 15:
    case 16:
      return (type: 'turn', modifier: fallbackModifier('right'));
    case 17:
    case 18:
    case 19:
    case 20:
    case 21:
      return (type: 'ramp', modifier: m);
    case 25:
      return (type: 'merge', modifier: m);
    case 26:
    case 27:
      return (type: 'roundabout', modifier: m);
    case 28:
    case 29:
      return (type: 'ferry', modifier: m);
    default:
      return (type: 'continue', modifier: m);
  }
}
