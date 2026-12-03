import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:navora/core/links/place_link.dart';
import 'package:navora/features/auth/providers/auth_providers.dart';
import 'package:navora/features/bookmarks/ui/bookmarks_screen.dart';
import 'package:navora/features/home/providers/map_ui_providers.dart';
import 'package:navora/features/tracks/ui/tracks_screen.dart';
import 'package:navora/features/trips/providers/trip_providers.dart';
import 'package:navora/features/trips/ui/create_trip_screen.dart';
import 'package:navora/features/trips/ui/join_trip_screen.dart';
import 'package:navora/features/trips/ui/saved_trips_screen.dart';
import 'package:navora/features/settings/settings_screen.dart';
import 'package:navora/features/trips/ui/trip_share_card.dart';
import 'package:navora/shared/models/trip.dart';
import 'package:navora/shared/widgets/trip_card.dart';
import 'package:share_plus/share_plus.dart';

/// Drawer for the maps-home shell: auth line, Create/Join entry points, the
/// saved-trips entry, actions for the active trip (share/QR, save, leave,
/// privacy pause) and the recent-trips list filtered by
/// [searchQueryProvider] (name/origin/destination contains).
///
/// Create/Join push the real screens and select + save the returned trip, so
/// a trip can be created, shared and re-opened from the UI (mock backend).
class TripDrawer extends ConsumerWidget {
  const TripDrawer({super.key});

  Trip? _tripById(List<Trip> trips, String? id) {
    if (id == null) return null;
    for (final trip in trips) {
      if (trip.id == id) return trip;
    }
    return null;
  }

  /// Selects [id] and saves it so Saved trips can re-open it.
  Future<void> _selectTrip(WidgetRef ref, String id) async {
    ref.read(selectedTripIdProvider.notifier).state = id;
    if (!ref.read(savedTripIdsProvider).contains(id)) {
      await toggleSavedTrip(ref, id);
    }
  }

