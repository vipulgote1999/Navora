import 'package:latlong2/latlong.dart';

/// One point of a recorded or imported track.
///
/// `elevationM` is only set when the source actually carried elevation
/// (GPX import); recording never fabricates elevation (audit §6.10 / the
/// charter's no-fabricated-data rule — no free elevation source is wired).
class TrackPoint {
  final double lat;
  final double lng;
  final double? speedMps;
  final double? elevationM;
  final DateTime? time;

  const TrackPoint({
    required this.lat,
    required this.lng,
    this.speedMps,
    this.elevationM,
    this.time,
  });

  LatLng get latLng => LatLng(lat, lng);

  Map<String, dynamic> toMap() => {
        'lat': lat,
        'lng': lng,
        if (speedMps != null) 'speedMps': speedMps,
        if (elevationM != null) 'ele': elevationM,
        if (time != null) 'time': time!.millisecondsSinceEpoch,
      };

  factory TrackPoint.fromMap(Map<String, dynamic> map) => TrackPoint(
        lat: (map['lat'] as num).toDouble(),
        lng: (map['lng'] as num).toDouble(),
        speedMps: (map['speedMps'] as num?)?.toDouble(),
        elevationM: (map['ele'] as num?)?.toDouble(),
        time: map['time'] == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(map['time'] as int),
      );
}

/// Aggregate stats for one track. Speed unit is m/s internally; UIs format.
class TrackStats {
  final double distanceM;
  final int durationS;
  final double avgSpeedMps;
  final double maxSpeedMps;

  const TrackStats({
    required this.distanceM,
    required this.durationS,
    required this.avgSpeedMps,
    required this.maxSpeedMps,
  });

  static const TrackStats empty = TrackStats(
    distanceM: 0,
    durationS: 0,
    avgSpeedMps: 0,
    maxSpeedMps: 0,
  );

  Map<String, dynamic> toMap() => {
        'distanceM': distanceM,
        'durationS': durationS,
        'avgSpeedMps': avgSpeedMps,
        'maxSpeedMps': maxSpeedMps,
      };

  factory TrackStats.fromMap(Map<String, dynamic> map) => TrackStats(
        distanceM: (map['distanceM'] as num?)?.toDouble() ?? 0,
        durationS: (map['durationS'] as num?)?.toInt() ?? 0,
        avgSpeedMps: (map['avgSpeedMps'] as num?)?.toDouble() ?? 0,
        maxSpeedMps: (map['maxSpeedMps'] as num?)?.toDouble() ?? 0,
      );
}

/// A recorded/imported track, optionally tagged with the active trip
/// (trip memory — Navora improvement).
class Track {
  final String id;
  final String name;

  /// Trip this track belongs to, when recorded during a trip.
  final String? tripId;
  final DateTime startedAt;
  final DateTime endedAt;
  final List<TrackPoint> points;
  final TrackStats stats;

  const Track({
    required this.id,
    required this.name,
    required this.startedAt,
    required this.endedAt,
    required this.points,
    required this.stats,
    this.tripId,
  });

  /// Builds a track from raw points (imports) and derives its stats.
  factory Track.fromPoints({
    required String id,
    required String name,
    required List<TrackPoint> points,
    String? tripId,
  }) {
    final immutable = List<TrackPoint>.unmodifiable(points);
    final firstTime = immutable.isEmpty ? null : immutable.first.time;
    final lastTime = immutable.isEmpty ? null : immutable.last.time;
    final now = DateTime.now();
    return Track(
      id: id,
      name: name,
      tripId: tripId,
      startedAt: firstTime ?? now,
      endedAt: lastTime ?? firstTime ?? now,
      points: immutable,
      stats: computeTrackStats(immutable),
    );
  }

  Map<String, dynamic> toMap() => {
        'id': id,
        'name': name,
        if (tripId != null) 'tripId': tripId,
        'startedAt': startedAt.millisecondsSinceEpoch,
        'endedAt': endedAt.millisecondsSinceEpoch,
        'points': [for (final point in points) point.toMap()],
        'stats': stats.toMap(),
      };

  factory Track.fromMap(Map<String, dynamic> map) => Track(
        id: map['id'] as String,
        name: map['name'] as String,
        tripId: map['tripId'] as String?,
        startedAt:
            DateTime.fromMillisecondsSinceEpoch((map['startedAt'] as num).toInt()),
        endedAt:
            DateTime.fromMillisecondsSinceEpoch((map['endedAt'] as num).toInt()),
        points: [
          for (final raw in (map['points'] as List<dynamic>))
            TrackPoint.fromMap(raw as Map<String, dynamic>),
        ],
        stats: TrackStats.fromMap(
          (map['stats'] as Map<String, dynamic>? ?? const {}),
        ),
      );
}

/// Distance/duration/average/max speed for [points].
///
/// Pure: imports (no timestamps) still get distance; duration is 0 when times
/// are missing — never invented.
TrackStats computeTrackStats(List<TrackPoint> points) {
  if (points.length < 2) return TrackStats.empty;
  const distance = Distance();
  var meters = 0.0;
  var maxSpeed = 0.0;
  for (var i = 1; i < points.length; i++) {
    meters += distance.as(
      LengthUnit.Meter,
      points[i - 1].latLng,
      points[i].latLng,
    );
  }
  for (final point in points) {
    final speed = point.speedMps;
    if (speed != null && speed > maxSpeed) maxSpeed = speed;
  }
  var durationS = 0;
  final first = points.first.time;
  final last = points.last.time;
  if (first != null && last != null && last.isAfter(first)) {
    durationS = last.difference(first).inSeconds;
  }
  return TrackStats(
    distanceM: meters,
    durationS: durationS,
    avgSpeedMps: durationS > 0 ? meters / durationS : 0,
    maxSpeedMps: maxSpeed,
  );
}
