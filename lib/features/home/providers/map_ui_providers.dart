import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:navora/features/home/map/map_tiles.dart';
import 'package:navora/features/home/places/geocode_repository.dart';
import 'package:navora/features/home/places/place_poi.dart';
import 'package:navora/shared/models/trip.dart';

/// Camera follow behavior for the maps-home view.
enum FollowMode { none, me, convoy }

/// Bottom-nav index. 0 = Explore (maps-home).
final navIndexProvider = StateProvider<int>((ref) => 0);

/// Current place/member search query.
final searchQueryProvider = StateProvider<String>((ref) => '');

/// Currently selected trip id, null when nothing selected.
final selectedTripIdProvider = StateProvider<String?>((ref) => null);

/// Camera follow mode for the map view.
final mapFollowModeProvider = StateProvider<FollowMode>(
  (ref) => FollowMode.none,
);

/// Last known real GPS fix. Null until My Location succeeds once.
/// Written by [MapFabs], consumed by [ConvoyMap] for follow-me + blue dot.
final myPositionProvider = StateProvider<LatLng?>((ref) => null);

/// GPS accuracy of [myPositionProvider] in meters. Null when unknown.
/// Sizes the blue-dot accuracy circle (clamped at render).
final myAccuracyMProvider = StateProvider<double?>((ref) => null);

/// Travel bearing of [myPositionProvider] in degrees (0-360).
/// Null when unknown or stationary — the heading wedge hides.
/// Written by [MapFabs], consumed by [ConvoyMap].
final myHeadingDegProvider = StateProvider<double?>((ref) => null);

/// Nearby OSM places for the current viewport. Refreshed on map idle
/// (zoom-gated, debounced, distance-gated by [ConvoyMap]); empty when
/// nothing fetched yet or the fetch failed.
final nearbyPoisProvider =
    StateProvider<List<PlacePoi>>((ref) => const []);

/// Live Nominatim suggestions for the search field. Written debounced by
/// [MapsSearchBar]; cleared on select or empty query.
final searchResultsProvider =
    StateProvider<List<PlaceSearchResult>>((ref) => const []);

/// In-flight search flag for the suggestion dropdown spinner.
final searchingProvider = StateProvider<bool>((ref) => false);

/// Accepted search result. [ConvoyMap] flies to it and pins it.
final searchFocusProvider =
    StateProvider<PlaceSearchResult?>((ref) => null);

/// Active base-map style. [ConvoyMap] switches MapLibre style on change.
final mapStyleProvider = StateProvider<MapStyle>((ref) => MapStyle.standard);

/// Renders the native MapLibre view when true.
///
/// Tests override this to false: platform views cannot pump in `flutter
/// test`, so [ConvoyMap] shows a placeholder pin with identical semantics
/// instead. Production always leaves this true.
final mapNativeProvider = StateProvider<bool>((ref) => true);

/// GPS ground speed in m/s. Null when unknown or stationary.
///
/// Written by [MapFabs] from the geolocator fix; consumed by the drive
/// camera for zoom-by-speed. Displayed by the speed badge (Task 6).
final mySpeedMpsProvider = StateProvider<double?>((ref) => null);

/// Voice guidance mute flag. Toggled by the drive control stack; the
/// (future) voice engine reads it. Defaults to unmuted.
final mapMutedProvider = StateProvider<bool>((ref) => false);

/// Compass-reset nonce. Incremented by the drive control stack; [ConvoyMap]
/// listens and animates bearing back to north without leaving follow mode.
final compassResetNonceProvider = StateProvider<int>((ref) => 0);

/// Prefs key for the base-map style (style name string).
const mapStyleKey = 'navora_map_style';

/// Loads the saved style from prefs into [mapStyleProvider]. Unknown or
/// missing values fall back to [MapStyle.standard]. Silent on failure.
Future<void> loadMapStyle(WidgetRef ref) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final name = prefs.getString(mapStyleKey);
    final style = MapStyle.values.asNameMap()[name];
    if (style != null) {
      ref.read(mapStyleProvider.notifier).state = style;
    }
  } catch (_) {
    // Offline/corrupt prefs: keep the default, never throw.
  }
}