  /// Shares the rider's live position as an OSM link, naming the trip.
  ///
  /// No fix yet → honest SnackBar, never a fabricated coordinate. Share
  /// failures (no share target) degrade to a SnackBar and never crash.
  Future<void> _shareMyLocation(
    BuildContext context,
    WidgetRef ref,
    Trip trip,
  ) async {
    final me = ref.read(myPositionProvider);
    if (me == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Waiting for a GPS fix')),
      );
      return;
    }
    final messenger = ScaffoldMessenger.of(context);
    try {
      await Share.share(
        buildLocationShareText(
          lat: me.latitude,
          lng: me.longitude,
          tripName: trip.name,
        ),
      );
    } catch (_) {
      messenger.showSnackBar(
        const SnackBar(content: Text("Couldn't share location")),
      );
    }
  }

  /// Pushes [builder] after closing the drawer.
  ///
  /// Without this, tapping a drawer entry leaves the drawer open behind the
  /// pushed screen; popping the screen reveals the drawer instead of the map.
  Future<T?> _push<T>(BuildContext context, WidgetBuilder builder) {
    final scaffold = Scaffold.of(context);
    if (scaffold.isDrawerOpen) scaffold.closeDrawer();
    return Navigator.of(context).push<T>(
      MaterialPageRoute<T>(builder: builder),
    );
  }

  Future<void> _openCreate(BuildContext context, WidgetRef ref) async {
    final id = await _push<String>(
      context,
      (_) => const CreateTripScreen(),
    );
    if (id == null || !context.mounted) return;
    await _selectTrip(ref, id);
  }

  Future<void> _openJoin(BuildContext context, WidgetRef ref) async {
    final id = await _push<String>(
      context,
      (_) => const JoinTripScreen(),
    );
    if (id == null || !context.mounted) return;
    await _selectTrip(ref, id);
  }

  Future<void> _openSaved(BuildContext context, WidgetRef ref) async {
    final id = await _push<String>(
      context,
      (_) => const SavedTripsScreen(),
    );
    if (id == null || !context.mounted) return;
    await _selectTrip(ref, id);
  }

  /// Toggles the local privacy-pause flag for [tripId] (gates the future
  /// live-position writer; see [pausedSharingTripIdsProvider]).
  void _toggleSharingPause(WidgetRef ref, String tripId) {
    final next = Set<String>.from(ref.read(pausedSharingTripIdsProvider));
    if (!next.remove(tripId)) next.add(tripId);
    ref.read(pausedSharingTripIdsProvider.notifier).state = next;
  }

  Future<void> _leave(
    BuildContext context,
    WidgetRef ref,
    String tripId,
    String uid,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref.read(tripRepositoryProvider).leaveTrip(tripId, uid: uid);
      messenger.showSnackBar(const SnackBar(content: Text('Left trip')));
    } catch (_) {
      messenger.showSnackBar(
        const SnackBar(content: Text("Couldn't leave the trip")),
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final authState = ref.watch(authStateProvider);
    final tripsAsync = ref.watch(watchTripsProvider);
    final allTrips = tripsAsync.value ?? const <Trip>[];
    final memberCounts = ref.watch(tripMemberCountsProvider);
    final trips = filterTripsByQuery(allTrips, ref.watch(searchQueryProvider));
    final user = authState.value;
    final uid = ref.watch(currentTripUidProvider);
    // ONE stable family watch for the membership lookups below.
    final myTripIds = ref.watch(userTripIdsProvider(uid));
    final active = _tripById(
      allTrips,
      activeTripId(allTrips, ref.watch(selectedTripIdProvider)),
    );
    final activeIsMember = active != null && myTripIds.contains(active.id);
    final pausedIds = ref.watch(pausedSharingTripIdsProvider);
    final sharingPaused = active != null && pausedIds.contains(active.id);
    final savedIds = ref.watch(savedTripIdsProvider);
    final savedCount = savedIds.length;

    return Drawer(
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            user == null
                ? 'Not signed in (mock mode)'
                : 'Signed in as ${user.displayName ?? user.uid}',
          ),
          const SizedBox(height: 12),
          FilledButton(
            style: FilledButton.styleFrom(
              minimumSize: const Size(double.infinity, 48),
            ),
            onPressed: () => _openCreate(context, ref),
            child: const Text('Create trip'),
          ),
          const SizedBox(height: 8),
          OutlinedButton(
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(double.infinity, 48),
            ),
            onPressed: () => _openJoin(context, ref),
            child: const Text('Join trip'),
          ),
          const SizedBox(height: 8),
          OutlinedButton(
            key: const Key('drawer-saved-trips'),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(double.infinity, 48),
            ),
            onPressed: () => _openSaved(context, ref),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('Saved trips'),
                if (savedCount > 0) ...[
                  const SizedBox(width: 6),
                  Text('($savedCount)'),
                ],
              ],
            ),
          ),
          const SizedBox(height: 8),
          OutlinedButton(
            key: const Key('drawer-bookmarks'),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(double.infinity, 48),
            ),
            onPressed: () => _push<void>(
              context,
              (_) => const BookmarksScreen(),
            ),
            child: const Text('Bookmarks'),
          ),
          const SizedBox(height: 8),
          OutlinedButton(
            key: const Key('drawer-tracks'),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(double.infinity, 48),
            ),
            onPressed: () => _push<void>(
              context,
              (_) => const TracksScreen(),
            ),
            child: const Text('Tracks'),
          ),
          const SizedBox(height: 8),
          Semantics(
            label: ref.watch(rulerModeProvider)
                ? 'Stop measuring distance'
                : 'Measure distance',
            button: true,
            container: true,
            excludeSemantics: true,
            onTap: () {
              toggleRulerMode(ref.read);
              Navigator.of(context).pop();
            },
            child: OutlinedButton(
              key: const Key('drawer-ruler'),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(double.infinity, 48),
              ),
              onPressed: () {
                toggleRulerMode(ref.read);
                // Close the drawer so the map is tappable for point A/B.
                Navigator.of(context).pop();
              },
              child: Text(
                ref.watch(rulerModeProvider)
                    ? 'Stop measuring'
                    : 'Measure distance',
              ),
            ),
          ),
          const SizedBox(height: 8),
          Semantics(
            label: 'Settings',
            button: true,
            child: OutlinedButton(
              key: const Key('drawer-settings'),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(double.infinity, 48),
              ),
              onPressed: () => _push<void>(
                context,
                (_) => const SettingsScreen(),
              ),
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.settings_outlined, size: 18),
                  SizedBox(width: 8),
                  Text('Settings'),
                ],
              ),
            ),
          ),
          if (active != null) ...[
            const SizedBox(height: 16),
            Text(
              'Trip actions',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            Text(
              active.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            const SizedBox(height: 4),
            Wrap(
              spacing: 4,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Semantics(
                  label: 'Share trip ${active.name}',
                  button: true,
                  child: IconButton(
                    icon: const Icon(Icons.share_outlined),
                    tooltip: 'Share trip',
                    constraints: const BoxConstraints(
                      minWidth: 48,
                      minHeight: 48,
                    ),
                    onPressed: () => showTripShareSheet(context, active),
                  ),
                ),
                Semantics(
                  label: 'Share my location',
                  button: true,
                  child: IconButton(
                    icon: const Icon(Icons.share_location),
                    tooltip: 'Share my location',
                    constraints: const BoxConstraints(
                      minWidth: 48,
                      minHeight: 48,
                    ),
                    onPressed: () => _shareMyLocation(context, ref, active),
                  ),
                ),
                Semantics(
                  label: savedIds.contains(active.id)
                      ? 'Unsave trip'
                      : 'Save trip',
                  button: true,
                  child: IconButton(
                    icon: Icon(
                      savedIds.contains(active.id)
                          ? Icons.bookmark
                          : Icons.bookmark_border,
                    ),
                    tooltip: savedIds.contains(active.id)
                        ? 'Unsave trip'
                        : 'Save trip',
                    constraints: const BoxConstraints(
                      minWidth: 48,
                      minHeight: 48,
                    ),
                    onPressed: () => toggleSavedTrip(ref, active.id),
                  ),
                ),
                if (activeIsMember) ...[
                  Semantics(
                    label: 'Leave trip',
                    button: true,
                    child: TextButton(
                      style: TextButton.styleFrom(
                        minimumSize: const Size(48, 48),
                      ),
                      onPressed: () => _leave(
                        context,
                        ref,
                        active.id,
                        uid,
                      ),
                      child: const Text('Leave trip'),
                    ),
                  ),
                  Semantics(
                    label: 'Privacy pause',
                    toggled: sharingPaused,
                    container: true,
                    excludeSemantics: true,
                    onTap: () => _toggleSharingPause(ref, active.id),
                    child: FilterChip(
                      label: Text(
                        sharingPaused ? 'Sharing paused' : 'Privacy pause',
                      ),
                      selected: sharingPaused,
                      onSelected: (_) => _toggleSharingPause(ref, active.id),
                    ),
                  ),
                ],
              ],
            ),
          ],
          const SizedBox(height: 16),
          Text(
            'Recent trips',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          if (tripsAsync.hasError)
            Row(
              children: [
                const Expanded(
                  child: Text("Couldn't load trips"),
                ),
                OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(48, 48),
                  ),
                  onPressed: () => ref.invalidate(watchTripsProvider),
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
      ),
    );
  }
}
