import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:navora/features/auth/providers/auth_providers.dart';
import 'package:navora/features/home/map/camera_fit.dart';
import 'package:navora/features/home/map/map_tiles.dart';
import 'package:navora/features/home/providers/map_ui_providers.dart';
import 'package:navora/features/home/tracking/location_permission.dart';
import 'package:navora/features/home/tracking/startup_location_permission.dart';
import 'package:navora/features/home/tracking/tracking_controller.dart';
import 'package:navora/features/home/widgets/assist_chips.dart';
import 'package:navora/features/home/widgets/convoy_map.dart';
import 'package:navora/features/home/widgets/nav_banner.dart';
import 'package:navora/features/home/widgets/map_fabs.dart';
import 'package:navora/features/home/widgets/maps_search_bar.dart';
import 'package:navora/features/home/widgets/offline_banner.dart';
import 'package:navora/features/home/widgets/trip_drawer.dart';
import 'package:navora/features/home/widgets/trip_nav_bar.dart';
import 'package:navora/features/home/widgets/trip_vibe_sheet.dart';
import 'package:navora/features/navigation/ruler.dart';
import 'package:navora/features/navigation/route_providers.dart';
import 'package:navora/features/navigation/voice/voice_guidance_host.dart';
import 'package:navora/features/sensors/barometer_controller.dart';
import 'package:navora/features/sensors/compass_controller.dart';
import 'package:navora/features/sensors/compass_fusion.dart'
    show shouldPromptCompassCalibration;
import 'package:navora/features/sensors/sensor_providers.dart';
import 'package:navora/features/tracks/data/track_recorder.dart';
import 'package:navora/features/tracks/providers/track_providers.dart';
import 'package:navora/features/tracks/ui/track_record_chip.dart';
import 'package:navora/features/trips/providers/trip_providers.dart';
import 'package:navora/features/trips/ui/create_trip_screen.dart';
import 'package:navora/features/trips/ui/join_trip_screen.dart';
import 'package:navora/shared/models/trip.dart';
import 'package:navora/shared/widgets/trip_card.dart';

/// Sheet peek fraction while guiding — mirrors [TripVibeSheet]'s
/// `initialChildSize` (0.32 navigating). The Re-center pill's offset is
/// derived from it via [recenterBottomInset] instead of a magic constant.
const double _navSheetPeekFraction = 0.32;

/// Maps-home shell: drawer + bottom nav over a [ConvoyMap] stack.
/// Index 0 (Explore) is the bare map stack. Index 1 (You) overlays the
/// auth-filtered trip list; index 2 (Contribute) overlays Create/Join
/// quick actions that push the same real screens as [TripDrawer].
/// No `AppBar` — [MapsSearchBar] floats over the map.
class MapShell extends ConsumerStatefulWidget {
  const MapShell({super.key});

  @override
  ConsumerState<MapShell> createState() => _MapShellState();
}

