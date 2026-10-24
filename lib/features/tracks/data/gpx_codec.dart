import 'dart:convert';

import 'package:navora/features/tracks/data/track_models.dart';
import 'package:xml/xml.dart';

/// One waypoint carried in a GPX file (bookmarks export, W1-3 integration).
class GpxWaypoint {
  final String name;
  final double lat;
  final double lng;

  const GpxWaypoint({required this.name, required this.lat, required this.lng});
}

/// A decoded GPX track point (elevation/time only when the file has them).
class GpxPoint {
  final double lat;
  final double lng;
  final double? elevationM;
  final DateTime? time;

  const GpxPoint({required this.lat, required this.lng, this.elevationM, this.time});
}

/// Typed codec failure — malformed XML, no track points, or a card that
/// would produce a bogus (empty) file. Callers show an inline error; nothing
/// here throws raw XmlException to the UI.
class GpxFormatException implements Exception {
  final String message;

  const GpxFormatException(this.message);

  @override
  String toString() => 'GpxFormatException: $message';
}

/// GPX 1.1 namespace (the one every map tool expects).
const String gpxNamespace = 'http://www.topografix.com/GPX/1/1';

/// Encodes [track] and/or [waypoints] as GPX 1.1.
///
/// Pass `track:` for a recorded track (trk/trkseg/trkpt), `waypoints:` for
/// bookmarks (wpt + name), or both. Throws [GpxFormatException] when there is
/// nothing honest to write.
String encodeGpx({
  Track? track,
  List<GpxWaypoint> waypoints = const [],
}) {
  if (track == null && waypoints.isEmpty) {
    throw const GpxFormatException('Nothing to encode');
  }
  final builder = XmlBuilder();
  builder.processing('xml', 'version="1.0" encoding="UTF-8"');
  builder.element(
    'gpx',
    attributes: {
      'version': '1.1',
      'creator': 'Navora',
      'xmlns': gpxNamespace,
    },
    nest: () {
      for (final waypoint in waypoints) {
        builder.element(
          'wpt',
          attributes: {
            'lat': _coordinate(waypoint.lat),
            'lon': _coordinate(waypoint.lng),
          },
          nest: () => builder.element('name', nest: waypoint.name),
        );
      }
      if (track != null) {
        builder.element(
          'trk',
          nest: () {
            builder.element('name', nest: track.name);
            builder.element(
              'trkseg',
              nest: () {
                for (final point in track.points) {
                  builder.element(
                    'trkpt',
                    attributes: {
                      'lat': _coordinate(point.lat),
                      'lon': _coordinate(point.lng),
                    },
                    nest: () {
                      // Elevation only when the point has it: no fabricated
                      // elevation (audit §6.10).
                      final elevation = point.elevationM;
                      if (elevation != null) {
                        builder.element('ele', nest: _coordinate(elevation));
                      }
                      final time = point.time;
                      if (time != null) {
                        builder.element(
                          'time',
                          nest: time.toUtc().toIso8601String(),
                        );
                      }
                    },
                  );
                }
              },
            );
          },
        );
      }
    },
  );
  return builder.buildDocument().toXmlString(pretty: true);
}

/// Parses track points from GPX (first trk/trkseg, or rte/rtept fallback).
///
/// Tolerates missing `ele`/`time`. Throws [GpxFormatException] for malformed
/// XML or files with no track geometry.
List<GpxPoint> decodeGpx(String xml) {
  XmlDocument document;
  try {
    document = XmlDocument.parse(xml);
  } catch (error) {
    throw GpxFormatException('Invalid GPX XML: $error');
  }
  if (document.rootElement.name.local != 'gpx') {
    throw const GpxFormatException('Not a GPX document');
  }
  final elements = (() {
    final points = document.findAllElements('trkpt').toList();
    if (points.isNotEmpty) return points;
    return document.findAllElements('rtept').toList();
  })();
  if (elements.isEmpty) {
    throw const GpxFormatException('No track points found');
  }
  final points = <GpxPoint>[];
  for (final element in elements) {
    final lat = double.tryParse(element.getAttribute('lat') ?? '');
    final lng = double.tryParse(element.getAttribute('lon') ?? '');
    if (lat == null ||
        lng == null ||
        lat < -90 ||
        lat > 90 ||
        lng < -180 ||
        lng > 180) {
      throw const GpxFormatException('Track point has bad coordinates');
    }
    final elevationElements = element.findElements('ele');
    final timeElements = element.findElements('time');
    points.add(
      GpxPoint(
        lat: lat,
        lng: lng,
        elevationM: elevationElements.isEmpty
            ? null
            : double.tryParse(elevationElements.first.innerText.trim()),
        time: timeElements.isEmpty
            ? null
            : DateTime.tryParse(timeElements.first.innerText.trim())?.toUtc(),
      ),
    );
  }
  return List<GpxPoint>.unmodifiable(points);
}

/// GeoJSON FeatureCollection with one LineString feature for [track].
///
/// GeoJSON coordinates are `[longitude, latitude]` — deliberately not the
/// GPX order; callers that mix them up produce routes in the wrong place.
String encodeGeoJson(Track track) {
  final data = {
    'type': 'FeatureCollection',
    'features': [
      {
        'type': 'Feature',
        'properties': {
          'name': track.name,
          if (track.tripId != null) 'tripId': track.tripId,
        },
        'geometry': {
          'type': 'LineString',
          'coordinates': [
            for (final point in track.points) [point.lng, point.lat],
          ],
        },
      },
    ],
  };
  return jsonEncode(data);
}

String _coordinate(double value) {
  // Shortest exact representation: 18.6500 -> "18.65" (stable round-trips).
  final text = value.toString();
  return text.endsWith('.0') ? text.substring(0, text.length - 2) : text;
}
