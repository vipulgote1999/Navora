import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';
import 'package:navora/features/home/providers/map_ui_providers.dart';
import 'package:navora/features/home/widgets/route_itinerary_sheet.dart';
import 'package:navora/features/navigation/route_icons.dart';
import 'package:navora/features/navigation/route_models.dart';
import 'package:navora/features/navigation/route_progress.dart';
import 'package:navora/features/navigation/route_providers.dart';
import 'package:navora/features/navigation/voice/voice_guidance_controller.dart';

/// Maps-style primary navigation header: green banner with the next
/// maneuver icon + instruction + distance-to-maneuver.
///
/// Shown only while navigating with a loaded route and known position.
/// Pure display — reroute/arrival logic lives in the route card listener.
/// Google Maps reference (Nav SDK): floating dark-green card, radius 12,
/// horizontal margin 8, left 90px column (55px maneuver icon + distance
/// below), right column road/instruction 18-22 bold. Tap expands to
/// preview the next 1-2 steps.
class NavHeaderBanner extends ConsumerStatefulWidget {
  const NavHeaderBanner({super.key});

  @override
  ConsumerState<NavHeaderBanner> createState() => _NavHeaderBannerState();
}

class _NavHeaderBannerState extends ConsumerState<NavHeaderBanner> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final navigating = ref.watch(navigatingProvider);
    final route = ref.watch(routeProvider).value;
    final me = ref.watch(myPositionProvider);
    if (!navigating || route == null || me == null || route.steps.isEmpty) {
      return const SizedBox.shrink();
    }
    final index = nearestStepIndex(route, me);
    final current = index.clamp(0, route.steps.length - 1);
    final step = route.steps[current];
    final nextStep =
        current + 1 < route.steps.length ? route.steps[current + 1] : null;
    final toManeuver = const Distance().as(LengthUnit.Meter, me, step.location);
    // W2-4 trip progress: pure read of the shared route + fix (phone bar and
    // car completionPercent share this one function, audit guards 1/2/12).
    final progress = tripProgress(route, me);
    final upcoming = route.steps
        .skip(current + 1)
        .take(2)
        .toList(growable: false);
    // Shared expand/collapse action for the banner-tap areas below. Null
    // when there is nothing to preview, exactly like the old single
    // GestureDetector.
    void togglePreview() => setState(() => _expanded = !_expanded);
    final VoidCallback? onBannerTap = upcoming.isEmpty ? null : togglePreview;

    return Semantics(
      label: 'Next maneuver',
      container: true,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
        // The trailing icon column sits OUTSIDE the banner-tap detectors
        // below, so tapping a control (Show directions, End) can never
        // toggle `_expanded`. Visual layout is unchanged: same Row order,
        // widths, and padding as before.
        child: Material(
          elevation: 4,
          color: const Color(0xFF188038),
          borderRadius: BorderRadius.circular(12),
          child: Padding(
            padding:
                const EdgeInsets.only(top: 16, bottom: 8, left: 16, right: 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(
                      child: GestureDetector(
                        behavior: HitTestBehavior.translucent,
                        onTap: onBannerTap,
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            SizedBox(
                              width: 90,
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(
                                    maneuverIcon(
                                        step.maneuverType, step.modifier),
                                    color: Colors.white,
                                    size: 55,
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    'In ${formatStepDistance(toManeuver)}',
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 16,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    step.instruction,
                                    maxLines: _expanded ? 4 : 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 19,
                                      fontWeight: FontWeight.bold,
                                      height: 1.2,
                                    ),
                                  ),
                                  if (step.ref.isNotEmpty)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 6),
                                      child: _ShieldRow(ref: step.ref),
                                    ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const _VoiceGuidanceButton(),
                        Semantics(
                          label: 'Show directions',
                          button: true,
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(
                              minWidth: 48,
                              minHeight: 48,
                            ),
                            child: InkWell(
                              borderRadius: BorderRadius.circular(20),
                              onTap: () =>
                                  RouteItinerarySheet.show(context),
                              child: const Padding(
                                padding: EdgeInsets.all(12),
                                child: Icon(
                                  Icons.list,
                                  color: Colors.white,
                                  size: 22,
                                ),
                              ),
                            ),
                          ),
                        ),
                        Semantics(
                          label: 'End navigation',
                          button: true,
                          child: InkWell(
                            borderRadius: BorderRadius.circular(20),
                            onTap: () => exitNavigation(ref),
                            child: const Padding(
                              padding: EdgeInsets.all(12),
                              child: Icon(
                                Icons.close,
                                color: Colors.white,
                                size: 22,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
                // Lower display rows stay tappable (as before) but live in
                // their own detector, still outside the icon column.
                GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onTap: onBannerTap,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (step.lanes.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: _LaneStrip(lanes: step.lanes),
                        ),
                      // Collapsed Then-strip: the single step after the current
                      // one (Maps `Then` sub-card). Hidden once expanded (the
                      // preview below lists it) and on the final step.
                      if (nextStep != null && !_expanded)
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Row(
                            children: [
                              Icon(
                                maneuverIcon(
                                    nextStep.maneuverType, nextStep.modifier),
                                color: Colors.white.withAlpha(230),
                                size: 22,
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  'Then ${nextStep.instruction}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: Colors.white.withAlpha(230),
                                    fontSize: 14,
                                  ),
                                ),
                              ),
                              Text(
                                formatStepDistance(nextStep.distanceM),
                                style: TextStyle(
                                  color: Colors.white.withAlpha(230),
                                  fontSize: 13,
                                ),
                              ),
                            ],
                          ),
                        ),
                      if (_expanded)
                        for (final next in upcoming)
                          Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: Row(
                              children: [
                                Icon(
                                  maneuverIcon(
                                      next.maneuverType, next.modifier),
                                  color: Colors.white.withAlpha(200),
                                  size: 22,
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Text(
                                    next.instruction,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: Colors.white.withAlpha(200),
                                      fontSize: 14,
                                    ),
                                  ),
                                ),
                                Text(
                                  formatStepDistance(next.distanceM),
                                  style: TextStyle(
                                    color: Colors.white.withAlpha(200),
                                    fontSize: 13,
                                  ),
                                ),
                              ],
                            ),
                          ),
                      if (route.steps.length > 1)
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            for (var i = 0;
                                i < route.steps.length.clamp(0, 20);
                                i++)
                              Container(
                                width: 6,
                                height: 6,
                                margin: const EdgeInsets.symmetric(
                                    horizontal: 2, vertical: 4),
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: i == current
                                      ? Colors.white
                                      : Colors.white.withAlpha(100),
                                ),
                              ),
                          ],
                        ),
                      // W2-4: thin, non-blocking trip progress bar. Voice and
                      // text remain the primary cues; the bar only mirrors the
                      // route fraction, and pointers never hit it.
                      IgnorePointer(
                        child: Padding(
                          padding: const EdgeInsets.only(top: 10),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(2),
                            child: LinearProgressIndicator(
                              value: progress,
                              minHeight: 3,
                              backgroundColor: Colors.white24,
                              valueColor: const AlwaysStoppedAnimation<Color>(
                                Colors.white,
                              ),
                              semanticsLabel: 'Trip progress',
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Voice toggle in the navigation banner (W1-4).
///
/// Mute is shared state ([mapMutedProvider]): muting flushes active speech
/// immediately and drops new prompts, unmuting resumes at the next threshold.
/// Honest degradation: while the one-shot availability probe is unknown the
/// control is optimistic, and when it settles false (no TTS engine or no
/// voice data) the button renders a disabled unavailable state instead of
/// pretending guidance can talk. 48dp hit box + toggled Semantics state.
class _VoiceGuidanceButton extends ConsumerWidget {
  const _VoiceGuidanceButton();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final muted = ref.watch(mapMutedProvider);
    final ready = ref.watch(voiceGuidanceAvailabilityProvider).value ?? true;
    final label = !ready
        ? 'Voice guidance unavailable'
        : (muted ? 'Unmute voice' : 'Mute voice');
    return Semantics(
      label: label,
      button: true,
      toggled: ready ? muted : null,
      excludeSemantics: true,
      child: Tooltip(
        message: !ready
            ? 'Voice guidance unavailable on this device'
            : label,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
          child: InkWell(
            borderRadius: BorderRadius.circular(20),
            onTap: ready
                ? () => ref.read(mapMutedProvider.notifier).state = !muted
                : null,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Icon(
                !ready
                    ? Icons.voice_over_off
                    : (muted ? Icons.volume_off : Icons.volume_up),
                color: ready ? Colors.white : Colors.white70,
                size: 22,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Highway shield chips from an OSRM step `ref` (e.g. `A2;E35`).
///
/// Hidden by the caller when `ref` is empty.
class _ShieldRow extends StatelessWidget {
  const _ShieldRow({required this.ref});

  final String ref;

  @override
  Widget build(BuildContext context) {
    final shields = ref
        .split(';')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList(growable: false);
    if (shields.isEmpty) return const SizedBox.shrink();
    return Semantics(
      label: 'Road shields',
      container: true,
      child: Wrap(
        spacing: 6,
        children: [
          for (final shield in shields)
            Container(
              padding:
                  const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: Colors.white.withAlpha(36),
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: Colors.white.withAlpha(120)),
              ),
              child: Text(
                shield,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Lane-guidance arrow strip for the current maneuver.
///
/// One arrow per lane (first indication); valid lanes full white,
/// invalid dimmed. `none` (unmarked) lanes render nothing. Hidden by
/// the caller when the dataset carries no lane data.
class _LaneStrip extends StatelessWidget {
  const _LaneStrip({required this.lanes});

  final List<RouteLane> lanes;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Lane guidance',
      container: true,
      explicitChildNodes: true,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: Colors.black.withAlpha(36),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            for (final lane in lanes)
              Builder(
                builder: (context) {
                  final icon = lane.indications.isEmpty
                      ? null
                      : laneIcon(lane.indications.first);
                  if (icon == null) return const SizedBox.shrink();
                  return Semantics(
                    label: lane.valid ? 'Lane open' : 'Lane closed',
                    button: false,
                    child: Icon(
                      icon,
                      color: lane.valid
                          ? Colors.white
                          : Colors.white.withAlpha(100),
                      size: 30,
                    ),
                  );
                },
              ),
          ],
        ),
      ),
    );
  }
}