class _MapShellState extends ConsumerState<MapShell>
    with WidgetsBindingObserver {
  late final DraggableScrollableController _sheetController;
  final _tracker = TrackingController();
  ProviderSubscription<int>? _navSub;

  /// W2-1: the app-wide track recorder fed by the SAME throttled fixes the
  /// map already consumes (no second geolocator listener — audit §6.13).
  TrackRecorder? _recorder;
  ProviderSubscription<LatLng?>? _posSub;

  /// W3 sensor parity: barometer subscription owned by this shell surface.
  BarometerController? _barometer;

  /// Compass-calibration hint: once per app session, only while guiding
  /// (Google Maps / Organic Maps parity; RE report 07-sensors-re.md).
  ProviderSubscription<bool>? _navModeSub;
  ProviderSubscription<bool>? _calibrationSub;
  bool _calibrationPrompted = false;

  /// One-shot startup centering guard (feat). See [_startupLocation].
  bool _startupLocated = false;

  @override
  void initState() {
    super.initState();
    _sheetController = DraggableScrollableController();
    WidgetsBinding.instance.addObserver(this);
    _navSub = ref.listenManual<int>(navIndexProvider, (prev, next) {
      _syncTracking();
    });
    // Compass calibration: prompt once per session when guidance starts (or
    // when accuracy degrades mid-guidance) — never blocks, never repeats.
    _navModeSub = ref.listenManual<bool>(navigatingProvider, (prev, next) {
      if (next) _maybePromptCompassCalibration();
    });
    _calibrationSub =
        ref.listenManual<bool>(compassNeedsCalibrationProvider, (prev, next) {
      if (next) _maybePromptCompassCalibration();
    });
    // W3 sensor parity: sync the display rotation used by the compass math.
    unawaited(_syncDisplayRotation());
    _syncTracking();
    // W2-1: mirror the existing fix pipeline into the recorder and the map
    // overlay. Recording is independent of guidance (audit §6.9).
    final recorder = ref.read(trackRecorderProvider);
    _recorder = recorder;
    recorder.addListener(_syncTrackOverlay);
    _posSub = ref.listenManual<LatLng?>(myPositionProvider, (_, next) {
      if (next == null) return;
      final recorder = _recorder;
      if (recorder == null || !recorder.isActive) return;
      recorder.recordPosition(
        lat: next.latitude,
        lng: next.longitude,
        speedMps: ref.read(mySpeedMpsProvider),
        // Absolute barometric altitude when a GPS baseline exists; null keeps
        // the point's elevation honest (no fabricated elevation).
        elevationM: ref.read(myAltitudeMProvider),
      );
    });
    // W3 sensor parity: barometer lifecycle next to tracking/recording.
    // Writes only sensor providers; a device without a barometer degrades to
    // availability=false with no writes and no throw.
    final barometer = ref.read(barometerControllerProvider);
    _barometer = barometer;
    barometer.start(ProviderScope.containerOf(context, listen: false));
    // One-shot hydrate of saved trip ids; failures stay in-memory only.
    unawaited(loadSavedTripIds(ref));
    // One-shot hydrate of the saved map style; same silent fallback.
    unawaited(loadMapStyle(ref));
    // One-shot hydrate of the last camera viewport (MAP-007); corrupt/missing
    // prefs keep the hardcoded defaults, never throw.
    unawaited(loadLastViewport(ref));
    // Startup location prompt: once per installation. Post-frame so the
    // system dialog opens over the first rendered map frame; on grant the
    // silent auto-start below picks up tracking immediately.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_requestStartupPermission());
    });
    // Feat startup centering (shares navora asked-flag via migrated key,
    // so second call is a no-op prompt-wise but still ensures FollowMode.me).
    unawaited(_startupLocation());
  }

  /// First-launch centering from feat: OS prompt at most once per install.
  ///
  /// Migrated to the Navora asked-flag (see location_permission.dart) so
  /// calling both startup paths never double-prompts. When granted, starts
  /// tracking and sets [FollowMode.me] so [ConvoyMap] flies to first fix.
  Future<void> _startupLocation() async {
    if (_startupLocated) return;
    _startupLocated = true;
    final status = await requestPermissionOnce();
    if (!mounted) return;
    if (status != LocationPermission.whileInUse &&
        status != LocationPermission.always) {
      return;
    }
    await _tracker.start(ref);
    if (!mounted) return;
    ref.read(mapFollowModeProvider.notifier).state = FollowMode.me;
  }

  /// One-shot, non-blocking calibration hint (Google Maps / Organic Maps
  /// parity): only while guiding, only once per session, only when the
  /// magnetometer actually reports low/unreliable accuracy.
  void _maybePromptCompassCalibration() {
    if (!mounted) return;
    if (!shouldPromptCompassCalibration(
      navigating: ref.read(navigatingProvider),
      needsCalibration: ref.read(compassNeedsCalibrationProvider),
      alreadyPrompted: _calibrationPrompted,
    )) {
      return;
    }
    _calibrationPrompted = true;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Compass needs calibration — move the phone in a figure-8',
        ),
        duration: Duration(seconds: 6),
      ),
    );
  }

  @override
  void didChangeMetrics() {
    super.didChangeMetrics();
    unawaited(_syncDisplayRotation());
  }

  /// Reads the platform display rotation and stores it for the compass
  /// correction (never throws; channel-less platforms stay at 0/portrait).
  Future<void> _syncDisplayRotation() async {
    final turns = await ref.read(displayRotationChannelProvider).readQuarterTurns();
    if (!mounted) return;
    if (ref.read(displayRotationQuarterTurnsProvider) == turns) return;
    ref.read(displayRotationQuarterTurnsProvider.notifier).state = turns;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _syncTracking(resumed: state == AppLifecycleState.resumed);
  }

  /// Tracks only on Explore (index 0) while resumed; otherwise the stream
  /// halts (battery). Auto-start is silent: `checkPermission` only, no
  /// prompt, no SnackBar — a silent `false` is ignored and retried on the
  /// next lifecycle/nav event. Explicit permission UX lives in [MapFabs];
  /// the one-time startup system prompt lives in
  /// [_requestStartupPermission] (once per installation).
  Future<void> _syncTracking({bool? resumed}) async {
    final isResumed =
        resumed ??
        (WidgetsBinding.instance.lifecycleState == null ||
            WidgetsBinding.instance.lifecycleState ==
                AppLifecycleState.resumed);
    final onExplore = ref.read(navIndexProvider) == 0;
    if (!onExplore || !isResumed) {
      await _tracker.stop();
      return;
    }
    await _tracker.start(ref);
  }

  /// Once-per-installation startup prompt. Shows the OS location dialog on
  /// the very first launch only ([ensureStartupLocationPermission] guards
  /// with a persisted flag); afterwards starts tracking when granted.
  Future<void> _requestStartupPermission() async {
    final prompted = await ensureStartupLocationPermission();
    if (!mounted) return;
    // First launch (prompt attempted): re-sync — a grant enables tracking
    // right away via the silent check-only start, then follow-me so the
    // camera flies to the first fix (feat centering behavior).
    if (prompted) {
      await _syncTracking();
      if (!mounted) return;
      try {
        final s = await Geolocator.checkPermission();
        if (s == LocationPermission.whileInUse ||
            s == LocationPermission.always) {
          ref.read(mapFollowModeProvider.notifier).state = FollowMode.me;
        }
      } catch (_) {}
    }
  }

  /// Mirrors the active recording into [trackOverlayProvider] so ConvoyMap
  /// reconciles ONE polyline instead of per-point annotations (audit §6.7).
  void _syncTrackOverlay() {
    final recorder = _recorder;
    if (recorder == null || !mounted || !recorder.isRecording) return;
    ref.read(trackOverlayProvider.notifier).state = [
      for (final point in recorder.points) point.latLng,
    ];
  }

  @override
  void dispose() {
    _navSub?.close();
    _navModeSub?.close();
    _calibrationSub?.close();
    _posSub?.close();
    _recorder?.removeListener(_syncTrackOverlay);
    _barometer?.stop();
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_tracker.stop());
    _sheetController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final navIndex = ref.watch(navIndexProvider);
    // Maps-style nav mode: the maneuver banner replaces search + chips
    // while guiding (search returns on arrival/stop). Google Maps also
    // hides the bottom tab bar while guiding so the ETA sheet owns the
    // bottom edge — otherwise the sheet buttons get cut off behind tabs.
    final navigating = ref.watch(navigatingProvider);
    return Scaffold(
      drawer: const TripDrawer(),
      // Google Maps: no Explore/You/Contribute tabs during guidance.
      bottomNavigationBar: navigating ? null : const TripNavBar(),
      body: Builder(
        builder: (scaffoldContext) => Stack(
          children: [
            const ConvoyMap(),
            // W1-4: headless voice guidance. Inside the navigating gate,
            // like every other piece of guidance-only chrome (audit §6.3).
            // It renders nothing and never rebuilds the map (listeners, not
            // watches), so it adds no per-frame rebuild cost (audit §6.7).
            if (navigating) const VoiceGuidanceHost(),
            // Device-test fix (2026-10-24): in nav mode the drive FAB rail
            // shared the top-right corner with the maneuver banner and was
            // painted over its End (X) button, so the X was visually covered
            // and untappable (Maestro regression flows failed on device).
            // Paint the rail first; the banner then wins the overlapping
            // region and End stays reachable. Controls that do not overlap
            // still receive taps (a Column only hit-tests its own children).
            Positioned(
              right: 12,
              bottom: navigating ? 320 : 180,
              child: const MapFabs(),
            ),
            SafeArea(
              child: Column(
                children: [
                  // Honest offline state: an overlay row over the map (never
                  // a blank screen), self-hiding on reconnect, and no map
                  // style/state writes (audit guards 5 + 7).
                  const OfflineBanner(),
                  if (navigating) ...[
                    const SizedBox(height: 8),
                    const NavHeaderBanner(),
                  ] else ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                      child: MapsSearchBar(
                        onMenuTap: () =>
                            Scaffold.of(scaffoldContext).openDrawer(),
                      ),
                    ),
                    const SizedBox(height: 8),
                    const _SearchResultsDropdown(),
                    const AssistChips(),
                    // W3 ruler: hint + Clear/Done actions while measuring.
                    if (ref.watch(rulerModeProvider)) const _RulerBar(),
                  ],
                  if (navIndex == 1) const Expanded(child: YouTripsOverlay()),
                  if (navIndex == 2) const Expanded(child: ContributeOverlay()),
                ],
              ),
            ),
            // W2-1 track recording control. Independent of guidance: an
            // End/X tap must never silently stop recording (audit §6.9) —
            // only this control (or the recorder itself) stops it.
            Positioned(
              left: 12,
              bottom: navigating ? 380 : 240,
              child: const TrackRecordChip(),
            ),
            // Google Maps: speed pill bottom-start while guiding.
            if (navigating)
              const Positioned(
                left: 12,
                bottom: 320,
                child: NavSpeedPill(),
              ),
            // Google Maps: Re-center pill centered above the drive
            // controls once panned away (self-hiding in explore mode
            // and while following).
            if (navigating)
              Positioned(
                left: 0,
                right: 0,
                bottom: recenterBottomInset(
                  _navSheetPeekFraction,
                  MediaQuery.sizeOf(context).height,
                ),
                child: const Center(child: GuidanceRecenterPill()),
              ),
            // Google Maps: no layer switcher while guiding.
            if (!navigating)
              const Positioned(
                left: 12,
                bottom: 180,
                child: _MapStyleButton(),
              ),
            // Anchored bottom-center: a bare sheet child would align to
            // the top of the Stack and cover the search bar.
            Align(
              alignment: Alignment.bottomCenter,
              child: TripVibeSheet(controller: _sheetController),
            ),
          ],
        ),
      ),
    );
  }
}

