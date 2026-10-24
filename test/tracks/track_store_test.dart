import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:navora/features/tracks/data/gpx_codec.dart';
import 'package:navora/features/tracks/data/track_models.dart';
import 'package:navora/features/tracks/data/track_store.dart';

Track _track(String id, {String? tripId}) => Track.fromPoints(
      id: id,
      name: 'Track $id',
      tripId: tripId,
      points: [
        TrackPoint(
          lat: 18.6500,
          lng: 73.9400,
          speedMps: 6,
          time: DateTime.utc(2026, 10, 24, 6, 0, 0),
        ),
        TrackPoint(
          lat: 18.6510,
          lng: 73.9410,
          speedMps: 8,
          time: DateTime.utc(2026, 10, 24, 6, 0, 10),
        ),
      ],
    );

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('tracks persist across instances in versioned JSON under their own '
      'key', () async {
    await TrackStore().save([
      _track('track_a'),
      _track('track_b', tripId: 'trip_9'),
    ]);

    final reloaded = await TrackStore().load();
    expect(reloaded.map((track) => track.id), ['track_a', 'track_b']);
    expect(reloaded.last.tripId, 'trip_9');

    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(TrackStore.storageKey);
    expect(raw, isNotNull);
    final decoded = jsonDecode(raw!) as Map<String, dynamic>;
    expect(decoded['version'], TrackStore.schemaVersion);
    expect(decoded['tracks'], isA<List>());
  });

  test('corrupt or future-version data degrades to empty, never throws',
      () async {
    SharedPreferences.setMockInitialValues({
      TrackStore.storageKey: 'not json {',
    });
    expect(await TrackStore().load(), isEmpty);

    SharedPreferences.setMockInitialValues({
      TrackStore.storageKey: '{"version":99,"tracks":[]}',
    });
    expect(await TrackStore().load(), isEmpty);
  });

  test('delete removes only the target track and persists', () async {
    final store = TrackStore();
    await store.add(_track('a'));
    await store.add(_track('b'));

    await store.delete('a');

    expect((await store.load()).map((track) => track.id), ['b']);
    expect((await TrackStore().load()).map((track) => track.id), ['b']);
  });

  test('exportGpx input matches the stored track', () async {
    final store = TrackStore();
    await store.add(_track('a'));

    final gpx = await store.exportGpx('a');
    expect(gpx, isNotNull);
    final decoded = decodeGpx(gpx!);
    expect(decoded, hasLength(2));
    expect(decoded.first.lat, closeTo(18.65, 1e-9));
    expect(decoded.last.lng, closeTo(73.941, 1e-9));

    expect(await store.exportGpx('missing'), isNull);
  });

  test('elevation and ascent/descent round-trip through storage', () async {
    final withElevation = Track.fromPoints(
      id: 'elev',
      name: 'Hill Ride',
      points: [
        TrackPoint(
          lat: 18.60,
          lng: 73.90,
          elevationM: 540,
          time: DateTime.utc(2026, 10, 24, 6),
        ),
        TrackPoint(
          lat: 18.61,
          lng: 73.91,
          elevationM: 560,
          time: DateTime.utc(2026, 10, 24, 6, 5),
        ),
        TrackPoint(
          lat: 18.62,
          lng: 73.92,
          elevationM: 550,
          time: DateTime.utc(2026, 10, 24, 6, 10),
        ),
      ],
    );
    await TrackStore().save([withElevation]);
    final loaded = (await TrackStore().load()).single;
    expect(loaded.points.first.elevationM, 540);
    expect(loaded.stats.ascentM, greaterThan(0));
    expect(loaded.stats.descentM, greaterThan(0));
  });

  test('points, stats and tripId round-trip through storage', () async {
    final original = _track('a', tripId: 'trip_1');
    await TrackStore().save([original]);

    final loaded = (await TrackStore().load()).single;
    expect(loaded.stats.distanceM, closeTo(original.stats.distanceM, 1e-6));
    expect(loaded.stats.durationS, original.stats.durationS);
    expect(loaded.stats.maxSpeedMps, original.stats.maxSpeedMps);
    expect(loaded.points.map((point) => point.lat),
        original.points.map((point) => point.lat));
    expect(loaded.tripId, 'trip_1');
  });
}
