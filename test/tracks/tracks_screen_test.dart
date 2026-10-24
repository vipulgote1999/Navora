import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:navora/features/tracks/data/gpx_codec.dart';
import 'package:navora/features/tracks/data/track_files.dart';
import 'package:navora/features/tracks/data/track_models.dart';
import 'package:navora/features/tracks/data/track_store.dart';
import 'package:navora/features/tracks/providers/track_providers.dart';
import 'package:navora/features/tracks/ui/tracks_screen.dart';

Track _track() => Track.fromPoints(
      id: 'track_a',
      name: 'Morning Ride',
      points: [
        TrackPoint(
          lat: 18.6500,
          lng: 73.9400,
          speedMps: 6,
          time: DateTime.utc(2026, 10, 24, 6, 0, 0),
        ),
        TrackPoint(
          lat: 18.6550,
          lng: 73.9450,
          speedMps: 8,
          time: DateTime.utc(2026, 10, 24, 6, 0, 20),
        ),
      ],
    );

/// Records what the screen would share, without touching the share plugin.
class _ShareRecorder {
  final List<String> names = [];
  final List<String> contents = [];

  Future<void> call(String name, String contents) async {
    names.add(name);
    this.contents.add(contents);
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<(ProviderContainer, TrackStore)> pumpTracks(
    WidgetTester t, {
    List<Track> seed = const [],
    TrackFilePicker? picker,
    _ShareRecorder? sharer,
  }) async {
    final store = TrackStore();
    if (seed.isNotEmpty) await store.save(seed);
    final container = ProviderContainer(
      overrides: [
        trackStoreProvider.overrideWithValue(store),
        if (picker != null) trackImportPickerProvider.overrideWithValue(picker),
        if (sharer != null) trackShareProvider.overrideWithValue(sharer.call),
      ],
    );
    addTearDown(container.dispose);
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: TracksScreen()),
      ),
    );
    await t.pumpAndSettle();
    return (container, store);
  }

  testWidgets('empty state offers a 48dp Record action', (t) async {
    final (container, _) = await pumpTracks(t);
    expect(find.textContaining('No tracks yet'), findsOneWidget);
    final record = find.bySemanticsLabel('Start track recording');
    expect(record, findsOneWidget);
    final size = t.getSize(record);
    expect(size.width, greaterThanOrEqualTo(48));
    expect(size.height, greaterThanOrEqualTo(48));

    await t.tap(record);
    await t.pumpAndSettle();
    expect(container.read(trackRecorderProvider).isRecording, isTrue);
  });

  testWidgets('list rows show distance/duration/date with 48dp actions',
      (t) async {
    await pumpTracks(t, seed: [_track()]);

    expect(find.text('Morning Ride'), findsOneWidget);
    expect(find.textContaining('km'), findsOneWidget);
    expect(find.textContaining('2026-10-24'), findsOneWidget);

    for (final label in [
      'Share track Morning Ride',
      'Delete track Morning Ride',
      'Show track Morning Ride on map',
    ]) {
      final finder = find.bySemanticsLabel(label);
      expect(finder, findsOneWidget, reason: label);
      final size = t.getSize(finder);
      expect(size.width, greaterThanOrEqualTo(48), reason: label);
      expect(size.height, greaterThanOrEqualTo(48), reason: label);
    }
  });

  testWidgets('rows show ascent/descent when elevation exists and honest '
      'dashes when it does not', (t) async {
    final withElevation = Track.fromPoints(
      id: 'elev_a',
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
      ],
    );
    await pumpTracks(t, seed: [_track(), withElevation]);

    expect(find.textContaining('Ascent'), findsWidgets);
    expect(find.textContaining('Descent'), findsWidgets);
    expect(find.textContaining('20 m'), findsWidgets);
    // The flat GPS-only track has no fabricated zero: it reads as unknown.
    expect(find.textContaining('—'), findsWidgets);
  });

  testWidgets('delete removes the track and persists', (t) async {
    final (container, store) = await pumpTracks(t, seed: [_track()]);
    await t.tap(find.bySemanticsLabel('Delete track Morning Ride'));
    await t.pumpAndSettle();

    expect(find.text('Morning Ride'), findsNothing);
    expect(await store.load(), isEmpty);
    expect(find.text('Track deleted'), findsOneWidget);
  });

  testWidgets('import decodes a GPX file and adds it to the list', (t) async {
    final imported = Track.fromPoints(
      id: 'file_track',
      name: 'Imported Ride',
      points: [
        TrackPoint(
          lat: 18.70,
          lng: 73.80,
          time: DateTime.utc(2026, 10, 20, 7),
        ),
        TrackPoint(
          lat: 18.71,
          lng: 73.81,
          time: DateTime.utc(2026, 10, 20, 7, 5),
        ),
      ],
    );
    final (container, store) = await pumpTracks(
      t,
      picker: () async => TrackFile(
        name: 'imported.gpx',
        contents: encodeGpx(track: imported),
      ),
    );

    await t.tap(find.bySemanticsLabel('Import GPX track'));
    await t.pumpAndSettle();

    expect(find.textContaining('imported'), findsOneWidget);
    expect((await store.load()).map((track) => track.name),
        contains('imported'));
    expect(container.read(tracksProvider).value, hasLength(1));
  });

  testWidgets('invalid import shows an inline error and adds nothing',
      (t) async {
    final (_, store) = await pumpTracks(
      t,
      picker: () async => const TrackFile(
        name: 'broken.gpx',
        contents: '<gpx><trk><trkseg><trkpt',
      ),
    );

    await t.tap(find.bySemanticsLabel('Import GPX track'));
    await t.pumpAndSettle();

    expect(find.textContaining("Couldn't import"), findsOneWidget);
    expect(await store.load(), isEmpty);
    expect(t.takeException(), isNull);
  });

  testWidgets('share sends the encoded GPX for the chosen track', (t) async {
    final sharer = _ShareRecorder();
    await pumpTracks(t, seed: [_track()], sharer: sharer);

    await t.tap(find.bySemanticsLabel('Share track Morning Ride'));
    await t.pumpAndSettle();

    expect(sharer.names, hasLength(1));
    expect(sharer.names.single, contains('.gpx'));
    final points = decodeGpx(sharer.contents.single);
    expect(points, hasLength(2));
    expect(points.first.lat, closeTo(18.65, 1e-9));
  });

  testWidgets('show-on-map publishes the track polyline and pops', (t) async {
    final (container, _) = await pumpTracks(t, seed: [_track()]);
    await t.tap(find.bySemanticsLabel('Show track Morning Ride on map'));
    await t.pumpAndSettle();

    expect(container.read(trackOverlayProvider), hasLength(2));
    expect(container.read(trackOverlayProvider).first.latitude,
        closeTo(18.65, 1e-9));
  });
}
