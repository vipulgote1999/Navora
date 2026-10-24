import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:navora/features/home/providers/map_ui_providers.dart';
import 'package:navora/features/navigation/elevation_profile.dart';
import 'package:navora/features/navigation/elevation_repository.dart';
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
          // Index 0 is the optional elevation section (hidden when the free
          // OpenTopoData lookup has no usable profile); then one row per step.
          itemCount: route.steps.length + 1,
          itemBuilder: (context, i) {
            if (i == 0) return const _ElevationSection();
            final step = route.steps[i - 1];
            // Section occupies index 0, so the step index is i - 1.
            final isCurrent = (i - 1) == current;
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

/// Elevation section for the itinerary (W3-FU-ELEV).
///
/// Hidden (zero-size) unless the active route has a usable profile from the
/// keyless OpenTopoData SRTM30m lookup, so a failed/rate-limited lookup shows
/// nothing instead of a fabricated chart. Shows a sparkline plus the honest
/// ascent/descent totals and the data attribution. Display-only, but keeps a
/// >=48 dp target box and an explicit Semantics label.
class _ElevationSection extends ConsumerWidget {
  const _ElevationSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profile = ref.watch(activeElevationProfileProvider).value;
    if (profile == null) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return Semantics(
      label: 'Elevation profile',
      container: true,
      child: Padding(
        key: const Key('elevation-section'),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.terrain, size: 20, color: theme.colorScheme.primary),
                const SizedBox(width: 8),
                Text('Elevation', style: theme.textTheme.titleSmall),
                const Spacer(),
                Text(
                  profile.gainLossLabel,
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: 72,
              width: double.infinity,
              child: CustomPaint(
                key: const Key('elevation-sparkline'),
                painter: _ElevationSparklinePainter(
                  profile: profile,
                  lineColor: theme.colorScheme.primary,
                  fillColor: theme.colorScheme.primary.withAlpha(40),
                  gridColor: theme.colorScheme.outlineVariant,
                ),
                child: const SizedBox.expand(),
              ),
            ),
            const SizedBox(height: 4),
            Row(
              children: [
                Text(profile.rangeLabel, style: theme.textTheme.bodySmall),
                const Spacer(),
                Text(
                  'Elevation: SRTM30m / OpenTopoData',
                  style: theme.textTheme.labelSmall,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Simple distance/elevation sparkline. Pure painting — no I/O, no fabricated
/// smoothing: the polyline is exactly the profile samples.
class _ElevationSparklinePainter extends CustomPainter {
  _ElevationSparklinePainter({
    required this.profile,
    required this.lineColor,
    required this.fillColor,
    required this.gridColor,
  });

  final ElevationProfile profile;
  final Color lineColor;
  final Color fillColor;
  final Color gridColor;

  @override
  void paint(Canvas canvas, Size size) {
    final samples = profile.samples;
    if (samples.length < 2 || size.isEmpty) return;
    final minDistance = samples.first.distanceM;
    final maxDistance = samples.last.distanceM;
    final distanceSpan = maxDistance - minDistance;
    final elevationSpan = profile.rangeM;
    double dx(ElevationSample sample) => distanceSpan <= 0
        ? 0
        : (sample.distanceM - minDistance) / distanceSpan * size.width;
    double dy(ElevationSample sample) => elevationSpan <= 0
        ? size.height / 2
        : size.height -
            (sample.elevationM - profile.minElevationM) /
                elevationSpan *
                size.height;

    // Baseline grid (min elevation) for legibility.
    canvas.drawLine(
      Offset(0, size.height),
      Offset(size.width, size.height),
      Paint()
        ..color = gridColor
        ..strokeWidth = 1,
    );

    final line = Path()..moveTo(dx(samples.first), dy(samples.first));
    for (final sample in samples.skip(1)) {
      line.lineTo(dx(sample), dy(sample));
    }
    final fill = Path.from(line)
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();
    canvas.drawPath(fill, Paint()..color = fillColor);
    canvas.drawPath(
      line,
      Paint()
        ..color = lineColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(_ElevationSparklinePainter oldDelegate) =>
      oldDelegate.profile != profile ||
      oldDelegate.lineColor != lineColor ||
      oldDelegate.fillColor != fillColor;
}