/// Nominatim suggestion dropdown under the search bar.
///
/// Shows while [searchResultsProvider] is non-empty (or a spinner while
/// [searchingProvider]); hidden otherwise. Tapping a result pins it via
/// [searchFocusProvider] (ConvoyMap flies there), clears the list and
/// dismisses the keyboard. Trip filtering via [searchQueryProvider] is
/// untouched — suggestions and trip results coexist.
class _SearchResultsDropdown extends ConsumerWidget {
  const _SearchResultsDropdown();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final results = ref.watch(searchResultsProvider);
    final searching = ref.watch(searchingProvider);
    if (results.isEmpty && !searching) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Material(
        elevation: 4,
        borderRadius: BorderRadius.circular(16),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 240),
          child: searching && results.isEmpty
              ? const Padding(
                  padding: EdgeInsets.all(16),
                  child: Center(
                    child: SizedBox(
                      width: 24,
                      height: 24,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  ),
                )
              : ListView.builder(
                  padding: EdgeInsets.zero,
                  shrinkWrap: true,
                  itemCount: results.length,
                  itemBuilder: (context, i) {
                    final r = results[i];
                    return ListTile(
                      dense: true,
                      leading: const Icon(Icons.place_outlined),
                      title: Text(
                        r.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        r.subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      onTap: () {
                        ref.read(searchFocusProvider.notifier).state = r;
                        ref.read(searchResultsProvider.notifier).state =
                            const [];
                        ref.read(searchingProvider.notifier).state = false;
                        FocusScope.of(context).unfocus();
                      },
                    );
                  },
                ),
        ),
      ),
    );
  }
}

