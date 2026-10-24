import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';
import 'package:share_plus/share_plus.dart';
import 'package:navora/core/links/link_parser.dart';
import 'package:navora/features/home/map/map_tiles.dart';
import 'package:navora/features/home/providers/map_ui_providers.dart';
import 'package:navora/features/home/widgets/map_fabs.dart';
import 'package:navora/features/home/widgets/route_itinerary_sheet.dart';
import 'package:navora/features/home/places/geocode_repository.dart';
import 'package:navora/features/navigation/drive_camera.dart';
import 'package:navora/features/navigation/route_icons.dart';
import 'package:navora/features/navigation/route_models.dart';
import 'package:navora/features/navigation/route_providers.dart';
import 'package:navora/features/navigation/routing_repository.dart';
import 'package:navora/features/tracks/data/track_models.dart';
import 'package:navora/features/tracks/providers/track_providers.dart';
import 'package:navora/features/tracks/ui/tracks_screen.dart'
    show formatTrackDistance, formatTrackDuration;
import 'package:navora/features/trips/data/demo_convoy_repository.dart';
import 'package:navora/features/trips/providers/trip_providers.dart';
import 'package:navora/features/bookmarks/providers/bookmark_providers.dart';
import 'package:navora/features/trips/ui/trip_share_card.dart';
import 'package:navora/shared/models/bookmark.dart';
import 'package:navora/shared/models/live_position.dart';
import 'package:navora/shared/models/trip.dart';
import 'package:navora/shared/widgets/trip_card.dart';

/// Bottom sheet for the maps-home view: trip vibe summary + recent trips.
///
/// Sizes mirror the maps-home spec: peek 0.22, collapsed 0.12, expanded 0.75.
/// Title is `Trip vibe` until a trip is selected ([selectedTripIdProvider]),
/// then it shows the trip name. The status chip reads `Last updated Xs ago`.
/// Age is `max(live updatedAt, else trip createdAt)` — honest only once
/// watchLive yields fixes (mock yields none; see the TODO below): until
/// P0-02 wires real GPS, `createdAt` is a liveness proxy, NOT a GPS fix age.
/// The chip greys out once the data is older than 90s. The trip list is
/// filtered by [searchQueryProvider] (name/origin/destination contains).
class TripVibeSheet extends ConsumerWidget {
  final DraggableScrollableController controller;

  const TripVibeSheet({super.key, required this.controller});

