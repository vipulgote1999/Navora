import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:navora/features/home/providers/map_ui_providers.dart';
import 'package:navora/features/navigation/route_icons.dart';
import 'package:navora/features/navigation/route_models.dart';
import 'package:navora/features/navigation/route_providers.dart';

/// Full turn-by-turn itinerary (Maps Directions list).
///
/// Pure list — no reroute logic. Open via [RouteItinerarySheet.show]; the
/// banner's trailing list icon and the sheet's Directions row call it.
/// Highlights the step nearest to the current fix ([nearestStepIndex]).
class RouteItinerarySheet extends ConsumerWidget {
  const RouteItinerarySheet({super.key});

  /// Opens the itinerary as a modal bottom sheet.
  static Future<void> show(BuildContext context) {
    return showModalBottomSheet<void>(
      context: context,
      builder: (_) => const RouteItinerarySheet(),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final route = ref.watch(routeProvider).value;
    final me = ref.watch(myPositionProvider);
    if (route == null || route.steps.isEmpty) {
      return const SafeArea(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text('No route available'),
        ),
      );
    }
    final current = me == null ? -1 : nearestStepIndex(route, me);
    return Semantics(
      label: 'Route directions',
      container: true,
      child: SafeArea(
        child: ListView.builder(
          shrinkWrap: true,
          itemCount: route.steps.length,
          itemBuilder: (context, i) {
            final step = route.steps[i];
            final isCurrent = i == current;
            return Container(
              color: isCurrent
                  ? Theme.of(context).colorScheme.primaryContainer
                  : null,
              child: ListTile(
                dense: true,
                selected: isCurrent,
                leading: Icon(
                  maneuverIcon(step.maneuverType, step.modifier),
                ),
                title: Text(step.instruction),
                subtitle: Text(formatStepDistance(step.distanceM)),
              ),
            );
          },
        ),
      ),
    );
  }
}
