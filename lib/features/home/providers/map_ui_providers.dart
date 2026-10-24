import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:navora/features/home/map/map_tiles.dart';
import 'package:navora/features/home/places/category_taxonomy.dart';
import 'package:navora/features/home/places/geocode_repository.dart';
import 'package:navora/features/home/places/place_poi.dart';
import 'package:navora/features/home/places/viewport.dart';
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
/// Written by the tracking pipeline (GPS course when moving, fused compass
/// heading when stationary — sensor parity 2026-10-24), consumed by
/// [ConvoyMap].
final myHeadingDegProvider = StateProvider<double?>((ref) => null);

/// Latest GPS-reported altitude in metres (WGS84 ellipsoid, as Android
/// reports it), or null before the first fix with a usable altitude.
/// Written by the tracking pipeline; the barometer controller uses it as the
/// absolute baseline for pressure-derived relative altitude (no fabricated
/// altitude when GPS has none).
final myGpsAltitudeMProvider = StateProvider<double?>((ref) => null);

/// Nearby OSM places for the current viewport. Refreshed on map idle
/// (zoom-gated, debounced, distance-gated by [ConvoyMap]); empty when
/// nothing fetched yet or the fetch failed.
final nearbyPoisProvider =
    StateProvider<List<PlacePoi>>((ref) => const []);

/// Visible map camera centre + zoom (W1-2 viewport bias).
///
/// Written by [ConvoyMap] on camera idle — it READS camera state, it never
/// starts a position listener (audit §6.13). Read by [MapsSearchBar] so
/// Photon/Nominatim bias to the visible map and by the category query for
/// its client-side viewport filter.
final mapViewportProvider = StateProvider<MapViewport?>((ref) => null);

/// Search bias for geocoding: visible camera centre first, then the last GPS
/// fix, then the default Pune centre. Pure (testable).
LatLng searchBias({MapViewport? viewport, LatLng? me}) =>
    viewport?.center ??
    me ??
    const LatLng(defaultMapCenterLat, defaultMapCenterLng);

/// Records the visible camera as the search viewport (camera-idle seam).
///
/// A null [center] (camera never moved) keeps the previous viewport.
void recordCameraViewport(
  WidgetRef ref, {
  required LatLng? center,
  required double zoom,
}) {
  if (center == null) return;
  ref.read(mapViewportProvider.notifier).state =
      MapViewport(center: center, zoom: zoom);
}

/// Category group selected from the map assist chips; null = no filter
/// (normal nearby POIs). [ConvoyMap] re-queries the viewport when this
/// changes.
final poiCategoryFilterProvider = StateProvider<CategoryGroup?>((ref) => null);

/// Authored OSM category taxonomy. Never throws: a missing/corrupt asset
/// yields [CategoryTaxonomy.empty] so the category chips simply hide.
final categoryTaxonomyProvider = FutureProvider<CategoryTaxonomy>((ref) async {
  try {
    return await CategoryTaxonomy.load();
  } catch (_) {
    return CategoryTaxonomy.empty;
  }
});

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

