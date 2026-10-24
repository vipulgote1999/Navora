import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:navora/features/tracks/data/track_recorder.dart';

/// Drives a fake wall clock so throttling/pause math is deterministic.
class _FakeClock {
  DateTime now = DateTime.utc(2026, 10, 24, 6, 0, 0);
  void advance(Duration d) => now = now.add(d);
}

void main() {
  late _FakeClock clock;
  late TrackRecorder recorder;

  setUp(() {
    clock = _FakeClock();
    recorder = TrackRecorder(clock: () => clock.now);
  });

  tearDown(() => recorder.dispose());

  test('records throttled points and computes distance/time/avg/max', () {
    recorder.start();
    recorder.recordPosition(lat: 18.6500, lng: 73.9400, speedMps: 5);
    clock.advance(const Duration(milliseconds: 200));
    // Same spot 200 ms later: throttled (temporal + distance gate).
    recorder.recordPosition(lat: 18.6500, lng: 73.9400, speedMps: 99);
    clock.advance(const Duration(seconds: 1));
    recorder.recordPosition(lat: 18.6510, lng: 73.9410, speedMps: 10);
    clock.advance(const Duration(seconds: 1));
    recorder.recordPosition(lat: 18.6520, lng: 73.9420, speedMps: 8);

    final result = recorder.stop();
    expect(result.track, isNotNull);
    final track = result.track!;
    expect(track.points, hasLength(3));
    expect(track.stats.distanceM, greaterThan(200));
    expect(track.stats.distanceM, lessThan(400));
    expect(track.stats.durationS, 2);
    expect(track.stats.maxSpeedMps, 10);
    expect(track.stats.avgSpeedMps,
        closeTo(track.stats.distanceM / 2, 1e-6));
  });

  test('stop with fewer than 2 points refuses to save and reports empty', () {
    recorder.start();
    recorder.recordPosition(lat: 18.65, lng: 73.94);
    final result = recorder.stop();
    expect(result.track, isNull);
    expect(result.tooShort, isTrue);
    expect(recorder.isRecording, isFalse);
    expect(recorder.points, isEmpty);
  });

  test('pause/resume does not count paused time and keeps tripId', () {
    recorder.start(tripId: 'trip_42', name: 'Trip memory');
    recorder.recordPosition(lat: 18.6500, lng: 73.9400);
    clock.advance(const Duration(seconds: 1));
    recorder.recordPosition(lat: 18.6510, lng: 73.9410);

    recorder.pause();
    clock.advance(const Duration(seconds: 1));
    recorder.recordPosition(lat: 18.6700, lng: 73.9700); // ignored while paused
    clock.advance(const Duration(seconds: 1));
    recorder.resume();
    clock.advance(const Duration(seconds: 2));
    recorder.recordPosition(lat: 18.6520, lng: 73.9420);

    final track = recorder.stop().track!;
    expect(track.tripId, 'trip_42');
    expect(track.points, hasLength(3));
    // 1s before pause + 2s after resume; the paused second is excluded.
    expect(track.stats.durationS, 3);
  });

  test('start is idempotent and never opens a second listener', () {
    final source =
        File('lib/features/tracks/data/track_recorder.dart').readAsStringSync();
    // Audit §6.13: the recorder must consume positions via callback, never
    // subscribe to the geolocator stream itself.
    expect(source, isNot(contains('Geolocator')));
    expect(source, isNot(contains('getPositionStream')));

    recorder.start();
    recorder.start();
    expect(recorder.isRecording, isTrue);
    recorder.recordPosition(lat: 18.65, lng: 73.94);
    clock.advance(const Duration(seconds: 1));
    recorder.recordPosition(lat: 18.651, lng: 73.941);
    expect(recorder.points, hasLength(2));
  });

  test('records per-point elevation and accumulates ascent/descent', () {
    recorder.start();
    recorder.recordPosition(lat: 18.6500, lng: 73.9400, elevationM: 100);
    clock.advance(const Duration(seconds: 1));
    recorder.recordPosition(lat: 18.6510, lng: 73.9410, elevationM: 102);
    clock.advance(const Duration(seconds: 1));
    recorder.recordPosition(lat: 18.6520, lng: 73.9420, elevationM: 105);
    clock.advance(const Duration(seconds: 1));
    recorder.recordPosition(lat: 18.6530, lng: 73.9430, elevationM: 100);

    final track = recorder.stop().track!;
    expect(track.points.map((point) => point.elevationM),
        [100.0, 102.0, 105.0, 100.0]);
    // +2 ignored (below the 3 m noise threshold), +5 ascent, -5 descent.
    expect(track.stats.ascentM, closeTo(5, 0.5));
    expect(track.stats.descentM, closeTo(5, 0.5));
  });

  test('missing elevation keeps ascent/descent unknown, never fabricated', () {
    recorder.start();
    recorder.recordPosition(lat: 18.6500, lng: 73.9400, speedMps: 5);
    clock.advance(const Duration(seconds: 1));
    recorder.recordPosition(lat: 18.6510, lng: 73.9410, speedMps: 5);

    final track = recorder.stop().track!;
    expect(track.points.every((point) => point.elevationM == null), isTrue);
    expect(track.stats.ascentM, isNull);
    expect(track.stats.descentM, isNull);
  });

  test('notifies listeners on start/sample/pause/stop', () {
    var notifications = 0;
    recorder.addListener(() => notifications++);
    recorder.start();
    recorder.recordPosition(lat: 18.65, lng: 73.94);
    clock.advance(const Duration(seconds: 1));
    recorder.recordPosition(lat: 18.651, lng: 73.941);
    recorder.pause();
    recorder.resume();
    recorder.stop();
    expect(notifications, greaterThanOrEqualTo(5));
  });
}
