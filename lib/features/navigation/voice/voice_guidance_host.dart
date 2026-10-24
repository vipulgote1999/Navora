import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';
import 'package:navora/features/home/providers/map_ui_providers.dart';
import 'package:navora/features/navigation/route_models.dart';
import 'package:navora/features/navigation/route_providers.dart';

import 'announcement_policy.dart';
import 'voice_guidance_controller.dart';

/// Headless voice-guidance bridge (W1-4).
///
/// Mounted in the map shell stack INSIDE the existing navigating gate, so it
/// exists only while guidance is active (audit §6.3). It renders nothing and
/// listens to providers instead of watching them: position/route/mute updates
/// never rebuild the map or a sibling widget (audit §6.7). Guidance decisions
/// stay in this host + the pure [AnnouncementPolicy], never in a map widget's
/// build (audit §6.8); the reroute/arrival listeners stay in TripVibeSheet.
///
/// Speech uses only the loaded route's own instruction text and its measured
/// distances (audit §6.10 — no fabricated data, no phrase packs).
class VoiceGuidanceHost extends ConsumerStatefulWidget {
  const VoiceGuidanceHost({super.key, this.clock});

  /// Injectable clock for deterministic tests (4-second repeat guard).
  final DateTime Function()? clock;

  @override
  ConsumerState<VoiceGuidanceHost> createState() => _VoiceGuidanceHostState();
}

class _VoiceGuidanceHostState extends ConsumerState<VoiceGuidanceHost> {
  late final AnnouncementPolicy _policy;
  late final VoiceGuidanceController _voice;

  ProviderSubscription<LatLng?>? _positionSub;
  ProviderSubscription<bool>? _muteSub;
  ProviderSubscription<AsyncValue<TripRoute?>>? _routeSub;

  /// Step index seen on the previous fix (step-change detection). Tracked even
  /// when muted so a completed change is never re-announced later.
  int _previousStepIndex = -1;

  /// Emission time of the last prompt (fed back to the policy's repeat guard).
  DateTime? _lastSpokenAt;

  @override
  void initState() {
    super.initState();
    _policy = AnnouncementPolicy(clock: widget.clock);
    _voice = ref.read(voiceGuidanceControllerProvider);

    // Mute is honoured immediately, including cutting active speech.
    unawaited(_voice.setMuted(ref.read(mapMutedProvider)));
    _muteSub = ref.listenManual<bool>(mapMutedProvider, (_, next) {
      unawaited(_voice.setMuted(next));
    });

    // A new/rerouted route re-arms the policy and may announce its current
    // step right away (the position fix usually already exists).
    _routeSub = ref.listenManual<AsyncValue<TripRoute?>>(
      routeProvider,
      (previous, next) {
        if (identical(previous?.value, next.value)) return;
        _policy.reset();
        _previousStepIndex = -1;
        _lastSpokenAt = null;
        final fix = ref.read(myPositionProvider);
        if (fix != null) _onPosition(fix);
      },
    );

    _positionSub = ref.listenManual<LatLng?>(myPositionProvider, (_, next) {
      _onPosition(next);
    });
    final initialFix = ref.read(myPositionProvider);
    if (initialFix != null) _onPosition(initialFix);
  }

  /// One guidance decision per GPS fix. Mirrors the banner's step model
  /// ([nearestStepIndex]) so voice and visual guidance can never disagree.
  void _onPosition(LatLng? fix) {
    if (!mounted || fix == null) return;
    if (!ref.read(navigatingProvider)) return;
    final route = ref.read(routeProvider).value;
    if (route == null || route.steps.isEmpty) return;
    final currentStep = nearestStepIndex(route, fix);
    if (currentStep < 0) return;
    final step = route.steps[currentStep];
    final distanceToTurnM =
        const Distance().as(LengthUnit.Meter, fix, step.location);
    final announcement = _policy.nextAnnouncement(
      previousStepIndex: _previousStepIndex,
      currentStepIndex: currentStep,
      distanceToTurnM: distanceToTurnM,
      speedMps: ref.read(mySpeedMpsProvider) ?? 0,
      muted: ref.read(mapMutedProvider),
      lastSpokenAt: _lastSpokenAt,
      instruction: step.instruction,
      isFinalStep: currentStep == route.steps.length - 1,
      arrived: hasArrived(
        me: fix,
        destination: ref.read(routeDestinationProvider),
        routeEnd: route.points.isEmpty ? null : route.points.last,
      ),
    );
    _previousStepIndex = currentStep;
    if (announcement == null) return;
    _lastSpokenAt = announcement.spokenAt;
    unawaited(_voice.announce(announcement));
  }

  @override
  void dispose() {
    _positionSub?.close();
    _muteSub?.close();
    _routeSub?.close();
    // Leaving guidance must not leave a prompt talking to an empty map.
    unawaited(_voice.flush());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
