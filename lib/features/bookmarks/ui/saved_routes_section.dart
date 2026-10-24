import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';

import 'package:navora/features/bookmarks/providers/bookmark_providers.dart';
import 'package:navora/features/navigation/route_providers.dart';
import 'package:navora/features/navigation/routing_repository.dart';
import 'package:navora/shared/models/bookmark.dart';

/// `RouteMode` for a stored route, falling back to drive for unknown values
/// (old/corrupt payloads must still open the preview, never crash it).
RouteMode routeModeForSavedRoute(SavedRoute route) =>
    RouteMode.values.asNameMap()[route.mode] ?? RouteMode.drive;

/// Human label for a stored route mode.
String savedRouteModeLabel(SavedRoute route) =>
    switch (routeModeForSavedRoute(route)) {
      RouteMode.drive => 'Drive',
      RouteMode.bike => 'Bike',
      RouteMode.foot => 'Walk',
    };

String _coord(double value) => value.toStringAsFixed(5);

/// Share payload for a saved route: name, mode, endpoints and stops as plain
/// text (no fabricated ETA/distance — the stored record has none).
String savedRouteShareText(SavedRoute route) {
  final stops = [
    for (final point in route.waypoints)
      '${_coord(point.latitude)}, ${_coord(point.longitude)}',
  ].join('; ');
  final stopLine = route.waypoints.isEmpty
      ? 'No stops'
      : '${route.waypoints.length} stop${route.waypoints.length == 1 ? '' : 's'}'
          '${stops.isEmpty ? '' : ': $stops'}';
  return 'Navora route "${route.name}" (${route.mode})\n'
      '${_coord(route.origin.latitude)}, ${_coord(route.origin.longitude)} → '
      '${_coord(route.destination.latitude)}, '
      '${_coord(route.destination.longitude)}\n'
      '$stopLine';
}

/// Reopens [route] in the route preview: same providers as a fresh route, so
/// the selection clamp and sheet behavior are identical (audit §6.1/§6.2).
///
/// Endpoints, stops (capped at the router's 3) and mode are exactly the
/// stored ones; callers pop the bookmarks screen so the map is visible.
void openSavedRoute(WidgetRef ref, SavedRoute route) {
  setRouteEndpoints(ref, route.origin, route.destination);
  ref.read(waypointsProvider.notifier).state =
      route.waypoints.take(maxWaypoints).toList(growable: false);
  ref.read(routeModeProvider.notifier).state = routeModeForSavedRoute(route);
  ref.read(selectedRouteIndexProvider.notifier).state = 0;
}

/// Saved routes section (routing.saved_routes parity).
///
/// Renders nothing when no route is stored; otherwise newest-first rows with
/// labelled 48 dp open/share/delete actions. Each row shows only stored data:
/// name, mode and stop count — never a fabricated distance or ETA.
class SavedRoutesSection extends ConsumerWidget {
  const SavedRoutesSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final routes = ref.watch(savedRoutesProvider);
    if (routes.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Text(
            'Saved routes',
            style: Theme.of(context).textTheme.titleMedium,
          ),
        ),
        for (final route in routes) _SavedRouteRow(route: route),
      ],
    );
  }
}

class _SavedRouteRow extends ConsumerWidget {
  const _SavedRouteRow({required this.route});

  final SavedRoute route;

  Future<void> _share() async {
    try {
      await Share.share(savedRouteShareText(route));
    } catch (_) {
      // No share target in this environment: stay put, never crash.
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final stops = route.waypoints.length;
    return Card(
      margin: const EdgeInsets.fromLTRB(16, 4, 16, 4),
      child: ListTile(
        leading: const Icon(Icons.route),
        title: Text(route.name),
        subtitle: Text(
          '${savedRouteModeLabel(route)} · '
          '$stops stop${stops == 1 ? '' : 's'}',
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Semantics(
              label: 'Open saved route ${route.name}',
              button: true,
              child: IconButton(
                icon: const Icon(Icons.open_in_new),
                tooltip: 'Open saved route',
                constraints:
                    const BoxConstraints(minWidth: 48, minHeight: 48),
                onPressed: () {
                  openSavedRoute(ref, route);
                  Navigator.of(context).maybePop();
                },
              ),
            ),
            Semantics(
              label: 'Share saved route ${route.name}',
              button: true,
              child: IconButton(
                icon: const Icon(Icons.share_outlined),
                tooltip: 'Share saved route',
                constraints:
                    const BoxConstraints(minWidth: 48, minHeight: 48),
                onPressed: _share,
              ),
            ),
            Semantics(
              label: 'Delete saved route ${route.name}',
              button: true,
              child: IconButton(
                icon: const Icon(Icons.delete_outline),
                tooltip: 'Delete saved route',
                constraints:
                    const BoxConstraints(minWidth: 48, minHeight: 48),
                onPressed: () {
                  ref
                      .read(bookmarksProvider.notifier)
                      .deleteRoute(route.id);
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Saved route deleted')),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