/// Voice guidance mute flag. Toggled by the drive control stack and the nav
/// banner; the voice guidance host (W1-4) honours it: muting flushes active
/// speech and drops new prompts, unmuting resumes at the next threshold.
/// Defaults to unmuted.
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
    // A stored value is authoritative: unknown ids fall back to liberty
    // (standard) instead of silently keeping whatever was in memory.
    if (name != null) {
      ref.read(mapStyleProvider.notifier).state = mapStyleForId(name);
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

// ---------------------------------------------------------------------------
// W3 micro-wins: ruler/measure mode (OM Ruler parity) and last-viewport
// persistence (MAP-007). Both are provider + prefs state only: no position
// listener, no route/follow camera writes (audit §6.13).
// ---------------------------------------------------------------------------

/// Reads providers from either a WidgetRef or a ProviderContainer.
typedef MapUiReader = T Function<T>(ProviderListenable<T>);

/// Measure/ruler mode. Off by default; enabled from the trip drawer.
final rulerModeProvider = StateProvider<bool>((ref) => false);

/// Tapped ruler points: 0 = idle, 1 = point A set, 2 = A+B measured.
final rulerPointsProvider = StateProvider<List<LatLng>>((ref) => const []);

/// Enables/disables ruler mode. Disabling always clears the points.
void setRulerMode(MapUiReader read, bool enabled) {
  read(rulerModeProvider.notifier).state = enabled;
  if (!enabled) read(rulerPointsProvider.notifier).state = const [];
}

/// Drawer entry toggle.
void toggleRulerMode(MapUiReader read) =>
    setRulerMode(read, !read(rulerModeProvider));

/// A map tap in ruler mode: sets A, then B, then restarts a new A.
/// Taps outside ruler mode are ignored (no accidental measurements).
void rulerMapTap(MapUiReader read, LatLng at) {
  if (!read(rulerModeProvider)) return;
  final points = read(rulerPointsProvider);
  read(rulerPointsProvider.notifier).state =
      points.length >= 2 ? <LatLng>[at] : <LatLng>[...points, at];
}

/// Clears the measured points but keeps ruler mode on (Clear action).
void clearRuler(MapUiReader read) {
  read(rulerPointsProvider.notifier).state = const [];
}

/// Prefs key for the last camera viewport (MAP-007).
const lastViewportPrefsKey = 'navora_last_viewport';

/// Zoom range restored from prefs (MapLibre camera bounds).
const double minPersistedZoom = 3;
const double maxPersistedZoom = 20;

/// Debounce between a camera-idle event and the prefs write, so a fling only
/// persists once the camera settles.
const Duration viewportSaveDebounce = Duration(milliseconds: 600);

/// Last restored viewport, null until [loadLastViewport] finds a valid value.
/// [ConvoyMap] uses it for the initial camera and restores it once, never
/// fighting guidance or follow-me.
final lastViewportProvider = StateProvider<MapViewport?>((ref) => null);

/// Encodes a viewport for prefs.
String encodeLastViewport(MapViewport viewport) {
  return jsonEncode({
    'lat': viewport.center.latitude,
    'lng': viewport.center.longitude,
    'zoom': viewport.zoom,
  });
}

/// Decodes a persisted viewport.
///
/// Corrupt JSON, wrong types, non-finite numbers or out-of-range coordinates
/// return null (callers keep the hardcoded defaults); zoom is clamped to the
/// usable camera range instead of trusting a stale/hostile value.
MapViewport? decodeLastViewport(String? raw) {
  if (raw == null || raw.isEmpty) return null;
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, dynamic>) return null;
    final lat = (decoded['lat'] as num?)?.toDouble();
    final lng = (decoded['lng'] as num?)?.toDouble();
    final zoom = (decoded['zoom'] as num?)?.toDouble();
    if (lat == null || lng == null || zoom == null) return null;
    if (!lat.isFinite || !lng.isFinite || !zoom.isFinite) return null;
    if (lat < -85 || lat > 85 || lng < -180 || lng > 180) return null;
    return MapViewport(
      center: LatLng(lat, lng),
      zoom: zoom.clamp(minPersistedZoom, maxPersistedZoom),
    );
  } catch (_) {
    return null;
  }
}

/// Persists [viewport] to prefs. Silent on failure (offline/corrupt storage
/// must never break a camera move).
Future<void> saveLastViewport(MapViewport viewport) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(lastViewportPrefsKey, encodeLastViewport(viewport));
  } catch (_) {
    // Persist failed: the map keeps working, next idle retries.
  }
}

/// Hydrates the last viewport from prefs at startup. Missing/corrupt values
/// keep the hardcoded defaults; never throws.
Future<void> loadLastViewport(WidgetRef ref) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final restored = decodeLastViewport(prefs.getString(lastViewportPrefsKey));
    if (restored == null) return;
    ref.read(lastViewportProvider.notifier).state = restored;
    // Same value biases search/category queries (W1-2 seam).
    ref.read(mapViewportProvider.notifier).state = restored;
  } catch (_) {
    // Offline/corrupt prefs: defaults stay, never throw.
  }
}

/// Debounced camera-idle persistence; one Timer, cancelled on dispose.
class LastViewportSaver {
  Timer? _timer;
  MapViewport? _pending;

  /// True while a debounced write is scheduled (test seam).
  bool get hasPending => _timer?.isActive ?? false;

  void save(MapViewport viewport) {
    _pending = viewport;
    _timer?.cancel();
    _timer = Timer(viewportSaveDebounce, () {
      final pending = _pending;
      _pending = null;
      if (pending != null) unawaited(saveLastViewport(pending));
    });
  }

  void dispose() {
    _timer?.cancel();
    _timer = null;
    _pending = null;
  }
}

/// Debounced saver instance (one per container).
final lastViewportSaverProvider = Provider<LastViewportSaver>((ref) {
  final saver = LastViewportSaver();
  ref.onDispose(saver.dispose);
  return saver;
});

