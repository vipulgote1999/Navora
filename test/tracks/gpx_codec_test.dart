import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:navora/features/tracks/data/gpx_codec.dart';
import 'package:navora/features/tracks/data/track_models.dart';
import 'package:xml/xml.dart';

Track _track() => Track.fromPoints(
      id: 't1',
      name: 'Morning Ride',
      tripId: 'trip_1',
      points: [
        TrackPoint(
          lat: 18.6500,
          lng: 73.9400,
          elevationM: 560.5,
          speedMps: 8.0,
          time: DateTime.utc(2026, 10, 24, 6, 30, 0),
        ),
        TrackPoint(
          lat: 18.6510,
          lng: 73.9410,
          elevationM: 561.0,
          speedMps: 9.5,
          time: DateTime.utc(2026, 10, 24, 6, 30, 10),
        ),
        TrackPoint(
          lat: 18.6520,
          lng: 73.9420,
          elevationM: 561.5,
          speedMps: 10.0,
          time: DateTime.utc(2026, 10, 24, 6, 30, 20),
        ),
      ],
    );

void main() {
  test('encodeGpx emits trkpt lat/lon/ele/time that parses back equal', () {
    final track = _track();
    final xml = encodeGpx(track: track);

    final doc = XmlDocument.parse(xml);
    final trkpts = doc.findAllElements('trkpt').toList();
    expect(trkpts, hasLength(3));
    expect(trkpts.first.getAttribute('lat'), '18.65');
    expect(trkpts.first.getAttribute('lon'), '73.94');
    expect(trkpts.first.findElements('ele').single.innerText, '560.5');
    expect(
      trkpts.first.findElements('time').single.innerText,
      '2026-10-24T06:30:00.000Z',
    );
    expect(doc.findAllElements('trk').single.findElements('name').single.innerText,
        'Morning Ride');

    final decoded = decodeGpx(xml);
    expect(decoded, hasLength(3));
    for (var i = 0; i < 3; i++) {
      expect(decoded[i].lat, closeTo(track.points[i].lat, 1e-9));
      expect(decoded[i].lng, closeTo(track.points[i].lng, 1e-9));
      expect(decoded[i].elevationM, closeTo(track.points[i].elevationM!, 1e-9));
      expect(
        decoded[i].time!.isAtSameMomentAs(track.points[i].time!),
        isTrue,
      );
    }
  });

  test('decodeGpx tolerates missing ele and time', () {
    const xml = '<?xml version="1.0"?>'
        '<gpx version="1.1" creator="test">'
        '<trk><name>Bare</name><trkseg>'
        '<trkpt lat="18.1" lon="73.9"/>'
        '<trkpt lat="18.2" lon="73.95"></trkpt>'
        '</trkseg></trk></gpx>';
    final decoded = decodeGpx(xml);
    expect(decoded, hasLength(2));
    expect(decoded.first.elevationM, isNull);
    expect(decoded.first.time, isNull);
  });

  test('decodeGpx rejects malformed or empty XML with a typed error', () {
    expect(
      () => decodeGpx('<gpx><trk><trkseg><trkpt'),
      throwsA(isA<GpxFormatException>()),
    );
    expect(
      () => decodeGpx(
        '<?xml version="1.0"?><gpx version="1.1"><wpt lat="1" lon="2"/></gpx>',
      ),
      throwsA(isA<GpxFormatException>()),
    );
  });

  test('waypoints export as GPX wpt with names', () {
    final xml = encodeGpx(
      waypoints: const [
        GpxWaypoint(name: 'Cafe', lat: 18.65, lng: 73.94),
        GpxWaypoint(name: 'Viewpoint', lat: 18.66, lng: 73.95),
      ],
    );
    final doc = XmlDocument.parse(xml);
    final wpts = doc.findAllElements('wpt').toList();
    expect(wpts, hasLength(2));
    expect(wpts.first.getAttribute('lat'), '18.65');
    expect(wpts.first.findElements('name').single.innerText, 'Cafe');
    expect(wpts.last.findElements('name').single.innerText, 'Viewpoint');
    // A waypoint-only GPX is still valid XML with the gpx root.
    expect(doc.rootElement.name.local, 'gpx');
  });

  test('encodeGeoJson produces a valid FeatureCollection LineString with '
      '[lng,lat] coordinates', () {
    final json = jsonDecode(encodeGeoJson(_track())) as Map<String, dynamic>;
    expect(json['type'], 'FeatureCollection');
    final features = json['features'] as List;
    expect(features, hasLength(1));
    final feature = features.single as Map<String, dynamic>;
    expect(feature['type'], 'Feature');
    final geometry = feature['geometry'] as Map<String, dynamic>;
    expect(geometry['type'], 'LineString');
    final coords = geometry['coordinates'] as List;
    expect(coords, hasLength(3));
    // GeoJSON is [longitude, latitude] — not lat/lng.
    expect((coords.first as List)[0], closeTo(73.94, 1e-9));
    expect((coords.first as List)[1], closeTo(18.65, 1e-9));
  });

  test('empty GPX track is rejected instead of exporting a bogus file', () {
    expect(() => encodeGpx(track: null), throwsA(isA<GpxFormatException>()));
  });
}
