import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navora/features/home/providers/search_history_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Mounts a [Consumer] on [container] and captures its [WidgetRef], so the
/// WidgetRef-typed persistence helpers can be exercised in tests (same seam
/// as the map-style tests).
Future<WidgetRef> _widgetRef(WidgetTester t, ProviderContainer c) async {
  WidgetRef? captured;
  await t.pumpWidget(
    UncontrolledProviderScope(
      container: c,
      child: Consumer(
        builder: (context, ref, _) {
          captured = ref;
          return const SizedBox();
        },
      ),
    ),
  );
  return captured!;
}

SearchHistoryEntry entry(String query,
        {double lat = 18.5, double lng = 73.9, DateTime? at}) =>
    SearchHistoryEntry(
      query: query,
      lat: lat,
      lng: lng,
      at: at ?? DateTime.fromMillisecondsSinceEpoch(1000),
    );

void main() {
  group('mergeSearchHistory (MRU)', () {
    test('newest first and duplicates move to the top', () {
      var history = <SearchHistoryEntry>[];
      history = mergeSearchHistory(history, entry('pune'));
      history = mergeSearchHistory(history, entry('wada'));
      expect(history.map((e) => e.query), ['wada', 'pune']);
      final newer =
          entry('Pune ', at: DateTime.fromMillisecondsSinceEpoch(5000));
      history = mergeSearchHistory(history, newer);
      // Case/whitespace-insensitive dedupe: the newest query is trimmed and
      // moves to the top instead of duplicating "pune".
      expect(history.map((e) => e.query), ['Pune', 'wada']);
      expect(history, hasLength(2));
      expect(history.first.at.millisecondsSinceEpoch, 5000);
    });

    test('caps at 10 entries, dropping the oldest', () {
      var history = <SearchHistoryEntry>[];
      for (var i = 0; i < 14; i++) {
        history = mergeSearchHistory(
          history,
          entry('q$i', at: DateTime.fromMillisecondsSinceEpoch(1000 + i)),
        );
      }
      expect(history, hasLength(maxSearchHistory));
      expect(history.first.query, 'q13');
      expect(history.last.query, 'q4');
      expect(history.map((e) => e.query).toSet(), hasLength(maxSearchHistory));
    });

    test('blank query is ignored', () {
      final history =
          mergeSearchHistory(const <SearchHistoryEntry>[], entry('   '));
      expect(history, isEmpty);
    });
  });

  group('encode/decode', () {
    test('round-trips entries', () {
      final entries = [entry('pune'), entry('wada', lat: 18.52, lng: 73.85)];
      final decoded = decodeSearchHistory(encodeSearchHistory(entries));
      expect(decoded, hasLength(2));
      expect(decoded[0].query, 'pune');
      expect(decoded[1].lat, closeTo(18.52, 1e-9));
      expect(decoded[1].at.millisecondsSinceEpoch, 1000);
    });

    test('corrupted JSON degrades to empty, never throws', () {
      expect(decodeSearchHistory(null), isEmpty);
      expect(decodeSearchHistory(''), isEmpty);
      expect(decodeSearchHistory('{not json'), isEmpty);
      expect(decodeSearchHistory('"a string"'), isEmpty);
      expect(decodeSearchHistory('{"query":"x"}'), isEmpty);
      expect(decodeSearchHistory('42'), isEmpty);
      expect(decodeSearchHistory('[1,2,3]'), isEmpty);
      // Partially valid payloads keep only the usable rows.
      expect(
        decodeSearchHistory(
          '[{"query":"ok","lat":18.5,"lng":73.9,"at":1000},'
          '{"query":"","lat":1,"lng":2,"at":3},'
          '{"lat":1,"lng":2,"at":3},'
          '{"query":"bad-lat","lat":"x","lng":2,"at":3}]',
        ).map((e) => e.query),
        ['ok'],
      );
    });

    test('decode caps at 10 and preserves order', () {
      final raw = encodeSearchHistory(
        [for (var i = 0; i < 15; i++) entry('q$i')],
      );
      final decoded = decodeSearchHistory(raw);
      expect(decoded, hasLength(maxSearchHistory));
      expect(decoded.first.query, 'q0');
    });
  });

  group('persistence (shared_preferences navora_search_history)', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    testWidgets('added entry lands in state and prefs, and rehydrates',
        (t) async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final ref = await _widgetRef(t, container);
      await addSearchHistory(ref, entry('pune'));
      expect(container.read(searchHistoryProvider), hasLength(1));

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(searchHistoryKey), isNotNull);

      // Restart: a fresh container rehydrates from the same prefs.
      final restarted = ProviderContainer();
      addTearDown(restarted.dispose);
      final ref2 = await _widgetRef(t, restarted);
      await loadSearchHistory(ref2);
      expect(
          restarted.read(searchHistoryProvider).map((e) => e.query), ['pune']);
    });

    testWidgets('selected suggestion is persisted with its coordinates',
        (t) async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final ref = await _widgetRef(t, container);
      await addSearchHistory(
          ref, entry('fuel near me', lat: 18.51, lng: 73.91));
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(searchHistoryKey)!;
      expect(raw, contains('fuel near me'));
      expect(raw, contains('18.51'));
      expect(raw, contains('73.91'));
    });

    testWidgets('clear-all empties state and storage', (t) async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final ref = await _widgetRef(t, container);
      await addSearchHistory(ref, entry('pune'));
      await addSearchHistory(ref, entry('wada'));
      expect(container.read(searchHistoryProvider), hasLength(2));
      await clearSearchHistory(ref);
      expect(container.read(searchHistoryProvider), isEmpty);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(searchHistoryKey), isNull);

      // A clear survives restart (nothing left to rehydrate).
      final restarted = ProviderContainer();
      addTearDown(restarted.dispose);
      final ref2 = await _widgetRef(t, restarted);
      await loadSearchHistory(ref2);
      expect(restarted.read(searchHistoryProvider), isEmpty);
    });

    testWidgets('corrupt stored JSON loads as empty, never throws',
        (t) async {
      SharedPreferences.setMockInitialValues({
        searchHistoryKey: '{corrupt',
      });
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final ref = await _widgetRef(t, container);
      await loadSearchHistory(ref);
      expect(container.read(searchHistoryProvider), isEmpty);
    });
  });
}
