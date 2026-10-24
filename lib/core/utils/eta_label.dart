import 'package:navora/features/settings/units.dart';

/// Straight-line ETA label for the maps-home UI.
///
/// Assumes ~30 km/h average convoy speed. Explicitly marked straight-line
/// so later tasks (map, sheet) don't imply routed navigation. The distance
/// text comes from the shared [DistanceFormatter] (audit §6.4).
String formatEtaLabel(double kmStraightLine) {
  final mins = (kmStraightLine / 30 * 60).round();
  final distance =
      DistanceFormatter.metric.formatKilometres(kmStraightLine * 1000);
  return '~$distance · ~$mins min straight-line';
}