  /// Starts free in-app routing to [destination] over OSRM (no keys).
  ///
  /// Delegates to the shared [startRouteTo] entry (same one the Android Auto
  /// search-row command uses): origin is the last GPS fix when known, else
  /// the default trip area (with a SnackBar saying so). Enables follow-me so
  /// the camera tracks the user. All navigation stays in-app.
  void _startRoute(WidgetRef ref, LatLng destination, BuildContext context) {
    final noFix = startRouteTo(ref.read, destination);
    if (noFix && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('No GPS fix — routing from trip area'),
        ),
      );
    }
  }

  /// Starts the scripted demo convoy to Bhosari (Abhi + Bapu + Me).
  ///
  /// Delegates to the shared [startDemoConvoy] entry so the sheet button and
  /// the Android Auto `startDemo` command can never drift. Returns whether
  /// the canned (offline) route backed the demo, which this button reports.
  Future<void> _startDemo(WidgetRef ref, BuildContext context) async {
    final offline = await startDemoConvoy(ref.read);
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(offline
            ? 'Demo convoy — Abhi & Bapu riding (offline route)'
            : 'Demo convoy — Abhi & Bapu riding'),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tripsAsync = ref.watch(watchTripsProvider);
    // Loading shows the same empty text as no-trips; error shows retry.
    final allTrips = tripsAsync.value ?? const <Trip>[];
    final memberCounts = ref.watch(tripMemberCountsProvider);
    final query = ref.watch(searchQueryProvider);
    final trips = filterTripsByQuery(allTrips, query);
    final selectedId = ref.watch(selectedTripIdProvider);
    final activeId = activeTripId(allTrips, selectedId);
    final Trip? focus = (activeId == null
        ? null
        : _findTrip(allTrips, activeId));
    final Trip? resolved = focus ?? (allTrips.isEmpty ? null : allTrips.last);

    // TODO(P0-02): createdAt below is NOT a GPS fix age — it only stands in
    // because mock watchLive yields [] and Member carries no timestamp.
    // Real liveness = max live updatedAt per member; do not present the
    // createdAt fallback as GPS age once live fixes exist.
    final live = resolved == null
        ? const <LivePosition>[]
        : (ref.watch(livePositionsProvider(resolved.id)).value ??
              const <LivePosition>[]);
    var anchor = resolved?.createdAt;
    for (final p in live) {
      if (anchor == null || p.updatedAt.isAfter(anchor)) {
        anchor = p.updatedAt;
      }
    }
    final ageSec = anchor == null
        ? 0
        : DateTime.now().difference(anchor).inSeconds.clamp(0, 1 << 31);
    final stale = ageSec > 90;
    final savedIds = ref.watch(savedTripIdsProvider);
    final isSaved = resolved != null && savedIds.contains(resolved.id);
    final searchPlace = ref.watch(searchFocusProvider);
    final routeRequested = ref.watch(routeOriginProvider) != null &&
        ref.watch(routeDestinationProvider) != null;
    // Google Maps: once guiding, the Navigate entries disappear — the
    // sheet becomes route-only (ETA + End + steps in _RouteSection).
    final navigating = ref.watch(navigatingProvider);

    return DraggableScrollableSheet(
      controller: controller,
      // Google Maps: nav peek is taller so the ETA (time + distance •
      // arrival + End) is fully visible without a drag — explore peek
      // stays compact.
      initialChildSize: navigating ? 0.32 : 0.22,
      minChildSize: navigating ? 0.22 : 0.12,
      maxChildSize: 0.75,
      expand: false,
      builder: (context, scrollController) {
        return Material(
          elevation: 4,
          borderRadius:
              const BorderRadius.vertical(top: Radius.circular(16)),
          child: SingleChildScrollView(
            controller: scrollController,
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Semantics(
                  label: 'Trip details',
                  container: true,
                  child: Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: Theme.of(context).colorScheme.outlineVariant,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                if (searchPlace != null) ...[
                  Row(
                    children: [
                      const Icon(Icons.place, color: Colors.red),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              searchPlace.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            Text(
                              searchPlace.subtitle,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                      // Google Maps: destination is locked while guiding —
                      // dismiss returns with End/Clear, not mid-navigation.
                      if (!navigating)
                        Semantics(
                          label: 'Dismiss search result',
                          button: true,
                          child: IconButton(
                            icon: const Icon(Icons.close),
                            constraints: const BoxConstraints(
                              minWidth: 48,
                              minHeight: 48,
                            ),
                            onPressed: () => ref
                                .read(searchFocusProvider.notifier)
                                .state = null,
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  // Google Maps: while guiding the Navigate/Share entry is
                  // gone — _RouteSection below owns ETA + End + steps.
                  if (!navigating)
                    Row(
                      children: [
                        Expanded(
                          child: FilledButton.icon(
                            style: FilledButton.styleFrom(
                              minimumSize: const Size(48, 48),
                            ),
                            onPressed: () => _startRoute(
                              ref,
                              LatLng(searchPlace.lat, searchPlace.lng),
                              context,
                            ),
                            icon: const Icon(Icons.navigation),
                            label: const Text('Navigate'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size(48, 48),
                            ),
                            onPressed: () async {
                              try {
                                await Share.share(
                                  '${searchPlace.title}\n'
                                  'https://www.openstreetmap.org/'
                                  '?mlat=${searchPlace.lat}'
                                  '&mlon=${searchPlace.lng}'
                                  '#map=15/${searchPlace.lat}/${searchPlace.lng}',
                                );
                              } catch (_) {
                                // No share target: stay on the map.
                              }
                            },
                            icon: const Icon(Icons.share_outlined),
                            label: const Text('Share'),
                          ),
                        ),
                      ],
                    ),
                  const Divider(height: 24),
                ],
                if (routeRequested) ...[
                  const _RouteSection(),
                  const Divider(height: 24),
                ],
                // Google Maps: while guiding, the ops menu (media, report,
                // share, search, directions, toggles, avatar) sits below
                // the route card — explore UI stays hidden until End/Clear.
                if (navigating) ...[
                  const _NavOpsMenu(),
                ],
                // Google Maps: guiding hides vibe summary + trip list — the
                // sheet is route-only until End/Clear restores explore UI.
                if (!navigating) ...[
                  Text(
                    focus?.name ?? 'Trip vibe',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 4),
                  if (resolved != null)
                    Chip(
                      label: Text('Last updated ${ageSec}s ago'),
                      labelStyle: TextStyle(
                        color: stale
                            ? Theme.of(context).colorScheme.outline
                            : Theme.of(context).colorScheme.onSurface,
                      ),
                    ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 4,
                    runSpacing: 4,
                    children: [
                      TextButton(
                        style: TextButton.styleFrom(
                          minimumSize: const Size(48, 48),
                        ),
                        onPressed: () => _startRoute(
                          ref,
                          const LatLng(
                            defaultMapCenterLat,
                            defaultMapCenterLng,
                          ),
                          context,
                        ),
                        child: const Text('Navigate'),
                      ),
                      Semantics(
                        button: true,
                        label: 'Share trip invite',
                        child: TextButton(
                          style: TextButton.styleFrom(
                            minimumSize: const Size(48, 48),
                          ),
                          // Same QR/deep-link card the trip drawer uses.
                          onPressed: resolved == null
                              ? null
                              : () => unawaited(
                                    showTripShareSheet(context, resolved),
                                  ),
                          child: const Text('Share'),
                        ),
                      ),
                      Semantics(
                        button: true,
                        label: isSaved ? 'Unsave trip' : 'Save trip',
                        child: TextButton(
                          style: TextButton.styleFrom(
                            minimumSize: const Size(48, 48),
                          ),
                          onPressed: resolved == null
                              ? null
                              : () async {
                                  await toggleSavedTrip(ref, resolved.id);
                                },
                          child: Text(isSaved ? 'Saved ✓' : 'Save'),
                        ),
                      ),
                      Semantics(
                        button: true,
                        label: 'Start demo convoy',
                        child: TextButton.icon(
                          style: TextButton.styleFrom(
                            minimumSize: const Size(48, 48),
                          ),
                          onPressed: () => _startDemo(ref, context),
                          icon: const Icon(Icons.groups_outlined),
                          label: const Text('Demo convoy'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  _TripMemory(trip: resolved),
                  const SizedBox(height: 8),
                  if (tripsAsync.hasError)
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
                  else if (trips.isEmpty)
                    const Text('No trips yet — create one to get started.')
                  else
                    for (final trip in trips)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: TripCard(
                          trip: trip,
                          memberCount: memberCounts[trip.id] ?? 0,
                        ),
                      ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}

/// W2-1 trip memory: tracks recorded for the active trip (tagged via
/// [TrackRecorder.start]) plus a record toggle for this trip.
///
/// Recording is deliberately independent of guidance: the recorder keeps
/// running when navigation End runs (audit §6.9) — only this toggle (or the
/// map chip) stops it. Tracks is a single 48 dp action with toggled semantics.
class _TripMemory extends ConsumerWidget {
  final Trip? trip;

  const _TripMemory({required this.trip});

  Future<void> _toggle(BuildContext context, WidgetRef ref, Trip trip) async {
    final recorder = ref.read(trackRecorderProvider);
    final messenger = ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar();
    if (recorder.isRecording) {
      final points = [for (final point in recorder.points) point.latLng];
      final track = await finishTrackRecording(ref);
      if (track == null) {
        messenger.showSnackBar(
          const SnackBar(content: Text('Too short — track discarded')),
        );
        return;
      }
      ref.read(trackOverlayProvider.notifier).state = points;
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            'Trip track saved · ${formatTrackDistance(track.stats.distanceM)} '
            '· ${formatTrackDuration(track.stats.durationS)}',
          ),
        ),
      );
      return;
    }
    recorder.start(tripId: trip.id, name: '${trip.name} track');
    messenger.showSnackBar(
      const SnackBar(content: Text('Recording trip track')),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final trip = this.trip;
    if (trip == null) return const SizedBox.shrink();
    final tracks = ref.watch(tracksProvider).value ?? const <Track>[];
    final memory = tracksForTrip(tracks, trip.id);
    final recorder = ref.read(trackRecorderProvider);
    return ListenableBuilder(
      listenable: recorder,
      builder: (context, _) {
        final recordingThis =
            recorder.isRecording && recorder.tripId == trip.id;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Trip memory',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
                Semantics(
                  label: recordingThis
                      ? 'Stop recording this trip track'
                      : 'Record track for ${trip.name}',
                  toggled: recordingThis,
                  button: true,
                  container: true,
                  excludeSemantics: true,
                  onTap: () => _toggle(context, ref, trip),
                  child: TextButton.icon(
                    style: TextButton.styleFrom(
                      minimumSize: const Size(48, 48),
                    ),
                    onPressed: () => _toggle(context, ref, trip),
                    icon: Icon(
                      recordingThis
                          ? Icons.stop
                          : Icons.fiber_manual_record,
                    ),
                    label: Text(recordingThis ? 'Stop' : 'Record'),
                  ),
                ),
              ],
            ),
            if (memory.isEmpty)
              const Text('No tracks recorded for this trip.')
            else
              for (final track in memory.take(3))
                Text(
                  '${track.name} · '
                  '${formatTrackDistance(track.stats.distanceM)} · '
                  '${formatTrackDuration(track.stats.durationS)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
          ],
        );
      },
    );
  }
}

Trip? _findTrip(List<Trip> trips, String id) {
  for (final trip in trips) {
    if (trip.id == id) return trip;
  }
  return null;
}

/// Origin label for the directions entry row: the GPS fix reads as
/// `Your location` (Maps wording), anything else as `Chosen start`.
String _originLabel(LatLng? origin, LatLng? me) {
  if (origin == null) return 'Choose start';
  if (me != null && origin == me) return 'Your location';
  return 'Chosen start';
}

/// Destination label: the pinned search result title when it matches,
/// else a plain `Destination`.
String _destinationLabel(LatLng? destination, PlaceSearchResult? focus) {
  if (destination == null) return 'Choose destination';
  if (focus != null &&
      focus.lat == destination.latitude &&
      focus.lng == destination.longitude) {
    return focus.title;
  }
  return 'Destination';
}

/// Route option card label: `19 min · 19.1 km via Nagar Road`.
String _optionLabel(TripRoute route) {
  final mins = (route.durationS / 60).round();
  final km = (route.distanceM / 1000).toStringAsFixed(1);
  final via = routeViaName(route);
  return via.isEmpty ? '$mins min · $km km' : '$mins min · $km km $via';
}

/// In-app route card: free OSRM route header + turn-by-turn steps.
///
/// Shown only while route endpoints are set ([routeOriginProvider] +
/// [routeDestinationProvider]). Loading shows a spinner, failures show a
/// no-route card with retry; the external-maps fallback lives on the
/// search card and [MapFabs]. While [navigatingProvider] is true, GPS
/// fixes drive follow-me (via [mapFollowModeProvider]), auto-reroute on
/// >50m deviation (max once per 10s), and arrival confirmation within 25m
/// of the destination pin or route end (stops only on user confirmation).
/// Icon for a truthful route-attribute badge (text is always rendered too).
IconData _attributeIcon(RouteAttribute attribute) => switch (attribute) {
      RouteAttribute.toll => Icons.toll_outlined,
      RouteAttribute.highway => Icons.moving_outlined,
      RouteAttribute.ferry => Icons.directions_boat_outlined,
    };

class _RouteSection extends ConsumerWidget {
  const _RouteSection();

  static const _rerouteThrottle = Duration(seconds: 10);

  /// Shares the CURRENT route request as the canonical Navora route link
  /// (same link format the deep-link parser accepts, W1-5). Falls back to
  /// copying the link when no share target exists - never throws.
  static Future<void> _shareRoute(BuildContext context, WidgetRef ref) async {
    final link = currentRouteLink(ref.read);
    if (link == null) return;
    final shareLink = buildRouteShareLink(link);
    final nativeUri = buildRouteNativeUri(link).toString();
    try {
      await Share.share('Route in Navora\n$shareLink\n$nativeUri');
      return;
    } catch (_) {
      // No share target (tests/desktop): copy the web link instead.
    }
    try {
      await Clipboard.setData(ClipboardData(text: shareLink));
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Route link copied')),
      );
    } catch (_) {
      // Clipboard unavailable too: stay on the map, never crash.
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final routeAsync = ref.watch(routeProvider);
    final navigating = ref.watch(navigatingProvider);
    final me = ref.watch(myPositionProvider);
    final notice = ref.watch(routeNoticeProvider);
    final routes = ref.watch(routesProvider).value ?? const <TripRoute>[];
    final selected = ref.watch(selectedRouteIndexProvider);
    // Clamped: a reroute can return fewer alternates than the old index.
    final selectedIndex =
        routes.isEmpty ? 0 : selected.clamp(0, routes.length - 1);
    final origin = ref.watch(routeOriginProvider);
    final destination = ref.watch(routeDestinationProvider);
    final searchPlace = ref.watch(searchFocusProvider);

    // Deviation → reroute; arrival → confirm-and-stop (provider writes
    // only, except the arrival dialog which needs a BuildContext).
    ref.listen<LatLng?>(myPositionProvider, (prev, next) {
      if (next == null || !ref.read(navigatingProvider)) return;
      final route = ref.read(routeProvider).value;
      final dest = ref.read(routeDestinationProvider);
      if (route == null || dest == null) return;
      // Arrival always wins — but stops only with the user's permission
      // (Maps-style confirmation). `routeEnd` matters because snapped
      // routes often end well off the destination pin; without it,
      // navigation never stops at the destination.
      if (ref.read(arrivalAskedForProvider) != dest &&
          hasArrived(
            me: next,
            destination: dest,
            routeEnd:
                route.points.isEmpty ? null : route.points.last,
          )) {
        ref.read(arrivalAskedForProvider.notifier).state = dest;
        if (context.mounted) {
          final label = _destinationLabel(
            dest,
            ref.read(searchFocusProvider),
          );
          final messenger = ScaffoldMessenger.of(context);
          unawaited(showDialog<void>(
            context: context,
            barrierDismissible: false,
            builder: (dialogContext) => AlertDialog(
              title: const Text("You've arrived"),
              content: Text('End navigation to $label?'),
              actions: [
                TextButton(
                  onPressed: () =>
                      Navigator.of(dialogContext).pop(),
                  child: const Text('Keep going'),
                ),
                FilledButton(
                  onPressed: () {
                    ref.read(routeNoticeProvider.notifier).state =
                        'Arrived at destination ✓';
                    // Full exit: lines, pills, sim, and demo residue all go
                    // (ending at arrival means the trip is over — keeping
                    // the preview lines was reported as a bug).
                    exitNavigation(ref);
                    Navigator.of(dialogContext).pop();
                    messenger.showSnackBar(
                      const SnackBar(
                        content: Text('Arrived at destination ✓'),
                      ),
                    );
                  },
                  child: const Text('End navigation'),
                ),
              ],
            ),
          ));
        }
        return;
      }
      // First real fix after a fallback start: the origin froze as the
      // trip area because no fix existed yet. Re-anchor to the fix when
      // it is near the route (a far fix is the reroute case below).
      // Returns early: deviation is re-evaluated against the refetched
      // route.
      const fallback =
          LatLng(defaultMapCenterLat, defaultMapCenterLng);
      final origin = ref.read(routeOriginProvider);
      if (origin != null &&
          origin == fallback &&
          const Distance().as(LengthUnit.Meter, origin, next) > 25 &&
          minDistanceToRouteM(route, next) <= 50) {
        ref.read(routeOriginProvider.notifier).state = next;
        return;
      }
      if (minDistanceToRouteM(route, next) > 50) {
        final last = ref.read(lastRerouteAtProvider);
        final now = DateTime.now();
        if (last != null && now.difference(last) < _rerouteThrottle) return;
        ref.read(lastRerouteAtProvider.notifier).state = now;
        ref.read(routeOriginProvider.notifier).state = next;
        // Road-free base copy: the refetch hasn't landed, so the old
        // route's road must not freeze into the banner (refresh below
        // suffixes the NEW route's road once it resolves).
        ref.read(routeNoticeProvider.notifier).state = rerouteBaseNotice;
        ref.invalidate(routeProvider);
      }
    });

    // Reroute refresh: suffix the pending base notice with the NEW route's
    // road. Settled-data only — reloads carry the previous (stale) value
    // while loading. Any other notice (arrival, null) is left alone. When
    // the post-reroute refetch resolves empty (offline), the optimistic
    // base notice is cleared — never a banner with no route behind it.
    ref.listen<AsyncValue<TripRoute?>>(routeProvider, (prev, next) {
      if (next.isLoading) return;
      if (ref.read(routeNoticeProvider) != rerouteBaseNotice) return;
      final fresh = next.value;
      ref.read(routeNoticeProvider.notifier).state =
          fresh == null ? null : rerouteNoticeFor(fresh);
    });

    final route = routeAsync.value;
    final currentStep =
        (me != null && route != null) ? nearestStepIndex(route, me) : -1;
    // Preview header metadata (Maps order): a null toll hides the chip —
    // OSRM exposes no toll data; Valhalla-sourced routes may fill it later.
    final previewVia = route == null ? '' : routeViaName(route);
    final previewToll = route == null ? null : tollTextFor(route);
    final previewAttributes =
        route == null ? const <RouteAttribute>[] : routeAttributes(route);
    final previewTripId = ref.watch(selectedTripIdProvider);
    final previewSaved = previewTripId != null &&
        ref.watch(savedTripIdsProvider).contains(previewTripId);

    return Semantics(
      label: 'Route details',
      container: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Directions entry row: origin → destination + swap (Maps mode).
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.my_location, size: 16),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _originLabel(origin, me),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style:
                                Theme.of(context).textTheme.titleSmall,
                          ),
                        ),
                      ],
                    ),
                    Padding(
                      padding: const EdgeInsets.only(left: 7),
                      child: Container(
                        width: 2,
                        height: 12,
                        color: Theme.of(context)
                            .colorScheme
                            .outlineVariant,
                      ),
                    ),
                    Row(
                      children: [
                        const Icon(Icons.place, size: 16, color: Colors.red),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _destinationLabel(destination, searchPlace),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style:
                                Theme.of(context).textTheme.titleSmall,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              Semantics(
                label: 'Swap origin and destination',
                button: true,
                child: IconButton(
                  icon: const Icon(Icons.swap_vert),
                  constraints: const BoxConstraints(
                    minWidth: 48,
                    minHeight: 48,
                  ),
                  onPressed: () => swapRouteEndpoints(ref),
                ),
              ),
              Semantics(
                label: 'Clear route',
                button: true,
                child: IconButton(
                  icon: const Icon(Icons.close),
                  constraints: const BoxConstraints(
                    minWidth: 48,
                    minHeight: 48,
                  ),
                  onPressed: () {
                    // Full exit (also drops a demo/sim) so the camera
                    // stops tracking and explore UI returns.
                    ref.read(routeNoticeProvider.notifier).state = null;
                    exitNavigation(ref);
                  },
                ),
              ),
            ],
          ),
          // Mode tabs + prefs + stops (Task 5). Transit is out of scope:
          // drive/bike/foot only, matching OSRM capability.
          const SizedBox(height: 8),
          const _ModeTabs(),
          const SizedBox(height: 8),
          const _RoutePrefs(),
          const _WaypointStops(),
          // Gray alternate routes as option cards (Maps route options).
          if (routes.length > 1) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                for (var i = 0; i < routes.length; i++)
                  ChoiceChip(
                    label: Text(_optionLabel(routes[i])),
                    selected: i == selectedIndex,
                    onSelected: (_) => ref
                        .read(selectedRouteIndexProvider.notifier)
                        .state = i,
                  ),
              ],
            ),
          ],
          // Google Maps ETA footer: white card, 28px green time +
          // 16px grey distance • ETA. Reference: Nav SDK
          // CustomNavigationFooterExample (radius 12, padding 20/8).
          if (navigating && route != null) ...[
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding:
                  const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surface,
                borderRadius: BorderRadius.circular(12),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withAlpha(25),
                    blurRadius: 8,
                    offset: const Offset(0, -2),
                  ),
                ],
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          formatLongDuration(route.durationS),
                          style: TextStyle(
                            color: Colors.green.shade800,
                            fontSize: 28,
                            fontWeight: FontWeight.w500,
                            height: 1.1,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '${(route.distanceM / 1000).toStringAsFixed(1)} km · ${formatArrivalTime(route.durationS)}',
                          style: TextStyle(
                            color: Colors.grey.shade700,
                            fontSize: 16,
                          ),
                        ),
                      ],
                    ),
                  ),
                  TextButton(
                    style: TextButton.styleFrom(
                      minimumSize: const Size(48, 48),
                      foregroundColor:
                          Theme.of(context).colorScheme.error,
                    ),
                    onPressed: () => exitNavigation(ref),
                    child: const Text('End'),
                  ),
                  Builder(
                    builder: (context) {
                      final simulating = ref.watch(simulatingProvider);
                      return Semantics(
                        label: simulating
                            ? 'Stop simulation'
                            : 'Simulate drive',
                        button: true,
                        child: IconButton(
                          icon: Icon(simulating
                              ? Icons.stop
                              : Icons.play_arrow),
                          constraints: const BoxConstraints(
                            minWidth: 48,
                            minHeight: 48,
                          ),
                          tooltip: simulating
                              ? 'Stop mock drive'
                              : 'Simulate drive along route',
                          onPressed: () {
                            final sim =
                                ref.read(driveSimulatorProvider);
                            if (simulating) {
                              sim.stop();
                              ref
                                  .read(simulatingProvider.notifier)
                                  .state = false;
                            } else {
                              sim.start(ref, route);
                            }
                          },
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
            if (ref.watch(demoRepositoryProvider) != null)
              const _PacerChips(),
          ] else if (route != null) ...[
            const SizedBox(height: 8),
            // Maps preview order: green time → reason → meta → action row.
            Text(
              formatLongDuration(route.durationS),
              style: TextStyle(
                color: Colors.green.shade800,
                fontSize: 28,
                fontWeight: FontWeight.w500,
                height: 1.1,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              routeReasonText(route, isFastest: selectedIndex == 0),
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            const SizedBox(height: 4),
            Text(
              '${(route.distanceM / 1000).toStringAsFixed(1)} km · ${formatArrivalTime(route.durationS)}',
              style: TextStyle(
                color: Colors.grey.shade700,
                fontSize: 16,
              ),
            ),
            if (previewVia.isNotEmpty)
              Text(
                previewVia,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            if (previewToll != null) Chip(label: Text(previewToll)),
            // Truthful engine-reported attributes only (W2-3): text + icon,
            // never colour-only, and a null/unknown flag renders nothing.
            if (previewAttributes.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final attribute in previewAttributes)
                      Chip(
                        avatar: Icon(_attributeIcon(attribute), size: 16),
                        label: Text(routeAttributeLabel(attribute)),
                      ),
                  ],
                ),
              ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(48, 52),
                    ),
                    onPressed: () {
                      ref.read(routeNoticeProvider.notifier).state = null;
                      ref.read(navigatingProvider.notifier).state = true;
                      ref.read(mapFollowModeProvider.notifier).state =
                          FollowMode.me;
                    },
                    child: const Text('Start'),
                  ),
                ),
                const SizedBox(width: 4),
                // Add stops (W2-3): taps drop the current search focus as
                // an intermediate stop (cap maxWaypoints = 5, inserted
                // between origin/destination). Disabled with a tooltip
                // reason when there is nothing to add.
                Builder(
                  builder: (context) {
                    final stops = ref.watch(waypointsProvider);
                    final LatLng? stop = searchPlace == null
                        ? null
                        : LatLng(searchPlace.lat, searchPlace.lng);
                    final canAdd =
                        stop != null && stops.length < maxWaypoints;
                    final reason = stops.length >= maxWaypoints
                        ? 'Max $maxWaypoints stops'
                        : (stop == null
                            ? 'Search a place to add it as a stop'
                            : 'Add search result as a stop');
                    return Tooltip(
                      message: reason,
                      child: Semantics(
                        label: 'Add stops',
                        button: true,
                        enabled: canAdd,
                        child: IconButton(
                          icon:
                              const Icon(Icons.add_location_alt_outlined),
                          constraints: const BoxConstraints(
                            minWidth: 48,
                            minHeight: 48,
                          ),
                          // Null-checked inline (not via `canAdd`) so
                          // promotion is explicit at the use site.
                          onPressed: stop == null ||
                                  stops.length >= maxWaypoints
                              ? null
                              : () => addWaypoint(ref, stop),
                        ),
                      ),
                    );
                  },
                ),
                Semantics(
                  label: 'Share route',
                  button: true,
                  child: IconButton(
                    icon: const Icon(Icons.share_outlined),
                    constraints: const BoxConstraints(
                      minWidth: 48,
                      minHeight: 48,
                    ),
                    tooltip: 'Share route',
                    onPressed: destination == null
                        ? null
                        : () => _shareRoute(context, ref),
                  ),
                ),
                Semantics(
                  label: 'Save route',
                  button: true,
                  child: IconButton(
                    icon: const Icon(Icons.add_road_outlined),
                    constraints: const BoxConstraints(
                      minWidth: 48,
                      minHeight: 48,
                    ),
                    tooltip: 'Save route',
                    onPressed: destination == null
                        ? null
                        : () async {
                            final origin = ref.read(routeOriginProvider);
                            final savedDestination =
                                ref.read(routeDestinationProvider);
                            if (origin == null || savedDestination == null) {
                              return;
                            }
                            final label =
                                _destinationLabel(savedDestination, searchPlace);
                            await ref
                                .read(bookmarksProvider.notifier)
                                .addRoute(SavedRoute(
                                  id: newSavedRouteId(),
                                  name: 'Route to $label',
                                  origin: origin,
                                  destination: savedDestination,
                                  waypoints: ref.read(waypointsProvider),
                                  mode: ref.read(routeModeProvider).name,
                                ));
                            if (!context.mounted) return;
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('Route saved')),
                            );
                          },
                  ),
                ),
                Semantics(
                  label: previewSaved ? 'Unsave trip' : 'Save trip',
                  button: true,
                  child: IconButton(
                    icon: Icon(previewSaved
                        ? Icons.bookmark
                        : Icons.bookmark_border),
                    constraints: const BoxConstraints(
                      minWidth: 48,
                      minHeight: 48,
                    ),
                    tooltip: previewSaved ? 'Unsave trip' : 'Save trip',
                    onPressed: previewTripId == null
                        ? null
                        : () async {
                            await toggleSavedTrip(ref, previewTripId);
                          },
                  ),
                ),
              ],
            ),
          ],
          if (notice != null) ...[
            const SizedBox(height: 4),
            Text(
              notice,
              style: TextStyle(
                color: Theme.of(context).colorScheme.primary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
          const SizedBox(height: 4),
          if (routeAsync.isLoading)
            const Row(
              children: [
                SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                SizedBox(width: 12),
                Expanded(child: Text('Finding free route…')),
              ],
            )
          else if (route == null)
            Row(
              children: [
                const Expanded(
                  child: Text('No route found — check connection'),
                ),
                TextButton(
                  style: TextButton.styleFrom(
                    minimumSize: const Size(48, 48),
                  ),
                  // Invalidate the list provider (cascades to the
                  // selected-route provider): invalidating only
                  // routeProvider re-reads the cached [] without a
                  // network fetch, so Retry would silently do nothing.
                  onPressed: () => ref.invalidate(routesProvider),
                  child: const Text('Retry'),
                ),
              ],
            )
          else
            for (var i = 0; i < route.steps.length; i++)
              Container(
                margin: const EdgeInsets.only(bottom: 4),
                decoration: BoxDecoration(
                  color: navigating && i == currentStep
                      ? Theme.of(context).colorScheme.primaryContainer
                      : null,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: ListTile(
                  dense: true,
                  leading: Icon(maneuverIcon(
                    route.steps[i].maneuverType,
                    route.steps[i].modifier,
                  )),
                  title: Text(route.steps[i].instruction),
                  subtitle: Text(
                    formatStepDistance(route.steps[i].distanceM),
                  ),
                ),
              ),
        ],
      ),
    );
  }
}