/// Re-center pill for guided navigation (Maps `Re-center` pill).
///
/// Visible iff navigating AND follow != me — [ConvoyMap] already breaks
/// follow on manual pan (`_onCameraMove` → [FollowMode.none]), so this
/// pill is the way back. Tap restores [FollowMode.me]. Self-hiding, so it
/// never leaks into explore mode. Mirrors the `_MapStyleButton` FAB
/// pattern: Semantics(label, button: true) + 48dp hit box.
class GuidanceRecenterPill extends ConsumerWidget {
  const GuidanceRecenterPill({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final navigating = ref.watch(navigatingProvider);
    final follow = ref.watch(mapFollowModeProvider);
    if (!navigating || follow == FollowMode.me) {
      return const SizedBox.shrink();
    }
    final pill = FloatingActionButton.extended(
      heroTag: 'guidance-recenter',
      backgroundColor: Colors.white,
      foregroundColor: const Color(0xFF1A73E8),
      elevation: 2,
      icon: const Icon(Icons.my_location),
      label: const Text('Re-center'),
      onPressed: () =>
          ref.read(mapFollowModeProvider.notifier).state = FollowMode.me,
    );
    return ConstrainedBox(
      constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
      child: Center(
        child: Semantics(
          label: 'Re-center',
          button: true,
          excludeSemantics: true,
          child: pill,
        ),
      ),
    );
  }
}

/// Base-map style cycler: standard → dark → satellite.
///
/// Announces the current style (`Map style: <name>`) and the next one
/// (`Change map style: <name>`); [ConvoyMap] switches its MapLibre style
/// off [mapStyleProvider]. Choice persists via [saveMapStyle].
class _MapStyleButton extends ConsumerWidget {
  const _MapStyleButton();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final style = ref.watch(mapStyleProvider);
    final next = MapStyle.values[(style.index + 1) % MapStyle.values.length];
    return Semantics(
      label: 'Map style: ${style.name}',
      button: true,
      child: FloatingActionButton.small(
        heroTag: 'map-style',
        tooltip: 'Change map style: ${next.name}',
        backgroundColor: Colors.white,
        foregroundColor: const Color(0xFF5F6368),
        elevation: 2,
        onPressed: () {
          unawaited(saveMapStyle(ref, next));
        },
        child: const Icon(Icons.layers_outlined),
      ),
    );
  }
}

