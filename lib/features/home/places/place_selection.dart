import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:latlong2/latlong.dart';
import 'package:navora/features/bookmarks/providers/bookmark_providers.dart';
import 'package:navora/features/home/places/nominatim_lookup.dart';
import 'package:navora/features/home/places/place_details.dart';
import 'package:navora/features/home/places/place_poi.dart';
import 'package:navora/features/home/providers/map_ui_providers.dart';

/// Lookup seam (Nominatim in production; fakes in tests).
final placeLookupProvider = Provider<PlaceLookup>((ref) {
  final lookup = NominatimLookup();
  ref.onDispose(lookup.dispose);
  return lookup;
});

/// Place whose details sheet is open (POI tap or dropped pin). Null = closed.
final selectedPlaceProvider = StateProvider<PlacePoi?>((ref) => null);

/// Long-press dropped pin rendered on the map. Null = no dropped pin.
final droppedPinProvider = StateProvider<PlacePoi?>((ref) => null);

/// Serialises the "Save" action into W1-3's bookmark store.
///
/// A place saved while a trip is selected carries that trip id, so it lands in
/// the trip-scoped favorites tab (Navora's convoy differentiator) as well as
/// the global All list. The store persists best-effort: a write failure keeps
/// the in-memory bookmark and reports telemetry, never an exception to the UI.
/// Returns null only when the place itself is unusable (empty name/coords), so
/// the sheet can still answer honestly.
final bookmarkSaverProvider =
    Provider<Future<void> Function(PlacePoi)?>((ref) {
  return (PlacePoi poi) async {
    // Wait for the store's first load so a save cannot land before the
    // initial snapshot and be overwritten by it (async-notifier race).
    try {
      await ref.read(bookmarksProvider.future);
    } catch (_) {
      // Load failure already degrades to an empty state; save anyway.
    }
    final saved = await ref
        .read(bookmarksProvider.notifier)
        .savePlaceBookmark(
          name: poi.name,
          lat: poi.lat,
          lng: poi.lng,
          osmType: poi.osmType,
          osmId: poi.osmId,
          tripId: ref.read(selectedTripIdProvider),
        );
    if (saved == null) {
      throw StateError('place could not be saved');
    }
  };
});

/// OSM details for the open place.
///
/// autoDispose + read only by the sheet = on-demand per tap (never per pin).
/// Non-element pins (dropped pins) resolve to null without any lookup.
final placeDetailsProvider =
    FutureProvider.autoDispose.family<PlaceDetails?, PlacePoi>((ref, poi) async {
  if (!poi.hasOsmElement) return null;
  return ref.read(placeLookupProvider).fetchPlaceDetails(poi);
});

/// Resolves the POI behind a tapped symbol action, using the stable per-sync
/// key index (`poi-<n>` ⇒ PlacePoi). Non-POI actions return null.
PlacePoi? poiForTapAction(
  Map<String, String> action,
  Map<String, PlacePoi> byKey,
) {
  if (action['kind'] != 'poi') return null;
  final key = action['key'];
  if (key == null) return null;
  return byKey[key];
}

/// Opens the place sheet for [poi] (POI tap / search-equivalent action).
void showPlaceForPoi(WidgetRef ref, PlacePoi poi) {
  ref.read(selectedPlaceProvider.notifier).state = poi;
}

/// Closes the place sheet and clears any dropped pin (never leaks a marker).
void closePlaceDetails(WidgetRef ref) {
  ref.read(selectedPlaceProvider.notifier).state = null;
  ref.read(droppedPinProvider.notifier).state = null;
}

/// Closes the place sheet when the user pans the map away from the place.
void closePlaceSheetOnMapPan(WidgetRef ref) => closePlaceDetails(ref);

/// Drops a pin at [at], opens the sheet immediately, then upgrades the label
/// with a reverse-geocoded address when the free Nominatim call succeeds.
///
/// Offline/failure keeps the honest `Dropped pin` title (address stays null).
Future<void> dropPinAt(
  WidgetRef ref,
  LatLng at, {
  PlaceLookup? lookup,
}) async {
  final point = PlacePoi.droppedPin(lat: at.latitude, lng: at.longitude);
  ref.read(droppedPinProvider.notifier).state = point;
  ref.read(selectedPlaceProvider.notifier).state = point;

  final PlaceLookup effectiveLookup = lookup ?? ref.read(placeLookupProvider);
  String? label;
  try {
    label = await effectiveLookup.reverseLabel(at.latitude, at.longitude);
  } catch (_) {
    label = null;
  }
  final trimmed = label?.trim();
  if (trimmed == null || trimmed.isEmpty) return; // Honest fallback label.
  // The sheet may have been closed (or re-pointed) while the lookup ran.
  if (ref.read(droppedPinProvider) != point) return;
  final resolved = PlacePoi.droppedPin(
    lat: at.latitude,
    lng: at.longitude,
    label: trimmed,
  );
  ref.read(droppedPinProvider.notifier).state = resolved;
  if (ref.read(selectedPlaceProvider) == point) {
    ref.read(selectedPlaceProvider.notifier).state = resolved;
  }
}