/// Travel-mode tabs (Task 5): drive/bike/foot with per-mode ETAs from
/// [modeEtasProvider] (parallel fetch). A mode whose fetch failed shows its
/// bare name. Transit is out of scope (no free GTFS wiring). 48dp segments
/// with container semantics; switching resets the selected alternate.
class _ModeTabs extends ConsumerWidget {
  const _ModeTabs();

  String _tabLabel(String name, TripRoute? eta) {
    if (eta == null) return name;
    // Shared ETA math (formatLongDuration family) — never separate math,
    // so tab ETAs match the preview header and footer.
    return '$name · ${formatLongDuration(eta.durationS)}';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mode = ref.watch(routeModeProvider);
    final etas =
        ref.watch(modeEtasProvider).value ?? const <RouteMode, TripRoute?>{};
    return Semantics(
      label: 'Travel mode',
      container: true,
      child: SegmentedButton<RouteMode>(
        style: SegmentedButton.styleFrom(
          minimumSize: const Size(48, 48),
        ),
        segments: [
          ButtonSegment<RouteMode>(
            value: RouteMode.drive,
            label: Text(_tabLabel('Drive', etas[RouteMode.drive])),
            icon: const Icon(Icons.directions_car),
          ),
          ButtonSegment<RouteMode>(
            value: RouteMode.bike,
            label: Text(_tabLabel('Bike', etas[RouteMode.bike])),
            icon: const Icon(Icons.directions_bike),
          ),
          ButtonSegment<RouteMode>(
            value: RouteMode.foot,
            label: Text(_tabLabel('Walk', etas[RouteMode.foot])),
            icon: const Icon(Icons.directions_walk),
          ),
        ],
        selected: {mode},
        onSelectionChanged: (selected) {
          ref.read(routeModeProvider.notifier).state = selected.first;
          ref.read(selectedRouteIndexProvider.notifier).state = 0;
        },
      ),
    );
  }
}

