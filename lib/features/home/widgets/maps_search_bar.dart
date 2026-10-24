import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:navora/features/auth/providers/auth_providers.dart';
import 'package:navora/features/home/places/geocode_repository.dart';
import 'package:navora/features/home/places/photon_repository.dart';
import 'package:navora/features/home/places/places_repository.dart';
import 'package:navora/features/home/providers/map_ui_providers.dart';
import 'package:navora/features/home/providers/search_history_provider.dart';

/// Cache-first place suggestions: Photon autocomplete primary, Nominatim
/// fallback when Photon yields nothing. Results are cached per normalized
/// query + rounded location ([SearchCache.keyFor]) so repeated keystrokes
/// and re-entries never re-hit the demo servers. Never throws — every
/// failure degrades to `[]`. [client] is injectable for tests.
Future<List<PlaceSearchResult>> fetchSuggestions({
  required PlacesRepository places,
  required SearchCache cache,
  required String query,
  double? lat,
  double? lng,
  http.Client? client,
}) async {
  final q = query.trim();
  if (q.length < 3) return const [];
  final key = SearchCache.keyFor(q, lat, lng);
  final hit = cache.get(key);
  if (hit != null) return hit;
  final photon = await places.searchPhoton(
    query: q,
    lat: lat,
    lng: lng,
    client: client,
  );
  final results = photon.isNotEmpty
      ? photon
      : await places.searchPlaces(
          query: q,
          lat: lat,
          lng: lng,
          client: client,
        );
  // Never cache empties: a transient failure must not poison the query
  // for the full TTL — the next identical search re-hits the network.
  if (results.isNotEmpty) cache.put(key, results);
  return results;
}

/// Floating maps-home search bar.
///
/// Leading 48dp menu button ([onMenuTap]), expanding `Search here`
/// field, trailing mic stub + avatar. Typing filters local trips via
/// [searchQueryProvider] AND fetches keyless suggestions (Photon primary,
/// Nominatim fallback; debounced 600ms, min 3 chars, viewport-biased from
/// [mapViewportProvider], TTL-cached) into [searchResultsProvider];
/// [searchingProvider] drives the dropdown spinner. Selecting a result is
/// the dropdown's job (see MapShell).
///
/// W1-2 adds: viewport bias from the visible camera centre (not the old
/// fixed Pune centre) and an MRU recent-searches dropdown with a clear-all
/// action, hydrated from [searchHistoryProvider].
class MapsSearchBar extends ConsumerStatefulWidget {
  const MapsSearchBar({
    super.key,
    required this.onMenuTap,
    this.places,
    this.cache,
    this.client,
  });

  final VoidCallback onMenuTap;

  /// Injectable seams for widget tests; production leaves these null.
  final PlacesRepository? places;
  final SearchCache? cache;
  final http.Client? client;

  @override
  ConsumerState<MapsSearchBar> createState() => _MapsSearchBarState();
}

