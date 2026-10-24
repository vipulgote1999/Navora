import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A recent search: the typed query plus the place it resolved to.
///
/// Organic Maps keeps a search history that is re-runnable and clearable
/// (search.history parity); Navora persists an MRU list of at most
/// [maxSearchHistory] entries in shared_preferences.
class SearchHistoryEntry {
  final String query;
  final double lat;
  final double lng;
  final DateTime at;

  const SearchHistoryEntry({
    required this.query,
    required this.lat,
    required this.lng,
    required this.at,
  });

  Map<String, Object?> toJson() => {
        'query': query,
        'lat': lat,
        'lng': lng,
        'at': at.millisecondsSinceEpoch,
      };

  /// Parses one stored entry; unusable rows return null (never throws).
  static SearchHistoryEntry? fromJson(dynamic json) {
    if (json is! Map<String, dynamic>) return null;
    final query = (json['query'] as String?)?.trim();
    if (query == null || query.isEmpty) return null;
    final lat = _finite(json['lat']);
    final lng = _finite(json['lng']);
    if (lat == null || lng == null) return null;
    if (lat.abs() > 90 || lng.abs() > 180) return null;
    final atMs = (json['at'] as num?)?.toInt() ?? 0;
    return SearchHistoryEntry(
      query: query,
      lat: lat,
      lng: lng,
      at: DateTime.fromMillisecondsSinceEpoch(atMs),
    );
  }

  static double? _finite(dynamic v) {
    final d = v is num ? v.toDouble() : double.tryParse('$v');
    if (d == null || !d.isFinite) return null;
    return d;
  }
}

/// Prefs key holding the JSON-encoded MRU history.
const searchHistoryKey = 'navora_search_history';

/// Organic Maps parity: the recent-search list shows at most 10 entries.
const maxSearchHistory = 10;

/// Recent searches, newest first. Hydrated once on startup by
/// [loadSearchHistory]; every failure keeps the in-memory list and never
/// throws (charter §3.3).
final searchHistoryProvider =
    StateProvider<List<SearchHistoryEntry>>((ref) => const []);

/// Adds [entry] at the top (dup queries move to the top, trimmed and
/// case-insensitive), capping at [max]. Pure: no I/O.
List<SearchHistoryEntry> mergeSearchHistory(
  List<SearchHistoryEntry> current,
  SearchHistoryEntry entry, {
  int max = maxSearchHistory,
}) {
  final query = entry.query.trim();
  if (query.isEmpty) return current;
  final merged = SearchHistoryEntry(
    query: query,
    lat: entry.lat,
    lng: entry.lng,
    at: entry.at,
  );
  final key = query.toLowerCase();
  final out = <SearchHistoryEntry>[
    merged,
    ...current.where((e) => e.query.trim().toLowerCase() != key),
  ];
  if (out.length <= max) return out;
  return out.sublist(0, max);
}

/// Decodes stored history JSON. Corrupt/wrong-shaped payloads degrade to an
/// empty list, dropping only unusable rows.
List<SearchHistoryEntry> decodeSearchHistory(String? raw) {
  if (raw == null || raw.trim().isEmpty) return const [];
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! List) return const [];
    final out = <SearchHistoryEntry>[];
    for (final item in decoded) {
      if (out.length >= maxSearchHistory) break;
      final entry = SearchHistoryEntry.fromJson(item);
      if (entry != null) out.add(entry);
    }
    return out;
  } catch (_) {
    return const [];
  }
}

/// Encodes history for storage.
String encodeSearchHistory(List<SearchHistoryEntry> entries) =>
    jsonEncode([for (final e in entries) e.toJson()]);

/// One-shot hydrate from shared_preferences. Silent on failure.
Future<void> loadSearchHistory(WidgetRef ref) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    ref.read(searchHistoryProvider.notifier).state =
        decodeSearchHistory(prefs.getString(searchHistoryKey));
  } catch (_) {
    // Offline/corrupt prefs: keep the in-memory list, never throw.
  }
}

/// Merges [entry] into the MRU list and persists it. Silent on failure.
Future<void> addSearchHistory(WidgetRef ref, SearchHistoryEntry entry) async {
  final merged = mergeSearchHistory(ref.read(searchHistoryProvider), entry);
  ref.read(searchHistoryProvider.notifier).state = merged;
  try {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(searchHistoryKey, encodeSearchHistory(merged));
  } catch (_) {
    // Persist failed: in-memory state still updated, never throw.
  }
}

/// Clear-all: empties the list and removes the stored key.
Future<void> clearSearchHistory(WidgetRef ref) async {
  ref.read(searchHistoryProvider.notifier).state = const [];
  try {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(searchHistoryKey);
  } catch (_) {
    // Persist failed: in-memory clear still applies, never throw.
  }
}
