import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:navora/features/tracks/data/gpx_codec.dart';
import 'package:navora/features/tracks/data/track_models.dart';

/// Versioned JSON persistence for tracks.
///
/// Deliberately a separate prefs key from bookmarks (W1-3 owns that store):
/// a corrupt/foreign track file must never take bookmarks down with it and
/// vice versa. Loading degrades to `[]` on corruption or an unknown schema
/// version — it never throws into the UI.
class TrackStore {
  static const String storageKey = 'navora_tracks_v1';
  static const int schemaVersion = 1;

  TrackStore({Future<SharedPreferences> Function()? prefs})
      : _prefs = prefs ?? SharedPreferences.getInstance;

  final Future<SharedPreferences> Function() _prefs;

  /// All stored tracks (newest save last). Empty on corruption.
  Future<List<Track>> load() async {
    try {
      final prefs = await _prefs();
      final raw = prefs.getString(storageKey);
      if (raw == null || raw.isEmpty) return const [];
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return const [];
      if (decoded['version'] != schemaVersion) return const [];
      final tracks = decoded['tracks'];
      if (tracks is! List) return const [];
      final out = <Track>[];
      for (final rawTrack in tracks) {
        if (rawTrack is! Map<String, dynamic>) continue;
        try {
          out.add(Track.fromMap(rawTrack));
        } catch (_) {
          // Skip one broken row instead of losing the whole store.
        }
      }
      return List<Track>.unmodifiable(out);
    } catch (_) {
      return const [];
    }
  }

  /// Replaces the stored list (versioned envelope).
  Future<void> save(List<Track> tracks) async {
    try {
      final prefs = await _prefs();
      await prefs.setString(
        storageKey,
        jsonEncode({
          'version': schemaVersion,
          'tracks': [for (final track in tracks) track.toMap()],
        }),
      );
    } catch (_) {
      // Persist failed: in-memory callers keep their list, never throw.
    }
  }

  /// Appends [track] (no-op duplicate ids are replaced to stay idempotent).
  Future<List<Track>> add(Track track) async {
    final tracks = List<Track>.from(await load())
      ..removeWhere((existing) => existing.id == track.id)
      ..add(track);
    await save(tracks);
    return tracks;
  }

  /// Removes only [id]; other tracks are untouched.
  Future<List<Track>> delete(String id) async {
    final tracks = List<Track>.from(await load())
      ..removeWhere((track) => track.id == id);
    await save(tracks);
    return tracks;
  }

  /// GPX for [id], or null when the track is unknown (import/export flow).
  Future<String?> exportGpx(String id) async {
    final tracks = await load();
    for (final track in tracks) {
      if (track.id == id) return encodeGpx(track: track);
    }
    return null;
  }

  /// GeoJSON for [id], or null when the track is unknown.
  Future<String?> exportGeoJson(String id) async {
    final tracks = await load();
    for (final track in tracks) {
      if (track.id == id) return encodeGeoJson(track);
    }
    return null;
  }
}