/// Index-1 overlay: trips filtered to the signed-in user's membership.
///
/// Signed out (mock mode) shows the auth stub line instead of a list.
class YouTripsOverlay extends ConsumerWidget {
  const YouTripsOverlay({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(authStateProvider).value;
    final tripsAsync = ref.watch(watchTripsProvider);
    final trips = tripsAsync.value ?? const <Trip>[];
    final memberCounts = ref.watch(tripMemberCountsProvider);
    // ONE stable watch (empty-uid key when signed out); rows below use
    // plain map lookups, never per-row family watches.
    final myIds = ref.watch(userTripIdsProvider(user?.uid ?? ''));
    final mine = user == null
        ? const <Trip>[]
        : trips.where((t) => myIds.contains(t.id)).toList();

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Your trips',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              if (user == null)
                const Text('Not signed in (mock mode)')
              else if (tripsAsync.hasError)
                Row(
                  children: [
                    const Expanded(
                      child: Text("Couldn't load trips"),
                    ),
                    TextButton(
                      style: TextButton.styleFrom(
                        minimumSize: const Size(48, 48),
                      ),
                      onPressed: () =>
                          ref.invalidate(watchTripsProvider),
                      child: const Text('Retry'),
                    ),
                  ],
                )
              else if (mine.isEmpty)
                const Text('No trips yet — create one to get started.')
              else
                for (final trip in mine)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: TripCard(
                      trip: trip,
                      memberCount: memberCounts[trip.id] ?? 0,
                    ),
                  ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Index-2 overlay: Create/Join quick actions.
///
/// Pushes the same real screens as [TripDrawer] (W0-4 handoff: no placeholder
/// aliases remain).
class ContributeOverlay extends StatelessWidget {
  const ContributeOverlay({super.key});

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Contribute',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const CreateTripScreen(),
                  ),
                ),
                child: const Text('Create trip'),
              ),
              const SizedBox(height: 8),
              OutlinedButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const JoinTripScreen(),
                  ),
                ),
                child: const Text('Join trip'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Ruler bar (W3 micro-win): distance readout + Clear/Done.
///
/// Sits under the search chrome only while ruler mode is on — no chrome
/// redesign, no scrollable inside the map stack (audit §6.5). Every action is
/// a 48 dp target with an explicit Semantics label; the distance label is
/// plain readable text.
class _RulerBar extends ConsumerWidget {
  const _RulerBar();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final measurement =
        RulerMeasurement.fromPoints(ref.watch(rulerPointsProvider));
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Material(
        elevation: 3,
        borderRadius: BorderRadius.circular(12),
        color: theme.colorScheme.surface,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
          child: Row(
            children: [
              Icon(
                Icons.straighten,
                size: 20,
                color: theme.colorScheme.primary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  measurement?.label ?? 'Tap two points to measure',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Semantics(
                label: 'Clear measurement',
                button: true,
                container: true,
                excludeSemantics: true,
                onTap: () => clearRuler(ref.read),
                child: TextButton(
                  style: TextButton.styleFrom(
                    minimumSize: const Size(48, 48),
                  ),
                  onPressed: () => clearRuler(ref.read),
                  child: const Text('Clear'),
                ),
              ),
              Semantics(
                label: 'Exit measure mode',
                button: true,
                container: true,
                excludeSemantics: true,
                onTap: () => setRulerMode(ref.read, false),
                child: TextButton(
                  style: TextButton.styleFrom(
                    minimumSize: const Size(48, 48),
                  ),
                  onPressed: () => setRulerMode(ref.read, false),
                  child: const Text('Done'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

