import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:latlong2/latlong.dart';
import 'package:navora/features/tracks/data/track_files.dart';
import 'package:navora/features/tracks/data/track_models.dart';
import 'package:navora/features/tracks/data/track_recorder.dart';
import 'package:navora/features/tracks/data/track_store.dart';

/// Versioned JSON track store (separate prefs key from bookmarks).
final trackStoreProvider = Provider<TrackStore>((ref) => TrackStore());

/// App-wide recorder instance: one recording at a time, shared by the map
/// chip, the trip sheet and the tracks screen. Disposed with the container.
final trackRecorderProvider = Provider<TrackRecorder>((ref) {
  final recorder = TrackRecorder();
  ref.onDispose(recorder.dispose);
  return recorder;
});

/// Persisted tracks (newest save last). Invalidate after add/delete.
final tracksProvider = FutureProvider<List<Track>>((ref) {
  return ref.watch(trackStoreProvider).load();
});

/// GPX import picker (overridden in widget tests).
final trackImportPickerProvider = Provider<TrackFilePicker>(
  (ref) => pickTrackFile,
);

/// GPX share/export action (overridden in widget tests).
final trackShareProvider = Provider<TrackSharer>((ref) => shareTrackFile);

/// Polyline for the map track overlay: the active recording while recording,
/// or a track the user chose to show on the map. One provider -> one line in
/// [ConvoyMap] (never one annotation per point — audit §6.7).
final trackOverlayProvider = StateProvider<List<LatLng>>((ref) => const []);

/// Tracks tagged with [tripId] (trip memory), newest first.
List<Track> tracksForTrip(List<Track> tracks, String? tripId) {
  if (tripId == null) return const [];
  return [
    for (final track in tracks.reversed)
      if (track.tripId == tripId) track,
  ];
}

/// Stops the recorder, persists the finished track (when it passes the
/// empty guard) and refreshes [tracksProvider]. Returns null when the
/// recording was too short to save.
Future<Track?> finishTrackRecording(WidgetRef ref) async {
  final result = ref.read(trackRecorderProvider).stop();
  final track = result.track;
  if (track == null) return null;
  await ref.read(trackStoreProvider).add(track);
  ref.invalidate(tracksProvider);
  return track;
}