/// Route avoid prefs, honoured for real (W2-3).
///
/// Active avoid options switch the route request to the free keyless
/// Valhalla endpoint with explicit costing_options (probed HTTP 200); with
/// none active the OSRM path is unchanged. Bike/foot toggles are disabled
/// with an honest reason because the free OSRM bike/foot profiles cannot
/// express avoid classes (probed HTTP 400) - no invalid parameter ever
/// reaches a server. 48dp chips with toggle semantics.
class _RoutePrefs extends ConsumerWidget {
  const _RoutePrefs();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mode = ref.watch(routeModeProvider);
    final supported = avoidOptionsSupportedForMode(mode);
    final avoidTolls = ref.watch(avoidTollsProvider);
    final avoidHighways = ref.watch(avoidHighwaysProvider);
    final avoidFerries = ref.watch(avoidFerriesProvider);
    final active = avoidTolls || avoidHighways || avoidFerries;
    final reason = supported
        ? null
        : 'Not available for this mode — avoid options use Valhalla and are drive only';
    Widget chip({
      required String label,
      required bool selected,
      required VoidCallback onSelected,
    }) {
      final toggle = Semantics(
        label: label,
        toggled: selected,
        enabled: supported,
        child: FilterChip(
          label: Text(label),
          selected: selected,
          onSelected: supported ? (_) => onSelected() : null,
        ),
      );
      return reason == null ? toggle : Tooltip(message: reason, child: toggle);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Wrap(
          spacing: 8,
          children: [
            chip(
              label: 'Avoid tolls',
              selected: avoidTolls,
              onSelected: () {
                ref.read(avoidTollsProvider.notifier).state = !avoidTolls;
              },
            ),
            chip(
              label: 'Avoid highways',
              selected: avoidHighways,
              onSelected: () {
                ref.read(avoidHighwaysProvider.notifier).state =
                    !avoidHighways;
              },
            ),
            chip(
              label: 'Avoid ferries',
              selected: avoidFerries,
              onSelected: () {
                ref.read(avoidFerriesProvider.notifier).state =
                    !avoidFerries;
              },
            ),
          ],
        ),
        if (reason != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              reason,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          )
        else if (active)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              'Honouring avoid options via Valhalla (drive only)',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
      ],
    );
  }
}

