import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:navora/features/home/providers/map_ui_providers.dart';
import 'package:navora/features/trips/providers/trip_providers.dart';
import 'package:navora/shared/models/trip.dart';

/// Saved-trips list (TRIP-005 scope).
///
/// Hydrates from [savedTripIdsProvider] (ordered by save time, oldest first)
/// and renders newest-saved first. Saved ids survive restarts via prefs, so a
/// saved id without a currently loaded trip renders an explicit
/// "Unavailable trip" row whose remove action still works — never a
/// fabricated title.
class SavedTripsScreen extends ConsumerWidget {
  const SavedTripsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final savedIds = ref.watch(savedTripIdsProvider);
    final trips = ref.watch(watchTripsProvider).value ?? const <Trip>[];
    final byId = {for (final trip in trips) trip.id: trip};
    // Most recently saved on top (savedTime order, reversed).
    final ordered = savedIds.reversed.toList(growable: false);

    return Scaffold(
      appBar: AppBar(title: const Text('Saved trips')),
      body: ordered.isEmpty
          ? const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text('No saved trips yet — save a trip from the map.'),
              ),
            )
          : ListView.builder(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
              itemCount: ordered.length,
              itemBuilder: (context, index) {
                final id = ordered[index];
                return _SavedTripRow(id: id, trip: byId[id]);
              },
            ),
    );
  }
}

class _SavedTripRow extends ConsumerWidget {
  final String id;
  final Trip? trip;

  const _SavedTripRow({required this.id, required this.trip});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final trip = this.trip;
    final semanticsName = trip?.name ?? id;
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        title: Text(trip?.name ?? 'Unavailable trip'),
        subtitle: trip == null
            ? const Text('Saved trip not loaded')
            : Text(
                '${trip.joinCode} · ${trip.origin} → ${trip.destination}',
              ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Semantics(
              label: 'Open saved trip $semanticsName',
              button: true,
              child: IconButton(
                icon: const Icon(Icons.open_in_new),
                tooltip: 'Open saved trip',
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                onPressed: () {
                  ref.read(selectedTripIdProvider.notifier).state = id;
                  Navigator.of(context).maybePop();
                },
              ),
            ),
            Semantics(
              label: 'Remove saved trip $semanticsName',
              button: true,
              child: IconButton(
                icon: const Icon(Icons.delete_outline),
                tooltip: 'Remove saved trip',
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                onPressed: () async {
                  await toggleSavedTrip(ref, id);
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