class _MapsSearchBarState extends ConsumerState<MapsSearchBar> {
  late final PlacesRepository _places = widget.places ?? PlacesRepository();
  late final SearchCache _cache = widget.cache ?? SearchCache();
  final _controller = TextEditingController();
  Timer? _debounce;
  int _token = 0;
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _focus.addListener(_onFocusChanged);
    // One-shot hydrate of the recent searches; failures stay in memory.
    unawaited(loadSearchHistory(ref));
  }

  void _onFocusChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _focus.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _onChanged(String v) {
    ref.read(searchQueryProvider.notifier).state = v;
    ref.read(searchFocusProvider.notifier).state = null;
    _debounce?.cancel();
    final q = v.trim();
    if (q.length < 3) {
      ref.read(searchResultsProvider.notifier).state = const [];
      ref.read(searchingProvider.notifier).state = false;
      return;
    }
    ref.read(searchingProvider.notifier).state = true;
    final myToken = ++_token;
    _debounce = Timer(const Duration(milliseconds: 600), () async {
      // Organic Maps parity: bias to the MAP the user is looking at, with
      // the GPS fix only as a fallback.
      final bias = searchBias(
        viewport: ref.read(mapViewportProvider),
        me: ref.read(myPositionProvider),
      );
      final results = await fetchSuggestions(
        places: _places,
        cache: _cache,
        query: q,
        lat: bias.latitude,
        lng: bias.longitude,
        client: widget.client,
      );
      if (!mounted || myToken != _token) return; // Stale: a newer keystroke won.
      ref.read(searchResultsProvider.notifier).state = results;
      ref.read(searchingProvider.notifier).state = false;
    });
  }

  /// Records the selected suggestion in the MRU history (search.history
  /// parity). Triggered by any [searchFocusProvider] write — including a
  /// tap in MapShell's suggestion dropdown.
  void _recordSelection(PlaceSearchResult result) {
    final typed = ref.read(searchQueryProvider).trim();
    unawaited(
      addSearchHistory(
        ref,
        SearchHistoryEntry(
          query: typed.isEmpty ? result.title : typed,
          lat: result.lat,
          lng: result.lng,
          at: DateTime.now(),
        ),
      ),
    );
  }

  /// Re-runs a recent search: flies to its saved place and moves it to the
  /// top of the MRU list (via the [searchFocusProvider] listener).
  void _onRecentTap(SearchHistoryEntry entry) {
    _controller.text = entry.query;
    ref.read(searchQueryProvider.notifier).state = entry.query;
    ref.read(searchResultsProvider.notifier).state = const [];
    ref.read(searchingProvider.notifier).state = false;
    _focus.unfocus();
    ref.read(searchFocusProvider.notifier).state = PlaceSearchResult(
      title: entry.query,
      subtitle: '',
      lat: entry.lat,
      lng: entry.lng,
    );
  }

  @override
  Widget build(BuildContext context) {
    // Nav ops `Search along route` row pulls focus here via the nonce.
    ref.listen<int>(searchFieldFocusNonceProvider, (_, _) {
      if (mounted) _focus.requestFocus();
    });
    ref.listen<PlaceSearchResult?>(searchFocusProvider, (_, next) {
      if (next == null) return;
      _recordSelection(next);
    });
    final user = ref.watch(authStateProvider).value;
    final initial =
        (user?.displayName?.trim().isNotEmpty ?? false
                ? user!.displayName![0]
                : user?.email?.trim().isNotEmpty ?? false
                ? user!.email![0]
                : 'V')
            .toUpperCase();
    final history = ref.watch(searchHistoryProvider);
    final query = ref.watch(searchQueryProvider);
    final showRecents =
        _focus.hasFocus && query.trim().length < 3 && history.isNotEmpty;

    final bar = Material(
      elevation: 3,
      borderRadius: BorderRadius.circular(28),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Row(
          children: [
            Semantics(
              label: 'Open Navora menu',
              button: true,
              child: IconButton(
                icon: const Icon(Icons.menu),
                tooltip: 'Open Navora menu',
                constraints: const BoxConstraints(
                  minWidth: 48,
                  minHeight: 48,
                ),
                onPressed: widget.onMenuTap,
              ),
            ),
            Expanded(
              child: TextField(
                controller: _controller,
                focusNode: _focus,
                decoration: const InputDecoration(
                  labelText: 'Search here',
                  hintText: 'Search here',
                  border: InputBorder.none,
                ),
                onChanged: _onChanged,
              ),
            ),
            Semantics(
              label: 'Voice search',
              button: true,
              child: IconButton(
                icon: const Icon(Icons.mic),
                tooltip: 'Voice search',
                constraints: const BoxConstraints(
                  minWidth: 48,
                  minHeight: 48,
                ),
                onPressed: () => ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Voice search coming in P1')),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(right: 4),
              child: CircleAvatar(radius: 16, child: Text(initial)),
            ),
          ],
        ),
      ),
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        bar,
        if (showRecents)
          _RecentSearchesCard(
            entries: history,
            onTap: _onRecentTap,
            onClear: () => unawaited(clearSearchHistory(ref)),
          ),
      ],
    );
  }
}

/// Recent-search dropdown (search.history parity).
///
/// Rows are >= 48 dp, labelled with their query and re-run the search at the
/// saved coordinates; the clear-all action is a labelled 48 dp button.
class _RecentSearchesCard extends StatelessWidget {
  const _RecentSearchesCard({
    required this.entries,
    required this.onTap,
    required this.onClear,
  });

  final List<SearchHistoryEntry> entries;
  final ValueChanged<SearchHistoryEntry> onTap;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Material(
        elevation: 4,
        borderRadius: BorderRadius.circular(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                const Padding(
                  padding: EdgeInsets.only(left: 16),
                  child: Text('Recent searches'),
                ),
                const Spacer(),
                ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 48),
                  child: Center(
                    child: Semantics(
                      label: 'Clear search history',
                      button: true,
                      excludeSemantics: true,
                      child: TextButton(
                        style: TextButton.styleFrom(
                          minimumSize: const Size(48, 48),
                        ),
                        onPressed: onClear,
                        child: const Text('Clear'),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            // Bounded + scrollable so 10 recents never overflow the shell
            // column (the card floats above the map).
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 280),
              child: ListView(
                shrinkWrap: true,
                padding: EdgeInsets.zero,
                children: [
                  for (final entry in entries)
                    Semantics(
                      label: 'Recent search: ${entry.query}',
                      button: true,
                      excludeSemantics: true,
                      child: ListTile(
                        leading: const Icon(Icons.history, size: 20),
                        title: Text(
                          entry.query,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        onTap: () => onTap(entry),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