/// Intermediate-stop editor (W2-3: replace / remove / reorder, cap 5).
///
/// Zero-height while no stops. Each stop row is a label plus explicit 48dp
/// actions with Semantics labels: move up/down (reorder), replace with the
/// current search result, remove. Every edit goes through the provider
/// helpers, which refetch exactly once and clamp the selected alternate
/// (audit §6.1/§6.8). A bare `Chip.deleteIcon` (18px) is NOT used - its tap
/// target is under the 48dp minimum.
class _WaypointStops extends ConsumerWidget {
  const _WaypointStops();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final stops = ref.watch(waypointsProvider);
    if (stops.isEmpty) return const SizedBox.shrink();
    final focus = ref.watch(searchFocusProvider);
    final replacement = focus == null ? null : LatLng(focus.lat, focus.lng);
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Semantics(
        label: 'Route stops',
        container: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (var i = 0; i < stops.length; i++)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Semantics(
                  label: 'Stop ${i + 1} actions',
                  container: true,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Chip(label: Text('Stop ${i + 1}')),
                      _stopAction(
                        label: 'Move stop ${i + 1} up',
                        icon: Icons.arrow_upward,
                        enabled: i > 0,
                        tooltip: i > 0
                            ? 'Move stop ${i + 1} earlier'
                            : 'Already the first stop',
                        onPressed: () => moveWaypoint(ref, i, i - 1),
                      ),
                      _stopAction(
                        label: 'Move stop ${i + 1} down',
                        icon: Icons.arrow_downward,
                        enabled: i < stops.length - 1,
                        tooltip: i < stops.length - 1
                            ? 'Move stop ${i + 1} later'
                            : 'Already the last stop',
                        onPressed: () => moveWaypoint(ref, i, i + 1),
                      ),
                      _stopAction(
                        label: 'Replace stop ${i + 1} with search result',
                        icon: Icons.swap_horiz,
                        enabled: replacement != null,
                        tooltip: replacement == null
                            ? 'Search a place to replace this stop'
                            : 'Replace stop ${i + 1} with the search result',
                        onPressed: () => replaceWaypoint(ref, i, replacement!),
                      ),
                      _stopAction(
                        label: 'Remove stop ${i + 1}',
                        icon: Icons.close,
                        enabled: true,
                        tooltip: 'Remove stop ${i + 1}',
                        onPressed: () => removeWaypoint(ref, i),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// 48dp stop action with an explicit Semantics label and a disabled reason.
  Widget _stopAction({
    required String label,
    required IconData icon,
    required bool enabled,
    required String tooltip,
    required VoidCallback onPressed,
  }) {
    return Tooltip(
      message: tooltip,
      child: Semantics(
        label: label,
        button: true,
        enabled: enabled,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
          child: IconButton(
            icon: Icon(icon, size: 20),
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            onPressed: enabled ? onPressed : null,
          ),
        ),
      ),
    );
  }
}

/// Nav-mode ops menu: Maps bottom-sheet rows while guiding.
///
/// Rendered ONLY while [navigatingProvider] is true (the caller gates it).
/// Plain rows inside the sheet's scroll view — no nested scrollables to
/// trap gestures. Maps order: media stub, report, share, search,
/// directions, traffic toggle, satellite toggle, driving avatar.
/// Every row is 48dp with explicit Semantics. Traffic stays a pure state
/// flag (OSRM has no congestion data — Global Constraint); satellite
/// writes the real [mapStyleProvider]; avatar cycles arrow/car.
class _NavOpsMenu extends ConsumerWidget {
  const _NavOpsMenu();

  /// Shares an OSM link to the destination plus the live-trip id via the
  /// existing [Share.share] path. Never throws (no share target in tests).
  Future<void> _shareTripProgress(WidgetRef ref) async {
    final dest = ref.read(routeDestinationProvider);
    final tripId = ref.read(selectedTripIdProvider);
    final link = dest == null
        ? 'https://www.openstreetmap.org/'
            '#map=14/$defaultMapCenterLat/$defaultMapCenterLng'
        : 'https://www.openstreetmap.org/'
            '?mlat=${dest.latitude}&mlon=${dest.longitude}'
            '#map=15/${dest.latitude}/${dest.longitude}';
    try {
      await Share.share(
        'Follow my Navora trip'
        '${tripId == null ? '' : ' ($tripId)'}:\n$link',
      );
    } catch (_) {
      // No share target: stay on the map, never crash.
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final traffic = ref.watch(showTrafficProvider);
    final satellite = ref.watch(mapStyleProvider) == MapStyle.satellite;
    final avatar = ref.watch(drivingAvatarProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _opsRow(
          label: 'Music',
          icon: Icons.music_note,
          onTap: () => ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Music coming soon')),
          ),
        ),
        _opsRow(
          label: 'Add a report',
          icon: Icons.add_circle_outline,
          // Task 3 entry point — reuse it, never a second report sheet.
          onTap: () => ReportSheet.show(context),
        ),
        _opsRow(
          label: 'Share trip progress',
          icon: Icons.share_outlined,
          onTap: () => _shareTripProgress(ref),
        ),
        // Corridor search lands later: until then a stub tooltip plus a
        // focus request so the search field is ready for typed queries.
        Tooltip(
          message: 'Search along route coming soon',
          child: _opsRow(
            label: 'Search along route',
            icon: Icons.search,
            onTap: () {
              ref.read(searchFieldFocusNonceProvider.notifier).state++;
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text('Search along route coming soon'),
                ),
              );
            },
          ),
        ),
        _opsRow(
          label: 'Directions',
          icon: Icons.directions,
          // Task 2 itinerary — same entry as the banner list icon.
          onTap: () => RouteItinerarySheet.show(context),
        ),
        _opsToggle(
          label: 'Show traffic on map',
          value: traffic,
          onChanged: (v) {
            ref.read(showTrafficProvider.notifier).state = v;
            if (v && context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text('Traffic overlay coming soon'),
                ),
              );
            }
          },
        ),
        _opsToggle(
          label: 'Show satellite map',
          value: satellite,
          onChanged: (v) {
            ref.read(mapStyleProvider.notifier).state =
                v ? MapStyle.satellite : MapStyle.standard;
          },
        ),
        _opsRow(
          label: 'Driving avatar',
          icon: Icons.navigation,
          trailing: avatar == DrivingAvatar.car ? 'Car' : 'Arrow',
          onTap: () => ref
              .read(drivingAvatarProvider.notifier)
              .state = avatar == DrivingAvatar.car
                  ? DrivingAvatar.arrow
                  : DrivingAvatar.car,
        ),
      ],
    );
  }
}

