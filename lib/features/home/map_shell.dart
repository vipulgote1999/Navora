import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:navora/features/auth/providers/auth_providers.dart';
import 'package:navora/features/home/home_screen.dart';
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
import 'package:navora/features/home/widgets/trip_drawer.dart';
import 'package:navora/features/home/widgets/trip_nav_bar.dart';
import 'package:navora/features/home/widgets/trip_vibe_sheet.dart';
import 'package:navora/features/navigation/route_providers.dart';
import 'package:navora/features/trips/providers/trip_providers.dart';
import 'package:navora/shared/models/trip.dart';
import 'package:navora/shared/widgets/trip_card.dart';

/// Bottom offset lifting the guidance Re-center pill above the taller
/// nav-mode ETA sheet + drive controls. Visual device check deferred.
const guidanceRecenterBottomOffset = 384.0;

/// Maps-home shell: drawer + bottom nav over a [ConvoyMap] stack.
/// Index 0 (Explore) is the bare map stack. Index 1 (You) overlays the
/// auth-filtered trip list; index 2 (Contribute) overlays Create/Join
/// quick actions that push the same placeholder routes as [TripDrawer].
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
    _syncTracking();
    // One-shot hydrate of saved trip ids; failures stay in-memory only.
    unawaited(loadSavedTripIds(ref));
    // One-shot hydrate of the saved map style; same silent fallback.
    unawaited(loadMapStyle(ref));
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

  @override
  void dispose() {
    _navSub?.close();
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
            SafeArea(
              child: Column(
                children: [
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
                    const NavBanner(),
                    const _RouteErrorLine(),
                    const AssistChips(),
                  ],
                  if (navIndex == 1) const Expanded(child: YouTripsOverlay()),
                  if (navIndex == 2) const Expanded(child: ContributeOverlay()),
                ],
              ),
            ),
            // Google Maps: controls sit above the ETA card, end side.
            // In nav mode the sheet is taller (ETA), so lift FABs.
            Positioned(
              right: 12,
              bottom: navigating ? 320 : 180,
              child: const MapFabs(),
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
              const Positioned(
                left: 0,
                right: 0,
                bottom: guidanceRecenterBottomOffset,
                child: Center(child: GuidanceRecenterPill()),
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

/// Inline route-failure line under the nav banner.
///
/// Visible only while [routeErrorProvider] is set — a failed re-route must
/// not silently leave a stale route on screen with no error visible. The
/// close button dismisses it; [fetchRoute] also clears it when a new fetch
/// starts.
class _RouteErrorLine extends ConsumerWidget {
  const _RouteErrorLine();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final error = ref.watch(routeErrorProvider);
    if (error == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Row(
            children: [
              Expanded(child: Text(error)),
              IconButton(
                icon: const Icon(Icons.close),
                tooltip: 'Dismiss route error',
                style: IconButton.styleFrom(
                  minimumSize: const Size(48, 48),
                ),
                onPressed: () {
                  ref.read(routeErrorProvider.notifier).state = null;
                },
              ),
            ],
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
/// Pushes the same placeholder routes as [TripDrawer].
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
                    builder: (_) => const CreateTripPlaceholderScreen(),
                  ),
                ),
                child: const Text('Create trip'),
              ),
              const SizedBox(height: 8),
              OutlinedButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const JoinTripPlaceholderScreen(),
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
