import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:navora/core/utils/eta_label.dart';
import 'package:navora/features/home/places/category_taxonomy.dart';
import 'package:navora/features/home/places/poi_icons.dart';
import 'package:navora/features/home/providers/map_ui_providers.dart';
import 'package:navora/features/trips/providers/trip_providers.dart';
import 'package:navora/shared/models/trip.dart';

/// Horizontal assist chips under the maps-home search bar.
///
/// `Ask Navora` (stub), `ActiveTrip · ETA` (mock straight-line
/// [formatEtaLabel] distance 12.5 km), then the W1-2 category filter chips:
/// `All` plus the featured groups of the authored taxonomy (`Food`,
/// `Fuel`, `Parking`, `Shopping`, `Hotels`, …). Selecting one writes
/// [poiCategoryFilterProvider], which re-queries POI pins for the visible
/// viewport (see [ConvoyMap]).
///
/// All chips are at least 48dp tall; category chips expose selected
/// semantics and pair an icon with the label (colour is never the only cue).
class AssistChips extends ConsumerWidget {
  const AssistChips({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tripsAsync = ref.watch(watchTripsProvider);
    final selectedId = ref.watch(selectedTripIdProvider);
    // Loading shows the same empty text as no-trips; error shows retry.
    if (tripsAsync.hasError) {
      return SizedBox(
        height: 56,
        child: Center(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text("Couldn't load trips"),
              const SizedBox(width: 8),
              ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: TextButton(
                  onPressed: () => ref.invalidate(watchTripsProvider),
                  child: const Text('Retry'),
                ),
              ),
            ],
          ),
        ),
      );
    }
    final trips = tripsAsync.value ?? const <Trip>[];
    final resolvedId = activeTripId(trips, selectedId);
    Trip? active;
    if (resolvedId != null) {
      for (final t in trips) {
        if (t.id == resolvedId) active = t;
      }
    }
    active ??= trips.isNotEmpty ? trips.last : null;
    final activeLabel = active?.name ?? 'ActiveTrip';
    final etaLabel = '$activeLabel · ${formatEtaLabel(12.5)}';

    Widget chip(Widget child) => ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 48),
      child: Center(child: child),
    );

    void comingSoon() => ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('Coming in P1')));

    final filter = ref.watch(poiCategoryFilterProvider);
    final taxonomy = ref.watch(categoryTaxonomyProvider).value;
    final groups = taxonomy == null
        ? const <CategoryGroup>[]
        : taxonomy.groups.where((g) => g.featured).toList(growable: false);

    Widget categoryChip(CategoryGroup group) {
      final selected = filter?.id == group.id;
      return chip(
        Semantics(
          key: ValueKey<String>('category-chip-${group.id}'),
          label: '${group.label} category',
          button: true,
          selected: selected,
          excludeSemantics: true,
          child: FilterChip(
            avatar: Icon(categoryIconData(group.icon), size: 18),
            label: Text(group.label),
            selected: selected,
            showCheckmark: false,
            materialTapTargetSize: MaterialTapTargetSize.padded,
            onSelected: (_) {
              ref.read(poiCategoryFilterProvider.notifier).state =
                  selected ? null : group;
            },
          ),
        ),
      );
    }

    Widget allChip() {
      final selected = filter == null;
      return chip(
        Semantics(
          key: const ValueKey<String>('category-chip-all'),
          label: 'All categories',
          button: true,
          selected: selected,
          excludeSemantics: true,
          child: FilterChip(
            avatar: const Icon(Icons.layers_outlined, size: 18),
            label: const Text('All'),
            selected: selected,
            showCheckmark: false,
            materialTapTargetSize: MaterialTapTargetSize.padded,
            onSelected: (_) {
              ref.read(poiCategoryFilterProvider.notifier).state = null;
            },
          ),
        ),
      );
    }

    return SizedBox(
      height: 56,
      // Eager Row (not a lazy ListView): the strip is a handful of chips and
      // keeps every chip in the semantics tree / test tree, which also makes
      // accessibility and 48dp checks deterministic.
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          children: [
            chip(
              ActionChip(
                avatar: const Icon(Icons.auto_awesome, size: 18),
                label: const Text('Ask Navora'),
                onPressed: comingSoon,
              ),
            ),
            const SizedBox(width: 8),
            chip(
              ActionChip(
                avatar: const Icon(Icons.bolt, size: 18),
                label: Text(etaLabel),
                onPressed: comingSoon,
              ),
            ),
            const SizedBox(width: 8),
            allChip(),
            for (final group in groups) ...[
              const SizedBox(width: 8),
              categoryChip(group),
            ],
          ],
        ),
      ),
    );
  }
}