/// One 48dp ops row with button semantics. [trailing] shows the current
/// value for cycling rows (avatar).
Widget _opsRow({
  required String label,
  required IconData icon,
  required VoidCallback onTap,
  String? trailing,
}) {
  return Semantics(
    label: label,
    button: true,
    child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 48),
      child: ListTile(
        leading: Icon(icon),
        title: Text(label),
        trailing: trailing == null ? null : Text(trailing),
        onTap: onTap,
      ),
    ),
  );
}

/// One 48dp toggle row. The [Switch] is semantics-transparent so the row
/// exposes a single merged `label` node; `toggled` carries the on/off
/// state to assistive tech (the excluded Switch contributes none).
/// Tapping the row or the switch flips the value.
Widget _opsToggle({
  required String label,
  required bool value,
  required ValueChanged<bool> onChanged,
}) {
  return Semantics(
    label: label,
    toggled: value,
    child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 48),
      child: ListTile(
        title: Text(label),
        trailing: ExcludeSemantics(
          child: Switch(value: value, onChanged: onChanged),
        ),
        onTap: () => onChanged(!value),
      ),
    ),
  );
}

/// Per-member remaining chips for the demo convoy (`Abhi · 2.1 km · 4 min`).
///
/// Shown only while a demo runs with live pacer data; hidden for empty
/// or stale data. Remaining distance comes from route progress
/// ([remainingRouteM]); minutes divide by the pacer's own speed.
class _PacerChips extends ConsumerWidget {
  const _PacerChips();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final demo = ref.watch(demoRepositoryProvider);
    if (demo == null) return const SizedBox.shrink();
    final route = ref.watch(routeProvider).value;
    if (route == null || route.points.length < 2) {
      return const SizedBox.shrink();
    }
    final live = ref.watch(livePositionsProvider(demoTripId)).value ??
        const <LivePosition>[];
    if (live.isEmpty) return const SizedBox.shrink();
    final members = ref.watch(tripMembersProvider(demoTripId));
    final names = {for (final m in members) m.uid: m.displayName};
    final now = DateTime.now();
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Semantics(
        label: 'Convoy remaining',
        container: true,
        explicitChildNodes: true,
        child: Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final p in live)
              if (!(p.isStale(now)))
                Builder(
                  builder: (context) {
                    final name = (names[p.uid] ?? p.uid).trim();
                    final label = name.isEmpty ? p.uid : name;
                    final String text;
                    if (p.status == 'arrived') {
                      text = '$label · arrived';
                    } else {
                      final remaining = remainingRouteM(
                        route.points,
                        LatLng(p.lat, p.lng),
                      );
                      final mins = (((remaining /
                                          (p.speed > 0 ? p.speed : 1)) /
                                      60)
                                  .round())
                              .clamp(1, 1 << 30);
                      text =
                          '$label · ${(remaining / 1000).toStringAsFixed(1)} km · $mins min';
                    }
                    return Chip(label: Text(text));
                  },
                ),
          ],
        ),
      ),
    );
  }
}