/// Persists [style] to prefs. Silent on failure.
Future<void> saveMapStyle(WidgetRef ref, MapStyle style) async {
  ref.read(mapStyleProvider.notifier).state = style;
  try {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(mapStyleKey, style.name);
  } catch (_) {
    // Persist failed: in-memory state still updated, never throw.
  }
}

/// Default map center (Wagholi, Pune) — shared fallback for map + sheet.
const defaultMapCenterLat = 18.6545;
const defaultMapCenterLng = 73.9412;
const defaultMapZoom = 14.0;

/// Prefs key for the locally saved trip ids (string list).
const savedTripIdsKey = 'tripmesh_saved_ids';

/// Ids of trips the user saved, oldest save first (list order = save time,
/// so the saved-trips screen can order by it). Hydrated once from prefs in
/// [MapShell.initState]; failures fall back to in-memory only, never throw.
final savedTripIdsProvider = StateProvider<List<String>>((ref) => <String>[]);

/// Exact system-share text for [trip].
String shareTextFor(Trip trip) =>
    'Join my Navora trip "${trip.name}" with code ${trip.joinCode}:\n'
    'navora://join/${trip.joinCode}';

/// Loads saved ids from prefs into [savedTripIdsProvider]. Silent on failure.
Future<void> loadSavedTripIds(WidgetRef ref) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final ids = prefs.getStringList(savedTripIdsKey);
    if (ids != null) {
      // Preserve persisted save order (millisecond ordering across restarts
      // is not stored; insertion order is the honest equivalent).
      ref.read(savedTripIdsProvider.notifier).state = ids;
    }
  } catch (_) {
    // Offline/corrupt prefs: stay in-memory only, never throw.
  }
}

/// Toggles [id] in [savedTripIdsProvider] and persists. Silent on failure.
Future<void> toggleSavedTrip(WidgetRef ref, String id) async {
  // List, not Set: append order carries the save time so
  // [SavedTripsScreen] can order by it. (Lists persisted before W0-4 were
  // alphabetical; they still load, and re-saving appends in save order.)
  final current = List<String>.from(ref.read(savedTripIdsProvider));
  if (!current.remove(id)) current.add(id);
  ref.read(savedTripIdsProvider.notifier).state = current;
  try {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(savedTripIdsKey, current);
  } catch (_) {
    // Persist failed: in-memory state still updated, never throw.
  }
}

/// Active trip id: explicit selection wins, else the most-recent trip.
/// `trips` arrive in insertion order (oldest first), so "last" is newest.
/// Null when [trips] is empty and nothing is selected.
String? activeTripId(List<Trip> trips, String? selected) {
  if (selected != null) return selected;
  return trips.isEmpty ? null : trips.last.id;
}

/// Case-insensitive trip filter for search: matches name/origin/destination.
/// Empty/blank query returns all trips.
List<Trip> filterTripsByQuery(List<Trip> trips, String query) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return trips;
  return trips
      .where(
        (t) =>
            t.name.toLowerCase().contains(q) ||
            t.origin.toLowerCase().contains(q) ||
            t.destination.toLowerCase().contains(q),
      )
      .toList();
}

/// Traffic-overlay flag for the nav ops menu. Pure state only: OSRM
/// exposes no congestion data, so nothing here may paint fake traffic
/// colors on the route (Global Constraint). ON shows a
/// `Traffic overlay coming soon` SnackBar.
final showTrafficProvider = StateProvider<bool>((ref) => false);

/// Driving-avatar choice for the own-position chevron.
enum DrivingAvatar { arrow, car }

/// Active driving avatar. `car` swaps the blue nav arrow for a red-car
/// runtime image in [ConvoyMap] (tint/larger via the runtime-image path;
/// full 3D models out of scope). Defaults to the Maps arrow.
final drivingAvatarProvider =
    StateProvider<DrivingAvatar>((ref) => DrivingAvatar.arrow);

/// Focus-request nonce for the search field. The nav ops `Search along
/// route` row increments this; [MapsSearchBar] listens and pulls focus.
/// A nonce (not a bool) so repeat taps re-fire while already focused.
final searchFieldFocusNonceProvider = StateProvider<int>((ref) => 0);
