import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:latlong2/latlong.dart';
import 'package:maplibre_gl/maplibre_gl.dart' as ml;
import 'package:navora/features/home/map/camera_fit.dart';
import 'package:navora/features/home/map/map_tiles.dart';
import 'package:navora/features/home/map/my_location_indicator.dart';
import 'package:navora/features/sensors/sensor_models.dart';
import 'package:navora/features/sensors/sensor_providers.dart';
import 'package:navora/features/home/places/category_taxonomy.dart';
import 'package:navora/features/home/places/geocode_repository.dart';
import 'package:navora/features/home/places/place_poi.dart';
import 'package:navora/features/home/places/photon_repository.dart';
import 'package:navora/features/home/places/places_repository.dart';
import 'package:navora/features/home/places/place_selection.dart';
import 'package:navora/features/home/places/poi_icons.dart';
import 'package:navora/features/home/places/viewport.dart';
import 'package:navora/features/bookmarks/providers/bookmark_providers.dart';
import 'package:navora/features/bookmarks/ui/bookmark_edit_sheet.dart';
import 'package:navora/features/home/providers/map_ui_providers.dart';
import 'package:navora/features/home/widgets/place_details_sheet.dart';
import 'package:navora/features/home/tracking/location_permission.dart';
import 'package:navora/features/navigation/drive_camera.dart';
import 'package:navora/features/navigation/route_models.dart';
import 'package:navora/features/navigation/ruler.dart';
import 'package:navora/features/navigation/route_providers.dart';
import 'package:navora/features/tracks/providers/track_providers.dart';
import 'package:navora/features/trips/data/demo_bhosari_route.dart';
import 'package:navora/features/trips/data/demo_convoy_repository.dart';
import 'package:navora/features/trips/providers/trip_providers.dart';
import 'package:navora/shared/models/live_position.dart';
import 'package:navora/shared/models/member.dart';
import 'package:navora/shared/models/trip.dart';

/// Shared convoy map center (Wagholi, Pune).
const convoyMapCenter = LatLng(defaultMapCenterLat, defaultMapCenterLng);

/// Deterministic mock position for member [uid] at join [index]:
/// base center + `index * 0.002` on lat/lng.
LatLng memberOffset(String uid, int index) => LatLng(
      defaultMapCenterLat + index * 0.002,
      defaultMapCenterLng + index * 0.002,
    );

/// Drive-mode tilt in degrees (MapLibre pitch).
const double _driveTilt = 60.0;

/// Side gutter kept clear when framing a loaded route.
const double _fitSideInset = 24;

/// Top chrome kept clear when framing a route in explore mode: search bar +
/// assist chips.
const double _fitExploreTopInset = 120;

/// Top chrome kept clear when framing a route while guiding: the taller
/// maneuver banner.
const double _fitNavTopInset = 160;

/// Sheet peek fractions mirroring [TripVibeSheet]'s `initialChildSize`
/// (0.22 explore, 0.32 while navigating) — the framed route must stay above
/// the sheet.
const double _exploreSheetPeekFraction = 0.22;
const double _navSheetPeekFraction = 0.32;

/// Last route-frame request (W0-1): the bounds the camera framed plus the
/// exact polyline they came from.
///
/// Written by [ConvoyMap] once per route signature — never per position tick
/// (audit §6.7). Production also animates the native camera from it; in
/// widget tests (placeholder canvas, no MapLibre view) this provider is the
/// observable seam proving the frame request happened with all route points.
final routeFitProvider = StateProvider<RouteFit?>((ref) => null);

ml.LatLng _mlLatLng(LatLng p) => ml.LatLng(p.latitude, p.longitude);

LatLng _toLatLng(ml.LatLng p) => LatLng(p.latitude, p.longitude);

/// Caption under a rider pin: name + remaining distance.
String memberCaption(String name, double? remainingM) {
  if (remainingM == null) return name;
  return '$name\n${(remainingM / 1000).toStringAsFixed(1)} km left';
}

/// Pin color per rider (stable, distinct from route blue + dest red).
String memberColor(String uid, {required bool stale}) {
  if (stale) return '#9AA0A6';
  switch (uid) {
    case 'abhi':
      return '#0F9D58';
    case 'bapu':
      return '#F29900';
    default:
      return '#0097A7';
  }
}

/// Route index from an on-map pill tap action, or -1 when the action is
/// not a route pill or the index is out of range.
///
/// Pure: keeps [_ConvoyMapState._onSymbolTapped] honest without a map.
int routePillTapIndex(Map<String, String> action, int routeCount) {
  if (action['kind'] != 'route') return -1;
  final i = int.tryParse(action['index'] ?? '');
  if (i == null || i < 0 || i >= routeCount) return -1;
  return i;
}

/// Whether the blue my-location dot (+ accuracy halo) shows.
///
/// Pure: Google Maps hides the dot while guiding — only the navigation
/// arrow remains. The dot returns when guidance stops.
bool showMyLocationDot({required bool navigating}) => !navigating;

/// Navigation arrow size (MapLibre `iconSize`, relative to the 96px
/// runtime image — ~82px guiding, ~48px on-dot).
///
/// Pure: the lone guiding arrow reads bigger than the on-dot triangle.
double navArrowSize({required bool navigating}) =>
    navigating ? 0.85 : 0.5;

/// Name of the runtime-generated nav arrow image (see [navArrowPng]).
const navArrowImageName = 'navora-arrow';

/// Renders a Google-style navigation arrow PNG: Maps-blue triangle with
/// a white border on transparency, pointing up (rotation applied by the
/// symbol's `iconRotate`).
///
/// Pure pixels (no map I/O): returns PNG bytes, `size`×`size`. The style
/// sprite's `triangle` is not tintable, so the arrow is baked at runtime
/// and installed via `addImage` (re-added after every style load).
Future<Uint8List> navArrowPng({int size = 96}) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  const blue = ui.Color(0xFF4285F4);
  const white = ui.Color(0xFFFFFFFF);
  final w = size.toDouble();
  // Up-pointing triangle with a notched base (Maps chevron feel).
  final path = ui.Path()
    ..moveTo(w * 0.5, w * 0.06)
    ..lineTo(w * 0.90, w * 0.88)
    ..lineTo(w * 0.5, w * 0.70)
    ..lineTo(w * 0.10, w * 0.88)
    ..close();
  canvas.drawPath(
    path,
    ui.Paint()
      ..color = white
      ..style = ui.PaintingStyle.stroke
      ..strokeWidth = w * 0.07
      ..strokeJoin = ui.StrokeJoin.round,
  );
  canvas.drawPath(path, ui.Paint()..color = blue);
  final image = await recorder.endRecording().toImage(size, size);
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return bytes!.buffer.asUint8List();
}

/// Name of the runtime-generated driving-avatar car image (see [navCarPng]).
const navCarImageName = 'navora-car';

/// Renders a red-car dot PNG: white-ringed red disc with a top-view car
/// silhouette, pointing up (rotation applied by the symbol's `iconRotate`).
///
/// Same runtime-image path as [navArrowPng] (the style sprite has no car
/// glyph): installed via `addImage`, re-added after every style load.
/// Pure pixels (no map I/O): returns PNG bytes, `size`×`size`.
Future<Uint8List> navCarPng({int size = 96}) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  const red = ui.Color(0xFFE53935);
  const white = ui.Color(0xFFFFFFFF);
  const dark = ui.Color(0xFFB71C1C);
  final w = size.toDouble();
  final c = ui.Offset(w / 2, w / 2);
  // White-ringed red disc.
  canvas.drawCircle(c, w * 0.46, ui.Paint()..color = white);
  canvas.drawCircle(c, w * 0.40, ui.Paint()..color = red);
  // Top-view car body in white.
  canvas.drawRRect(
    ui.RRect.fromRectAndRadius(
      ui.Rect.fromCenter(center: c, width: w * 0.30, height: w * 0.52),
      ui.Radius.circular(w * 0.08),
    ),
    ui.Paint()..color = white,
  );
  // Cabin cutout in red.
  canvas.drawRRect(
    ui.RRect.fromRectAndRadius(
      ui.Rect.fromCenter(
        center: c.translate(0, -w * 0.04),
        width: w * 0.22,
        height: w * 0.22,
      ),
      ui.Radius.circular(w * 0.05),
    ),
    ui.Paint()..color = red,
  );
  // Wheels: four dark nubs on the body flanks.
  final wheelPaint = ui.Paint()..color = dark;
  for (final dx in [-1.0, 1.0]) {
    for (final dy in [-1.0, 1.0]) {
      canvas.drawRect(
        ui.Rect.fromCenter(
          center: c.translate(dx * w * 0.17, dy * w * 0.17),
          width: w * 0.07,
          height: w * 0.12,
        ),
        wheelPaint,
      );
    }
  }
  final image = await recorder.endRecording().toImage(size, size);
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return bytes!.buffer.asUint8List();
}

/// Runtime image name for the own-position chevron under [avatar].
///
/// Pure: falls back to the style sprite's `triangle` when the runtime
/// image for the active avatar is not installed yet.
String navAvatarImage({
  required DrivingAvatar avatar,
  required bool carAdded,
  required bool arrowAdded,
}) {
  if (avatar == DrivingAvatar.car) {
    return carAdded ? navCarImageName : 'triangle';
  }
  return arrowAdded ? navArrowImageName : 'triangle';
}

/// Chevron size for [avatar]: the car reads larger than the guiding
/// arrow; the arrow follows [navArrowSize].
double navAvatarSize({
  required bool navigating,
  required DrivingAvatar avatar,
}) =>
    avatar == DrivingAvatar.car ? 1.0 : navArrowSize(navigating: navigating);

/// OSM convoy map canvas on MapLibre vector tiles (OpenFreeMap, keyless).
///
/// Same provider contract as before: consumes [mapFollowModeProvider]
/// (write path: [MapFabs]), [myPositionProvider] for follow-me + chevron,
/// trip/member providers for pins, [nearbyPoisProvider] for place pins.
/// While guiding + following, the camera rides the fix course-up at
/// tilt 60 with the chevron at the lower third (see [drive_camera.dart]).
/// A manual pan breaks follow (camera-move heuristic below); the recenter
/// FAB restores `FollowMode.me`. Markers are MapLibre symbols/circles;
/// taps route through [_tapActions] by symbol id.
class ConvoyMap extends ConsumerStatefulWidget {
  const ConvoyMap({super.key});

  @override
  ConsumerState<ConvoyMap> createState() => _ConvoyMapState();
}

class _ConvoyMapState extends ConsumerState<ConvoyMap> {
  ml.MapLibreMapController? _ml;
  final _places = PlacesRepository();
  static const _distance = Distance();

  /// Style-load watchdog: without `onStyleLoaded` in 12s the retry card
  /// shows; retry re-sets the style (never a blank map).
  Timer? _styleTimer;
  bool _styleLoaded = false;
  bool _styleFailed = false;
  final int _styleKey = 0;

  /// Annotation handles by stable key (`dest`, `m-<uid>`, `me-bg`,
  /// `me-arrow`, `me-acc`, `poi-<i>`, `search`).
  final Map<String, ml.Symbol> _syms = {};
  final Map<String, ml.Circle> _circles = {};
  final Map<String, Map<String, String>> _tapActions = {};

  /// Route line handles. Rebuilt only when the route signature changes
  /// ([_linesKey]) — never per frame.
  final List<ml.Line> _altLines = [];

  /// Whether the runtime nav-arrow image is installed in the live style
  /// (images die with style resets — re-added per style load).
  bool _arrowImageAdded = false;

  /// Whether the runtime car-avatar image is installed (same lifecycle).
  bool _carImageAdded = false;

  /// Translucent beam fills (outer + core). Fills, not symbol images: MapLibre
  /// symbols are collision-tested and the beam was hidden by the destination
  /// pin at the same fix; a fill has no collision and always renders.
  /// Handles are dropped on every style switch (fill layers die with the style).
  ml.Fill? _beamFillOuter;
  ml.Fill? _beamFillInner;
  String _beamKey = '';

  /// Sensor-rate visual heading for the blue-dot beam/arrow. Distinct from
  /// [_smooth] (the slower camera heading used while guiding): the beam must
  /// rotate as fast as the compass sample, not as fast as GPS fixes arrive.
  double _visualHeading = 0;
  bool _hasVisualHeading = false;

  /// Native line id → route index (alternates, casing, and main line all
  /// map to their route) for tap-to-select via `onLineTapped`.
  final Map<String, int> _lineRoutes = {};
  String _linesKey = '';

  /// W2-1 track overlay line: ONE native line for the whole recorded track
  /// (never per-point annotations), replaced in place when its signature
  /// changes. Handles are invalidated on style resets (audit §6.6/§6.7).
  ml.Line? _trackLine;
  String _trackKey = '';

  /// W3 ruler: ONE measurement line + A/B pins + distance label, reconciled
  /// with the same stable-key lifecycle as every other annotation.
  ml.Line? _rulerLine;
  String _rulerKey = '';

  /// Whether the persisted viewport was already applied to the camera
  /// (one-shot; never fights guidance or follow-me).
  bool _restoredViewportApplied = false;

  /// Route signature of the last camera frame (see [_maybeFrameRoute]).
  String _fitKey = '';
  bool _esriAdded = false;

  /// Last logged sync signature (change-only evidence logging).
  String _lastSyncSig = '';

  /// Last logged beam decision (debug-only evidence, change-on-only).
  String _lastBeamSig = '';

  /// Smoothed camera heading + last sent target (throttle state).
  double _smooth = 0;
  LatLng? _lastSentTarget;
  double _lastSentHeading = 0;

  /// True while a programmatic `animateCamera` is in flight; camera moves
  /// otherwise are the user's — those break follow.
  bool _progMove = false;

  /// Last observed camera center/zoom (for POI fetch gating).
  ml.LatLng? _camCenter;
  double _camZoom = defaultMapZoom;

  /// POI fetch gating: debounced, zoom-gated, distance-gated.
  Timer? _poiDebounce;
  LatLng? _lastPoiAt;
  double? _lastPoiZoom;

  /// Category filter id of the last POI fetch (null = default nearby query).
  String? _lastPoiGroupId;

  /// TTL cache for Photon category results (category + 3dp viewport), so
  /// re-selecting a chip for the same viewport stays within fair use.
  final _categoryCache = CategorySearchCache();

  /// Runtime POI badge images installed in the live style. Images die with
  /// style resets, so the set is cleared on a style change and the images
  /// re-added after the next style load (audit §6.6, same as the nav arrow).
  final Set<String> _poiImagesAdded = {};

  /// Stable per-sync POI index for tap handling (`poi-<n>` ⇒ [PlacePoi]).
  /// Rebuilt with the symbols; cleared on style resets.
  final Map<String, PlacePoi> _poiIndex = {};

  @override
  void dispose() {
    _poiDebounce?.cancel();
    _styleTimer?.cancel();
    super.dispose();
  }

  void _onCreated(ml.MapLibreMapController c) {
    _ml = c;
    c.onSymbolTapped.add(_onSymbolTapped);
    c.onLineTapped.add(_onLineTapped);
    _styleTimer?.cancel();
    _styleTimer = Timer(const Duration(seconds: 12), () {
      if (!mounted || _styleLoaded) return;
      setState(() => _styleFailed = true);
    });
    _applyFollow(ref.read(mapFollowModeProvider));
    final restored = ref.read(lastViewportProvider);
    if (restored != null) unawaited(_applyRestoredViewport(restored));
  }

  void _onStyleLoaded() {
    _styleTimer?.cancel();
    if (!mounted) return;
    setState(() {
      _styleLoaded = true;
      _styleFailed = false;
    });
    unawaited(_addSatelliteOverlay());
    // A style load wipes native lines: drop the track handle so the sync
    // below rebuilds it from [trackOverlayProvider] (audit §6.6).
    _trackLine = null;
    _trackKey = '';
    _rulerLine = null;
    _rulerKey = '';
    unawaited(_syncSymbols());
    final restored = ref.read(lastViewportProvider);
    if (restored != null) unawaited(_applyRestoredViewport(restored));
  }

  /// Esri World Imagery overlay for satellite style (hybrid look).
  ///
  /// No-op unless satellite is active. Runs after every style load
  /// because a style reset wipes sources. Never throws.
  Future<void> _addSatelliteOverlay() async {
    final c = _ml;
    if (c == null) return;
    if (ref.read(mapStyleProvider) != MapStyle.satellite) return;
    if (_esriAdded) return;
    try {
      // MapLibre substitutes {x}/{y}/{z} by name, so Esri's z/y/x
      // order in the template is honored as-is.
      await c.addSource(
        'esri',
        ml.RasterSourceProperties(tiles: [esriRasterTemplate]),
      );
      await c.addRasterLayer('esri', 'esri-layer', ml.RasterLayerProperties());
      _esriAdded = true;
    } catch (_) {
      // Offline / source exists: labels-only map still works.
    }
  }

  void _retryStyle() {
    final c = _ml;
    if (c == null) return;
    setState(() {
      _styleFailed = false;
      _styleLoaded = false;
    });
    unawaited(c.setStyle(mapStyleUrl(ref.read(mapStyleProvider))));
    _styleTimer?.cancel();
    _styleTimer = Timer(const Duration(seconds: 12), () {
      if (!mounted || _styleLoaded) return;
      setState(() => _styleFailed = true);
    });
  }

  Future<void> _driveTo(
    LatLng target,
    double zoom,
    double bearing,
    double tilt,
  ) async {
    final c = _ml;
    if (c == null) return;
    _progMove = true;
    try {
      await c.animateCamera(
        ml.CameraUpdate.newCameraPosition(
          ml.CameraPosition(
            target: _mlLatLng(target),
            zoom: zoom,
            bearing: bearing,
            tilt: tilt,
          ),
        ),
        duration: const Duration(milliseconds: 300),
      );
    } catch (_) {
      // Controller detached (e.g. test teardown): stay put.
    } finally {
      _progMove = false;
    }
  }

  void _applyFollow(FollowMode mode) {
    if (mode == FollowMode.none || _ml == null) return;
    final me = ref.read(myPositionProvider);
    final navigating = ref.read(navigatingProvider);
    final target =
        (mode == FollowMode.me && me != null) ? me : convoyMapCenter;
    final speed = ref.read(mySpeedMpsProvider);
    final zoom = (mode == FollowMode.me && me != null)
        ? (navigating
            ? (speed == null ? 16.0 : zoomForSpeed(speed))
            : defaultMapZoom + 1)
        : defaultMapZoom;
    final tilt = navigating ? _driveTilt : 0.0;
    unawaited(_driveTo(target, zoom, navigating ? _smooth : 0.0, tilt));
    _lastSentTarget = target;
  }

  /// Immediate jump to the current fix on entering guidance (Google Maps:
  /// Navigate disappears, camera is already on the chevron).
  void _moveToMeNow() {
    final me = ref.read(myPositionProvider);
    if (me == null) return;
    final speed = ref.read(mySpeedMpsProvider);
    unawaited(_driveTo(
      me,
      speed == null ? 16.0 : zoomForSpeed(speed),
      _smooth,
      _driveTilt,
    ));
    _lastSentTarget = me;
  }

  /// Frames the freshly loaded route once per route signature (W0-1).
  ///
  /// Called from the build post-frame hook — the same place [_syncSymbols]
  /// is scheduled — so it also covers a route that was already loaded before
  /// this widget mounted (e.g. returning to Explore). The signature guard
  /// makes it a no-op for position ticks and style switches.
  void _maybeFrameRoute() {
    if (!mounted) return;
    final routes = ref.read(routesProvider).value ?? const <TripRoute>[];
    if (routes.isEmpty) return;
    final selected =
        ref.read(selectedRouteIndexProvider).clamp(0, routes.length - 1);
    final route = routes[selected];
    if (route.points.length < 2) return;
    final key = _routeFitKey(routes, selected);
    if (key == _fitKey) return;
    _fitKey = key;

    final points = [for (final p in route.points) _mlLatLng(p)];
    final viewport = MediaQuery.sizeOf(context);
    final padding = _fitPadding(viewport);
    final bounds = fitBoundsFor(points, viewport: viewport, padding: padding);
    if (bounds == null) return;
    // Recorded even on the placeholder canvas: this is the test seam and the
    // single source for the animated camera in production.
    ref.read(routeFitProvider.notifier).state =
        RouteFit(bounds: bounds, points: points);
    unawaited(_animateToBounds(bounds, padding));
  }

  /// Identity of the currently framed route.
  ///
  /// Sample-based on purpose: hashing a 2k-vertex polyline per position tick
  /// would reintroduce the per-frame cost the audit warns about. A refetch
  /// that changes the route changes at least the count/totals/anchor points.
  String _routeFitKey(List<TripRoute> routes, int selected) {
    final route = routes[selected];
    final points = route.points;
    final first = points.first;
    final middle = points[points.length ~/ 2];
    final last = points.last;
    String at(LatLng p) =>
        '${p.latitude.toStringAsFixed(5)},${p.longitude.toStringAsFixed(5)}';
    return [
      routes.length,
      selected,
      points.length,
      route.distanceM.toStringAsFixed(1),
      route.durationS.toStringAsFixed(1),
      at(first),
      at(middle),
      at(last),
    ].join(':');
  }

  /// Padding around a framed route: side gutters, top chrome and the bottom
  /// sheet's peek (the offset replaces the old magic `384`).
  EdgeInsets _fitPadding(Size viewport) {
    final navigating = ref.read(navigatingProvider);
    final peek = navigating ? _navSheetPeekFraction : _exploreSheetPeekFraction;
    return EdgeInsets.fromLTRB(
      _fitSideInset,
      navigating ? _fitNavTopInset : _fitExploreTopInset,
      _fitSideInset,
      recenterBottomInset(peek, viewport.height),
    );
  }

  /// Animates the native camera to [bounds] with [padding] insets.
  ///
  /// No-op on the placeholder canvas (no controller). Never throws: a
  /// detached controller/offline style keeps the previous camera.
  Future<void> _animateToBounds(
    ml.LatLngBounds bounds,
    EdgeInsets padding,
  ) async {
    final c = _ml;
    if (c == null) return;
    _progMove = true;
    try {
      await c.animateCamera(
        ml.CameraUpdate.newLatLngBounds(
          bounds,
          left: padding.left,
          top: padding.top,
          right: padding.right,
          bottom: padding.bottom,
        ),
        duration: const Duration(milliseconds: 450),
      );
    } catch (_) {
      // Controller detached or style torn down: keep the current camera.
    } finally {
      _progMove = false;
    }
  }

  void _onCameraMove(ml.CameraPosition pos) {
    _camCenter = pos.target;
    _camZoom = pos.zoom;
    // Google Maps: a manual pan breaks follow so continuous tracking
    // never fights the user. Programmatic moves set [_progMove].
    if (!_progMove && ref.read(mapFollowModeProvider) != FollowMode.none) {
      ref.read(mapFollowModeProvider.notifier).state = FollowMode.none;
    }
    // A user pan dismisses the open place sheet (and its dropped pin).
    // One provider read per camera frame, no subscription/rebuild
    // (audit §6.7); closing reaps the marker on the next symbol sync.
    if (!_progMove && ref.read(selectedPlaceProvider) != null) {
      closePlaceSheetOnMapPan(ref);
    }
  }

  void _onCameraIdle() {
    // Viewport bias (W1-2): record the visible camera so search/category
    // queries bias to the map. This READS camera state already tracked by
    // [_onCameraMove] — it never starts a position listener (audit §6.13).
    recordCameraViewport(
      ref,
      center: _camCenter == null ? null : _toLatLng(_camCenter!),
      zoom: _camZoom,
    );
    // MAP-007: persist the settled camera (debounced; bounded writes).
    final center = _camCenter;
    if (center != null) {
      ref.read(lastViewportSaverProvider).save(
            MapViewport(center: _toLatLng(center), zoom: _camZoom),
          );
    }
    _schedulePoiFetch();
  }

  void _schedulePoiFetch() {
    _poiDebounce?.cancel();
    _poiDebounce = Timer(const Duration(milliseconds: 700), _fetchPois);
  }

  /// Refreshes [nearbyPoisProvider] for the current viewport.
  ///
  /// Skipped below z14 or when the camera barely moved AND the category
  /// filter is unchanged (the filter change listener resets the gate). With a
  /// category selected the pins are replaced by that category's
  /// viewport-filtered results; without one, a failed/empty fetch must not
  /// wipe already-shown pins (see [nextPoiPins]).
  Future<void> _fetchPois() async {
    final center = _camCenter;
    if (center == null) return;
    final zoom = _camZoom;
    if (zoom < 14) return;
    final at = _toLatLng(center);
    final filter = ref.read(poiCategoryFilterProvider);
    final last = _lastPoiAt;
    if (last != null &&
        _lastPoiZoom != null &&
        _lastPoiGroupId == filter?.id &&
        (zoom - _lastPoiZoom!).abs() < 0.5 &&
        _distance.as(LengthUnit.Meter, last, at) < 250) {
      return;
    }
    final pois = filter == null
        ? await _places.fetchNearby(lat: at.latitude, lng: at.longitude)
        : await _searchCategoryPins(filter, at, zoom);
    if (!mounted) return;
    // Switching to a category replaces the pins (they must represent only
    // that category); re-querying the SAME category after a pan keeps pins
    // on an empty/failed fetch (same rule as the default view).
    final replace = filter != null && filter.id != _lastPoiGroupId;
    ref.read(nearbyPoisProvider.notifier).state = nextPoiPins(
      previous: ref.read(nearbyPoisProvider),
      fetched: pois,
      replace: replace,
    );
    _lastPoiAt = at;
    _lastPoiZoom = zoom;
    _lastPoiGroupId = filter?.id;
  }

  /// Photon category query for [group] inside the visible viewport.
  ///
  /// The taxonomy future is awaited (asset load, fast) with a bounded timeout;
  /// any failure degrades to an empty list — never a throw to the UI.
  Future<List<PlacePoi>> _searchCategoryPins(
    CategoryGroup group,
    LatLng at,
    double zoom,
  ) async {
    // Read the viewport size before any async gap so this method never uses
    // BuildContext across one.
    final size = MediaQuery.sizeOf(context);
    CategoryTaxonomy taxonomy;
    try {
      taxonomy = await ref
          .read(categoryTaxonomyProvider.future)
          .timeout(const Duration(seconds: 5));
    } catch (_) {
      return const [];
    }
    return _places.searchCategoryGroup(
      group: group,
      categories: taxonomy.categoriesInGroup(group.id),
      bias: at,
      zoom: zoom,
      viewport: viewportBoxFor(
        center: at,
        zoom: zoom,
        widthPx: size.width,
        heightPx: size.height,
      ),
      cache: _categoryCache,
    );
  }

  /// Reconciles MapLibre symbols/circles with current provider state.
  ///
  /// No-op until the style loads (annotations need a live style).
  /// Keys keep handles stable across rebuilds; surplus annotations are
  /// removed. Member pins are colored circles + initial letter; the own
  /// position is a blue circle + white rotated triangle (chevron).
  Future<void> _syncSymbols() async {
    final c = _ml;
    if (c == null || !_styleLoaded) return;
    await _ensureNavImages(c);
    final now = DateTime.now();

    final tripsAsync = ref.read(watchTripsProvider);
    final trips = tripsAsync.value ?? const <Trip>[];
    final selected = ref.read(selectedTripIdProvider);
    // Demo convoy has no Trip object in the mock list — resolve its
    // members directly so pacer pins always exist while demoing.
    final bool inDemo = selected == demoTripId;
    final active =
        inDemo ? null : _resolveActive(trips, selected);
    final activeId = active?.id ?? selected ?? 'mock-trip';
    final members = active == null && !inDemo
        ? const <Member>[]
        : ref.read(tripMembersProvider(activeId));
    final liveAsync = ref.read(livePositionsProvider(activeId));
    final live = liveAsync.value ?? const <LivePosition>[];
    final byUid = <String, LivePosition>{for (final p in live) p.uid: p};

    final me = ref.read(myPositionProvider);
    final pois = ref.read(nearbyPoisProvider);
    final searchFocus = ref.read(searchFocusProvider);
    // Selected-route points back the per-rider remaining captions.
    final allRoutes = ref.read(routesProvider).value ?? const <TripRoute>[];
    final selIdx = ref.read(selectedRouteIndexProvider);
    final List<LatLng> routePts = allRoutes.isEmpty
        ? const <LatLng>[]
        : allRoutes[selIdx.clamp(0, allRoutes.length - 1)].points;
    // Destination pin: the searched/dest point while demoing, else the
    // static trip area (convoyMapCenter was wrong for Bhosari demos).
    final destAt = inDemo
        ? (searchFocus != null
            ? LatLng(searchFocus.lat, searchFocus.lng)
            : demoBhosariDestination)
        : convoyMapCenter;

    // Evidence log (Navora:map): member/live counts only on change.
    final sig =
        '${members.length}:${byUid.length}:${me != null}:${pois.length}:${searchFocus != null}';
    if (sig != _lastSyncSig && kDebugMode) {
      debugPrint('[Navora:map] sync members=${members.length} '
          'live=${byUid.length} me=${me != null} pois=${pois.length} '
          'focus=${searchFocus != null} demo=$inDemo');
      _lastSyncSig = sig;
    }

    final keep = <String>{};
    try {
      // Destination pin.
      keep.add('dest');
      await _upsertSymbol(
        c,
        'dest',
        ml.SymbolOptions(
          geometry: _mlLatLng(destAt),
          iconImage: 'marker',
          iconSize: 1.4,
          iconColor: '#E53935',
        ),
        {'kind': 'trip'},
      );
      // Member pins at live GPS when available (demo pacers ride the
      // route), else the static mock offset. Own uid is skipped — the
      // chevron already marks it.
      for (var i = 0; i < members.length; i++) {
        final m = members[i];
        if (m.uid == 'me') continue;
        final key = 'm-${m.uid}';
        keep.add(key);
        final livePos = byUid[m.uid];
        final pinAt = livePos != null
            ? LatLng(livePos.lat, livePos.lng)
            : memberOffset(m.uid, i);
        final stale = livePos?.isStale(now) ?? false;
        final name = m.displayName.isNotEmpty ? m.displayName : m.uid;
        final initial = name.isEmpty ? '?' : name[0].toUpperCase();
        // Remaining distance from the rider's own position (map caption).
        double? remainingM;
        if (livePos != null && routePts.length >= 2) {
          remainingM = remainingRouteM(
              routePts, LatLng(livePos.lat, livePos.lng));
        }
        await _upsertCircle(
          c,
          key,
          ml.CircleOptions(
            geometry: _mlLatLng(pinAt),
            circleRadius: 12,
            circleColor: memberColor(m.uid, stale: stale),
            circleStrokeWidth: 2.5,
            circleStrokeColor: '#FFFFFF',
          ),
        );
        // Initial INSIDE the dot (white, centered).
        keep.add('$key-initial');
        await _upsertSymbol(
          c,
          '$key-initial',
          ml.SymbolOptions(
            geometry: _mlLatLng(pinAt),
            textField: initial,
            textSize: 14,
            textColor: '#FFFFFF',
            textAnchor: 'center',
          ),
          const {},
        );
        // Full name + remaining below the dot.
        keep.add('$key-name');
        await _upsertSymbol(
          c,
          '$key-name',
          ml.SymbolOptions(
            geometry: _mlLatLng(pinAt),
            textField: memberCaption(name, remainingM),
            textSize: 12,
            textColor: '#202124',
            textHaloColor: '#FFFFFF',
            textHaloWidth: 1.5,
            textAnchor: 'top',
            textOffset: const Offset(0, 1.4),
          ),
          const {},
        );
      }
      // Own position. Google Maps' current design: the blue dot carries a
      // *shining blue beam* that points where the phone faces and whose width
      // encodes compass accuracy (Google Maps Android redesign; wider beam =
      // less calibrated). Turn-by-turn guidance swaps dot+beam for the
      // travel-direction arrow. Skipped keys are reaped below, so hiding is
      // automatic.
      if (me != null) {
        final guiding = ref.read(navigatingProvider);
        final compass = ref.read(compassReadingProvider);
        final compassAccuracy = compass?.accuracy;
        final dotVisible = showMyLocationDot(navigating: guiding);
        if (kDebugMode) {
          final sig = 'show=${showHeadingBeam(navigating: guiding, hasHeading: _hasVisualHeading, compassAvailable: compass != null)}'
              ' hasHeading=$_hasVisualHeading compass=${compass != null}'
              ' acc=${compassAccuracy?.name} rot=${_visualHeading.toStringAsFixed(0)}'
              ' zoom=${_camZoom.toStringAsFixed(1)}';
          if (sig != _lastBeamSig) {
            _lastBeamSig = sig;
            debugPrint('[Navora:beam] $sig');
          }
        }
        if (dotVisible) {
          if (showHeadingBeam(
            navigating: guiding,
            hasHeading: _hasVisualHeading,
            compassAvailable: compass != null,
          )) {
            await _syncBeamFills(c, me, compassAccuracy);
          } else {
            await _removeBeamFills(c);
          }
          keep.add('me-bg');
          await _upsertCircle(
            c,
            'me-bg',
            ml.CircleOptions(
              geometry: _mlLatLng(me),
              circleRadius: 14,
              circleColor: '#4285F4',
              circleStrokeWidth: 3,
              circleStrokeColor: '#FFFFFF',
            ),
          );
        }
        if (!dotVisible) {
          // Guidance owns the screen: the travel-direction arrow replaces the
          // dot + beam, so drop the fills (they are native layers, not reaped
          // with the symbol keys).
          await _removeBeamFills(c);
        }
        if (guiding) {
          keep.add('me-arrow');
          await _upsertSymbol(
            c,
            'me-arrow',
            ml.SymbolOptions(
              geometry: _mlLatLng(me),
              // Driving avatar (Task 4 ops menu): car swaps the blue arrow
              // for the red-car runtime image at a larger size.
              iconImage: navAvatarImage(
                avatar: ref.read(drivingAvatarProvider),
                carAdded: _carImageAdded,
                arrowAdded: _arrowImageAdded,
              ),
              iconSize: navAvatarSize(
                navigating: guiding,
                avatar: ref.read(drivingAvatarProvider),
              ),
              iconRotate: _visualHeading,
            ),
            const {},
          );
        }
        // GPS accuracy halo, sized from meters-per-pixel. Hidden while
        // guiding with the dot.
        if (showMyLocationDot(navigating: guiding)) {
          keep.add('me-acc');
          final accuracyM = ref.read(myAccuracyMProvider);
          double radius = 24;
          try {
            final mpp = await c.getMetersPerPixelAtLatitude(me.latitude);
            radius =
                ((accuracyM ?? 40) / mpp).clamp(8, 60).toDouble();
          } catch (_) {}
          await _upsertCircle(
            c,
            'me-acc',
            ml.CircleOptions(
              geometry: _mlLatLng(me),
              circleRadius: radius,
              circleColor: '#4285F4',
              circleOpacity: 0.25,
            ),
          );
        }
      }
      // POI pins: per-kind Material badge (POI-004 parity, no sprite
      // assets — glyphs are rendered to runtime images and re-added after
      // every style load).
      await _ensurePoiImages(c, pois);
      for (var i = 0; i < pois.length; i++) {
        final poi = pois[i];
        final key = 'poi-$i';
        keep.add(key);
        final imageName =
            poiIconImageName(poiIconName(poi), poiColorHex(poi));
        final hasBadge = _poiImagesAdded.contains(imageName);
        _poiIndex[key] = poi;
        await _upsertSymbol(
          c,
          key,
          ml.SymbolOptions(
            geometry: ml.LatLng(poi.lat, poi.lng),
            // Fallback dot sprite until the badge image is installed (or
            // if the style torn down mid-sync).
            iconImage: hasBadge ? imageName : 'dot_11',
            iconSize: hasBadge ? 0.62 : 1.0,
            iconColor: hasBadge ? null : poiColorHex(poi),
            textField: poi.name,
            textSize: 10,
            textColor: '#616161',
            textAnchor: 'top',
            textOffset: Offset(0, hasBadge ? 1.6 : 0),
          ),
          {'kind': 'poi', 'key': key, 'name': poi.name, 'label': poi.kind},
        );
      }
      // Long-press dropped pin (one marker; cleared when the sheet closes).
      final droppedPin = ref.read(droppedPinProvider);
      if (droppedPin != null) {
        keep.add('dropped-pin');
        await _upsertSymbol(
          c,
          'dropped-pin',
          ml.SymbolOptions(
            geometry: ml.LatLng(droppedPin.lat, droppedPin.lng),
            iconImage: 'marker',
            iconSize: 1.4,
            iconColor: '#7B1FA2',
            textField: droppedPin.address ?? droppedPin.name,
            textSize: 11,
            textColor: '#202124',
            textHaloColor: '#FFFFFF',
            textHaloWidth: 1.5,
            textAnchor: 'top',
          ),
          const {},
        );
      }
      // Saved bookmark pins (W1-3): gold markers with the bookmark name.
      // Reconciled in this same post-frame sync, so a style reset (which
      // wipes native annotations) re-adds them on the next load (audit §6.6);
      // rebuilds happen only when the bookmark list changes (watched in
      // build), never per position tick (audit §6.7).
      final bookmarks = ref.read(bookmarkPinsProvider);
      for (var i = 0; i < bookmarks.length; i++) {
        final bookmark = bookmarks[i];
        final key = 'bm-${bookmark.id}';
        keep.add(key);
        await _upsertSymbol(
          c,
          key,
          ml.SymbolOptions(
            geometry: _mlLatLng(LatLng(bookmark.lat, bookmark.lng)),
            iconImage: 'marker',
            iconSize: 1.1,
            iconColor: '#F29900',
            textField: bookmark.name,
            textSize: 11,
            textColor: '#202124',
            textHaloColor: '#FFFFFF',
            textHaloWidth: 1.5,
            textAnchor: 'top',
            textOffset: const Offset(0, 1.2),
          ),
          {'kind': 'bookmark', 'id': bookmark.id},
        );
      }
      // Search pin.
      if (searchFocus != null) {
        keep.add('search');
        await _upsertSymbol(
          c,
          'search',
          ml.SymbolOptions(
            geometry: ml.LatLng(searchFocus.lat, searchFocus.lng),
            iconImage: 'marker',
            iconSize: 1.4,
            iconColor: '#1A73E8',
            textField: searchFocus.title,
            textSize: 12,
          ),
          const {},
        );
      }
      // Route pills: one tappable label per alternate at its midpoint
      // (Maps-style `5 min · 2.3 km via MG Road`). Hidden while guiding —
      // the banner owns the header then. No toll segment: OSRM exposes
      // no toll data.
      if (!ref.read(navigatingProvider)) {
        for (var i = 0; i < allRoutes.length; i++) {
          final r = allRoutes[i];
          if (r.points.length < 2) continue;
          final key = 'route-$i';
          keep.add(key);
          final isSel =
              i == selIdx.clamp(0, allRoutes.length - 1);
          await _upsertSymbol(
            c,
            key,
            ml.SymbolOptions(
              geometry: _mlLatLng(routeMidpoint(r)),
              textField: routePillLabel(r),
              textSize: 13,
              // Wide enough for `12 min · 5.2 km via Nagar Road` on one
              // line (Maps-style pills never wrap).
              textMaxWidth: 22.0,
              textColor: isSel ? '#FFFFFF' : '#202124',
              textHaloColor: isSel ? '#4285F4' : '#FFFFFF',
              textHaloWidth: isSel ? 3.0 : 2.0,
              textAnchor: 'center',
            ),
            {'kind': 'route', 'index': '$i'},
          );
        }
      }
      // W3 ruler annotations are reconciled separately below; keep them
      // alive across this surplus sweep.
      if (RulerMeasurement.fromPoints(ref.read(rulerPointsProvider)) != null) {
        keep.addAll(const ['ruler-a', 'ruler-b', 'ruler-label']);
      }
      // Drop surplus.
      for (final key in _syms.keys.toList()) {
        if (!keep.contains(key)) {
          try {
            await c.removeSymbol(_syms.remove(key)!);
          } catch (_) {}
          _tapActions.remove(key);
        }
      }
      for (final key in _circles.keys.toList()) {
        if (!keep.contains(key)) {
          try {
            await c.removeCircle(_circles.remove(key)!);
          } catch (_) {}
        }
      }
      await _syncLines();
      await _syncTrackLine();
      await _syncRuler(c);
    } catch (_) {
      // Style torn down mid-sync (e.g. style switch): next sync repairs.
    }
  }

  /// Reconciles route polylines as MapLibre lines.
  ///
  /// Selected route in Google blue on top, alternates gray beneath —
  /// Maps-style. Rebuilds only when the route signature changes. No-op
  /// until the style loads.
  Future<void> _syncLines() async {
    final c = _ml;
    if (c == null || !_styleLoaded) return;
    final routes = ref.read(routesProvider).value ?? const <TripRoute>[];
    final selected = ref.read(selectedRouteIndexProvider);
    final sel = routes.isEmpty
        ? null
        : routes[selected.clamp(0, routes.length - 1)];
    final key =
        '${routes.length}:$selected:${sel?.points.length ?? 0}';
    if (key == _linesKey) return;
    _linesKey = key;
    try {
      await c.clearLines();
      // clearLines also removed the track overlay line; rebuild it too.
      _trackLine = null;
      _trackKey = '';
      _altLines.clear();
      _lineRoutes.clear();
      for (var i = 0; i < routes.length; i++) {
        final r = routes[i];
        if (r.points.length < 2 || r == sel) continue;
        final line = await c.addLine(
          ml.LineOptions(
            geometry: [for (final p in r.points) _mlLatLng(p)],
            lineColor: '#9AA0A6',
            lineWidth: 4,
            lineOpacity: 0.8,
          ),
        );
        _altLines.add(line);
        _lineRoutes[line.id] = i;
      }
      final List<LatLng>? mainPoints = sel?.points;
      if (mainPoints != null && mainPoints.length >= 2) {
        final geometry = [for (final p in mainPoints) _mlLatLng(p)];
        // White casing under the blue line (Google Maps look).
        final casing = await c.addLine(
          ml.LineOptions(
            geometry: geometry,
            lineColor: '#FFFFFF',
            lineWidth: 8,
          ),
        );
        _altLines.add(casing);
        final main = await c.addLine(
          ml.LineOptions(
            geometry: geometry,
            lineColor: '#4285F4',
            lineWidth: 5,
          ),
        );
        _altLines.add(main);
        if (routes.isNotEmpty) {
          final selIdx = selected.clamp(0, routes.length - 1);
          _lineRoutes[casing.id] = selIdx;
          _lineRoutes[main.id] = selIdx;
        }
      }
    } catch (_) {
      // Style torn down mid-sync: mark stale so the next style load
      // rebuilds (handles are reset there).
      _linesKey = '$key-stale';
    }
  }

  /// Reconciles the W2-1 track overlay as ONE MapLibre line.
  ///
  /// Updated only when the signature (point count + endpoints) changes — a
  /// polyline is one annotation regardless of how many fixes it holds
  /// (audit §6.7). No-op until the style loads; a reset clears the handle and
  /// the next sync rebuilds it (audit §6.6).
  Future<void> _syncTrackLine() async {
    final c = _ml;
    if (c == null || !_styleLoaded) return;
    final points = ref.read(trackOverlayProvider);
    String endpoint(LatLng point) =>
        '${point.latitude.toStringAsFixed(6)},'
        '${point.longitude.toStringAsFixed(6)}';
    final key = points.isEmpty
        ? '0'
        : '${points.length}|${endpoint(points.first)}|${endpoint(points.last)}';
    if (key == _trackKey) return;
    final existing = _trackLine;
    if (existing != null) {
      try {
        await c.removeLine(existing);
      } catch (_) {
        // Style already gone: the reset path rebuilds it.
      }
      _trackLine = null;
    }
    try {
      if (points.length >= 2) {
        _trackLine = await c.addLine(
          ml.LineOptions(
            geometry: [for (final point in points) _mlLatLng(point)],
            lineColor: '#00897B',
            lineWidth: 5,
            lineOpacity: 0.9,
          ),
        );
      }
      _trackKey = key;
    } catch (_) {
      _trackLine = null;
      _trackKey = '';
    }
  }

  /// Reconciles the W3 ruler: ONE line + A/B pins + a distance label,
  /// updated only when the two tapped points change. Stable keys let the
  /// style-load resync rebuild the ruler (audit §6.6); one line, so a
  /// measurement never adds per-point annotations (audit §6.7).
  Future<void> _syncRuler(ml.MapLibreMapController c) async {
    final measurement =
        RulerMeasurement.fromPoints(ref.read(rulerPointsProvider));
    String at(LatLng point) =>
        '${point.latitude.toStringAsFixed(6)},'
        '${point.longitude.toStringAsFixed(6)}';
    final key = measurement == null
        ? 'none'
        : '${at(measurement.a)}|${at(measurement.b)}';
    if (key == _rulerKey) return;
    _rulerKey = key;
    for (final rulerKey in const ['ruler-a', 'ruler-b', 'ruler-label']) {
      final symbol = _syms.remove(rulerKey);
      if (symbol != null) {
        try {
          await c.removeSymbol(symbol);
        } catch (_) {
          // Style torn down: the next load rebuilds from providers.
        }
      }
      _tapActions.remove(rulerKey);
    }
    final previousLine = _rulerLine;
    if (previousLine != null) {
      try {
        await c.removeLine(previousLine);
      } catch (_) {}
      _rulerLine = null;
    }
    if (measurement == null) return;
    try {
      _rulerLine = await c.addLine(
        ml.LineOptions(
          geometry: [_mlLatLng(measurement.a), _mlLatLng(measurement.b)],
          lineColor: '#00796B',
          lineWidth: 4,
          lineOpacity: 0.9,
        ),
      );
      _syms['ruler-a'] = await c.addSymbol(
        ml.SymbolOptions(
          geometry: _mlLatLng(measurement.a),
          iconImage: 'marker',
          iconColor: '#00796B',
          iconSize: 0.7,
        ),
      );
      _syms['ruler-b'] = await c.addSymbol(
        ml.SymbolOptions(
          geometry: _mlLatLng(measurement.b),
          iconImage: 'marker',
          iconColor: '#00796B',
          iconSize: 0.7,
        ),
      );
      _syms['ruler-label'] = await c.addSymbol(
        ml.SymbolOptions(
          geometry: _mlLatLng(measurement.midpoint),
          textField: measurement.label,
          textSize: 14,
          textColor: '#FFFFFF',
          textHaloColor: '#00796B',
          textHaloWidth: 3.0,
        ),
      );
    } catch (_) {
      _rulerLine = null;
      _rulerKey = '';
    }
  }

  /// One map tap during ruler mode: A, then B, then a fresh A.
  ///
  /// The first parameter is the raw screen point; the typed MapLibre callback
  /// passes `Point<double>`, but that class is not re-exported here, so the
  /// parameter is accepted as `Object?` (still assignable, and unused).
  void _onMapClick(Object? point, ml.LatLng coordinates) {
    if (!ref.read(rulerModeProvider)) return;
    rulerMapTap(ref.read, LatLng(coordinates.latitude, coordinates.longitude));
  }

  /// Applies the persisted viewport once (MAP-007).
  ///
  /// Camera ownership order is preserved: guidance and follow-me win, so a
  /// restored viewport never fights the driving camera (audit §6.8 spirit).
  Future<void> _applyRestoredViewport(MapViewport viewport) async {
    if (_ml == null || _restoredViewportApplied) return;
    if (ref.read(navigatingProvider) ||
        ref.read(mapFollowModeProvider) != FollowMode.none) {
      return;
    }
    _restoredViewportApplied = true;
    await _driveTo(
      viewport.center,
      viewport.zoom.clamp(minPersistedZoom, maxPersistedZoom),
      0,
      0,
    );
  }

  /// Rotates the already-built blue-dot beam / guidance arrow in place.
  ///
  /// Cheap targeted updates only: a full [_syncSymbols] at sensor rate would
  /// rebuild every annotation 10-20 times a second. Falls back to a full sync
  /// when symbols are missing (first paint), the beam width bucket changed,
  /// or a symbol must be reaped/shown after a mode change.
  Future<void> _updateMyLocationVisuals() async {
    final c = _ml;
    if (c == null || !_styleLoaded) return;
    final me = ref.read(myPositionProvider);
    if (me == null) return;
    final guiding = ref.read(navigatingProvider);
    final arrow = _syms['me-arrow'];
    final compass = ref.read(compassReadingProvider);
    final wantBeam = showHeadingBeam(
      navigating: guiding,
      hasHeading: _hasVisualHeading,
      compassAvailable: compass != null,
    );
    try {
      if (arrow != null) {
        await c.updateSymbol(
          arrow,
          ml.SymbolOptions(
            geometry: _mlLatLng(me),
            iconImage: navAvatarImage(
              avatar: ref.read(drivingAvatarProvider),
              carAdded: _carImageAdded,
              arrowAdded: _arrowImageAdded,
            ),
            iconSize: navAvatarSize(
              navigating: guiding,
              avatar: ref.read(drivingAvatarProvider),
            ),
            iconRotate: _visualHeading,
          ),
        );
      }
    } catch (_) {
      // Map detached mid-update: the next full sync reconciles.
      return;
    }
    // The beam is a pair of native fills: move them here at sensor rate (the
    // fills are created lazily on the first full sync and removed when the
    // compass/heading/mode no longer allows a beam).
    if (wantBeam) {
      await _syncBeamFills(c, me, compass?.accuracy);
    } else {
      await _removeBeamFills(c);
    }
    final needsFullSync = (guiding && arrow == null) ||
        (!guiding && arrow != null);
    if (needsFullSync) unawaited(_syncSymbols());
  }

  /// Installs the runtime nav images once per live style.
  ///
  /// Never throws: on failure the chevron falls back to the sprite's
  /// `triangle` (see `me-arrow` below).
  Future<void> _ensureNavImages(ml.MapLibreMapController c) async {
    if (!_arrowImageAdded) {
      try {
        await c.addImage(navArrowImageName, await navArrowPng());
        _arrowImageAdded = true;
      } catch (_) {
        // Offline/teardown: fallback triangle still works.
      }
    }
    if (!_carImageAdded) {
      try {
        await c.addImage(navCarImageName, await navCarPng());
        _carImageAdded = true;
      } catch (_) {
        // Offline/teardown: fallback triangle still works.
      }
    }
  }

  /// Adds/updates the two translucent beam fills (outer glow + bright core).
  ///
  /// Cheap and idempotent: geometry only changes when the heading bucket or
  /// position changes ([_beamKey]), so sensor-rate heading updates just move
  /// the same two native fills. Never throws — a detached map is retried on
  /// the next sync.
  Future<void> _syncBeamFills(
    ml.MapLibreMapController c,
    LatLng me,
    CompassAccuracy? accuracy,
  ) async {
    final sweep = headingBeamSweepDeg(accuracy);
    // Constant on-screen length (~110 logical px): translate the live
    // metres-per-pixel at this latitude instead of guessing from the zoom
    // field, which may lag the camera. Falls back to the zoom heuristic.
    var lengthM = headingBeamLengthM(_camZoom);
    try {
      final mpp = await c.getMetersPerPixelAtLatitude(me.latitude);
      if (mpp.isFinite && mpp > 0) {
        lengthM = (mpp * headingBeamLogicalLengthPx).clamp(5.0, 20000.0);
      }
    } catch (_) {
      // Keep the heuristic length.
    }
    final key = '${me.latitude.toStringAsFixed(6)},'
        '${me.longitude.toStringAsFixed(6)},'
        '${_visualHeading.toStringAsFixed(0)},'
        '${sweep.toStringAsFixed(0)},'
        '${lengthM.toStringAsFixed(1)}';
    if (key == _beamKey && _beamFillOuter != null) return;
    final outer = headingBeamRing(
      center: me,
      headingDeg: _visualHeading,
      sweepDeg: sweep,
      lengthM: lengthM,
    );
    final inner = headingBeamRing(
      center: me,
      headingDeg: _visualHeading,
      sweepDeg: sweep * 0.46,
      lengthM: lengthM * 0.98,
      segments: 10,
    );
    List<List<ml.LatLng>> ring(List<LatLng> points) => [
          [for (final p in points) ml.LatLng(p.latitude, p.longitude)],
        ];
    try {
      if (_beamFillOuter == null) {
        _beamFillOuter = await c.addFill(ml.FillOptions(
          geometry: ring(outer),
          fillColor: '#4285F4',
          fillOpacity: 0.13,
        ));
        _beamFillInner = await c.addFill(ml.FillOptions(
          geometry: ring(inner),
          fillColor: '#4285F4',
          fillOpacity: 0.16,
        ));
      } else {
        await c.updateFill(_beamFillOuter!, ml.FillOptions(
          geometry: ring(outer),
          fillColor: '#4285F4',
          fillOpacity: 0.13,
        ));
        await c.updateFill(_beamFillInner!, ml.FillOptions(
          geometry: ring(inner),
          fillColor: '#4285F4',
          fillOpacity: 0.16,
        ));
      }
      _beamKey = key;
    } catch (_) {
      // Map detached mid-update: the next sync reconciles.
      _beamFillOuter = null;
      _beamFillInner = null;
      _beamKey = '';
    }
  }

  /// Removes the beam fills (guidance mode / no compass / no heading).
  Future<void> _removeBeamFills(ml.MapLibreMapController c) async {
    final outer = _beamFillOuter;
    final inner = _beamFillInner;
    _beamFillOuter = null;
    _beamFillInner = null;
    _beamKey = '';
    try {
      if (outer != null) await c.removeFill(outer);
      if (inner != null) await c.removeFill(inner);
    } catch (_) {
      // Style already gone: nothing to clean up.
    }
  }

  /// Installs the Material-icon POI badge for each distinct visible kind.
  ///
  /// Idempotent per live style: [_poiImagesAdded] tracks installed names and
  /// is cleared on a style change, so badges resync after a style load
  /// (audit §6.6). Failures are swallowed — the dot sprite fallback works.
  Future<void> _ensurePoiImages(
    ml.MapLibreMapController c,
    List<PlacePoi> pois,
  ) async {
    for (final poi in pois) {
      final icon = poiIconName(poi);
      final color = poiColorHex(poi);
      final name = poiIconImageName(icon, color);
      if (_poiImagesAdded.contains(name)) continue;
      try {
        await c.addImage(name, await poiIconPng(iconName: icon, colorHex: color));
        _poiImagesAdded.add(name);
      } catch (_) {
        // Style torn down mid-sync: next post-load sync retries.
      }
    }
  }

  Future<void> _upsertSymbol(
    ml.MapLibreMapController c,
    String key,
    ml.SymbolOptions options,
    Map<String, String> action,
  ) async {
    final existing = _syms[key];
    if (existing == null) {
      _syms[key] = await c.addSymbol(options, action);
    } else {
      await c.updateSymbol(existing, options);
      if (action.isNotEmpty) {
        _tapActions[key] = action;
      }
    }
    if (action.isNotEmpty) {
      _tapActions[key] = action;
    }
  }

  Future<void> _upsertCircle(
    ml.MapLibreMapController c,
    String key,
    ml.CircleOptions options,
  ) async {
    final existing = _circles[key];
    if (existing == null) {
      _circles[key] = await c.addCircle(options);
    } else {
      await c.updateCircle(existing, options);
    }
  }

  void _onSymbolTapped(ml.Symbol symbol) {
    final action = _tapActions[symbol.id];
    if (action == null) return;
    if (action['kind'] == 'trip') {
      final trips = ref.read(watchTripsProvider).value ?? const <Trip>[];
      final active =
          _resolveActive(trips, ref.read(selectedTripIdProvider));
      ref.read(selectedTripIdProvider.notifier).state =
          active?.id ?? 'mock-trip';
    } else if (action['kind'] == 'route') {
      // On-map pill tap selects the alternate (Maps-style).
      final routes = ref.read(routesProvider).value ?? const <TripRoute>[];
      final idx = routePillTapIndex(action, routes.length);
      if (idx >= 0) {
        ref.read(selectedRouteIndexProvider.notifier).state = idx;
      }
    } else if (action['kind'] == 'bookmark' && mounted) {
      // Tapping a saved bookmark opens its edit sheet.
      final id = action['id'];
      for (final bookmark in ref.read(bookmarkPinsProvider)) {
        if (bookmark.id == id) {
          BookmarkEditSheet.show(context, bookmark: bookmark);
          break;
        }
      }
    } else if (action['kind'] == 'poi' && mounted) {
      // Tapping a POI opens the real place sheet with OSM details (W1-1)
      // instead of only a SnackBar.
      final poi = poiForTapAction(action, _poiIndex);
      if (poi != null) showPlaceForPoi(ref, poi);
    }
  }

  /// Tap-to-select for route lines: tapping an alternate (or the selected
  /// line) picks that route, same as tapping its pill.
  void _onLineTapped(ml.Line line) {
    final idx = _lineRoutes[line.id];
    if (idx == null) return;
    final routes = ref.read(routesProvider).value ?? const <TripRoute>[];
    if (idx < 0 || idx >= routes.length) return;
    ref.read(selectedRouteIndexProvider.notifier).state = idx;
  }

  Trip? _resolveActive(List<Trip> trips, String? selectedId) {
    final resolvedId = activeTripId(trips, selectedId);
    if (resolvedId != null) {
      for (final t in trips) {
        if (t.id == resolvedId) return t;
      }
    }
    return trips.isNotEmpty ? trips.last : null;
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<FollowMode>(mapFollowModeProvider, (_, next) {
      _applyFollow(next);
      unawaited(_syncSymbols());
    });
    // Entering navigation jumps straight to the current fix.
    ref.listen<bool>(navigatingProvider, (_, navigating) {
      if (!navigating) return;
      if (ref.read(mapFollowModeProvider) != FollowMode.me) return;
      _moveToMeNow();
    });
    // Sensor-rate heading: rotate the blue-dot beam / guidance arrow as fast
    // as the compass updates (Google Maps behaviour) without rebuilding the
    // whole map widget. A full sync is only used when the symbols are missing
    // or the beam width bucket changed.
    ref.listen<double?>(myHeadingDegProvider, (_, next) {
      if (next == null || !next.isFinite) return;
      _visualHeading = nextVisualHeadingDeg(
        nextDeg: next,
        previousDeg: _hasVisualHeading ? _visualHeading : null,
      );
      _hasVisualHeading = true;
      unawaited(_updateMyLocationVisuals());
    });
    // Position updates: ride the fix while guiding + following (throttled
    // by [shouldUpdateCamera]); outside navigation keep first-fix-only.
    ref.listen<LatLng?>(myPositionProvider, (prev, next) {
      if (next == null) return;
      if (ref.read(mapFollowModeProvider) != FollowMode.me) return;
      final headingDeg = ref.read(myHeadingDegProvider);
      if (headingDeg != null) {
        _smooth = smoothHeading(_smooth, headingDeg);
      }
      if (ref.read(navigatingProvider)) {
        final speed = ref.read(mySpeedMpsProvider);
        final zoom = speed == null ? 16.0 : zoomForSpeed(speed);
        final fwd = forwardMetersForZoom(zoom, next.latitude);
        final target = aheadPoint(next, _smooth, fwd);
        final lastTarget = _lastSentTarget;
        final send = lastTarget == null ||
            shouldUpdateCamera(
              prev: lastTarget,
              next: target,
              prevHeading: _lastSentHeading,
              nextHeading: _smooth,
            );
        if (!send) return;
        _lastSentTarget = target;
        _lastSentHeading = _smooth;
        unawaited(_driveTo(target, zoom, _smooth, _driveTilt));
        unawaited(_syncSymbols());
        return;
      }
      if (!shouldAutoCenter(
        mode: ref.read(mapFollowModeProvider),
        prev: prev,
        next: next,
      )) {
        return;
      }
      _lastSentTarget = next;
      unawaited(_driveTo(next, defaultMapZoom + 1, 0, 0));
      unawaited(_syncSymbols());
    });
    ref.listen<PlaceSearchResult?>(searchFocusProvider, (_, next) {
      if (next == null) return;
      unawaited(
          _driveTo(LatLng(next.lat, next.lng), 15, 0, 0));
      unawaited(_syncSymbols());
    });
    // Category filter (assist chips): re-query POIs for the SAME viewport.
    // Resetting the gate is the only work here — the debounced fetch keeps
    // the network path bounded on rapid chip taps (audit §6.7).
    ref.listen<CategoryGroup?>(poiCategoryFilterProvider, (_, _) {
      _lastPoiAt = null;
      _lastPoiZoom = null;
      _lastPoiGroupId = null;
      _schedulePoiFetch();
    });
    // Compass reset from the drive stack: bearing back to north without
    // leaving follow mode (ruling T6-compass).
    ref.listen<int>(compassResetNonceProvider, (_, _) {
      final c = _ml;
      final center = _camCenter;
      if (c == null || center == null) return;
      unawaited(_driveTo(
        _toLatLng(center),
        _camZoom,
        0,
        ref.read(navigatingProvider) ? _driveTilt : 0,
      ));
    });
    ref.listen<MapStyle>(mapStyleProvider, (_, next) {      final c = _ml;
      if (c == null) return;
      // A style reset wipes native annotations: drop handles so the
      // post-load sync rebuilds everything (lines, pins, overlay).
      _syms.clear();
      _circles.clear();
      _tapActions.clear();
      _altLines.clear();
      _lineRoutes.clear();
      _linesKey = '';
      _trackLine = null;
      _trackKey = '';
      _rulerLine = null;
      _rulerKey = '';
      _arrowImageAdded = false;
      _carImageAdded = false;
      _poiImagesAdded.clear();
      _beamFillOuter = null;
      _beamFillInner = null;
      _beamKey = '';
      _poiIndex.clear();
      _esriAdded = false;
      setState(() {
        _styleLoaded = false;
        _styleFailed = false;
      });
      unawaited(c.setStyle(mapStyleUrl(next)));
    });

    // MAP-007: hydrate may finish after the first frame; apply once then.
    ref.listen<MapViewport?>(lastViewportProvider, (_, next) {
      if (next != null) unawaited(_applyRestoredViewport(next));
    });
    final native = ref.watch(mapNativeProvider);
    final selectedPlace = ref.watch(selectedPlaceProvider);
    // Keep symbols fresh on provider changes that listeners miss.
    // The live-positions watch below is the refresh driver for pacer
    // pins: without it _syncSymbols runs once (live=0) and demo riders
    // never appear, no matter how much live data flows.
    ref.watch(nearbyPoisProvider);
    // Category selection must re-sync pins even when the fetched list is
    // unchanged (e.g. the category has no places in view).
    ref.watch(poiCategoryFilterProvider);
    // Dropped pin + open place sheet must (re)sync markers on the next frame.
    ref.watch(droppedPinProvider);
    // Heading is NOT watched here: [myHeadingDegProvider] changes at sensor
    // rate and drives targeted beam/arrow updates in the listener above
    // instead of a full annotation sync (battery + jank).
    // Route pills + lines must appear as soon as alternates load or the
    // selection changes, even with no GPS movement driving a sync.
    ref.watch(routesProvider);
    ref.watch(selectedRouteIndexProvider);
    final navigating = ref.watch(navigatingProvider);
    // W2-1: append the recorded/selected track polyline on the next sync.
    ref.watch(trackOverlayProvider);
    // W3 ruler: repaint the measurement line/label on mode/point changes.
    ref.watch(rulerModeProvider);
    ref.watch(rulerPointsProvider);
    // Avatar swaps rebuild the chevron on the next post-frame sync.
    ref.watch(drivingAvatarProvider);
    // Bookmark pins refresh only when the bookmark list changes.
    ref.watch(bookmarkPinsProvider);
    final liveSel = ref.watch(selectedTripIdProvider);
    if (liveSel != null) ref.watch(livePositionsProvider(liveSel));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _maybeFrameRoute();
      unawaited(_syncSymbols());
    });

    final map = native
        ? ml.MapLibreMap(
            key: ValueKey<int>(_styleKey),
            styleString: mapStyleUrl(ref.watch(mapStyleProvider)),
            initialCameraPosition: ml.CameraPosition(
              // MAP-007: reopen where the user left off; hardcoded Pune
              // centre/zoom stay the fallback when nothing is persisted.
              target: _mlLatLng(
                ref.read(lastViewportProvider)?.center ?? convoyMapCenter,
              ),
              zoom: ref.read(lastViewportProvider)?.zoom ?? defaultMapZoom,
            ),
            // Our symbols draw location in every state (dot + chevron
            // exploring, lone blue arrow guiding) — the native puck would
            // double-draw a second blue dot on top of them.
            myLocationEnabled: false,
            compassEnabled: false,
            // Symbols (rider initials + names) above circles + fills —
            // default order buries text under circle pins.
            annotationOrder: const [
              ml.AnnotationType.line,
              ml.AnnotationType.circle,
              ml.AnnotationType.fill,
              ml.AnnotationType.symbol,
            ],
            onMapCreated: _onCreated,
            onStyleLoadedCallback: _onStyleLoaded,
            onCameraMove: _onCameraMove,
            onCameraIdle: _onCameraIdle,
            // W3 ruler: a map tap sets A then B while measure mode is on.
            onMapClick: _onMapClick,
            // Long-press drops a pin and opens its place sheet (W1-1).
            onMapLongClick: (_, coords) => unawaited(
              dropPinAt(ref, LatLng(coords.latitude, coords.longitude)),
            ),
          )
        : _MapPlaceholder(
            onLongPress: () => unawaited(dropPinAt(ref, convoyMapCenter)),
            onDestinationTap: () {
              // Ruler taps win while measuring: the map is a measuring
              // canvas, not the destination-pin surface.
              if (ref.read(rulerModeProvider)) {
                rulerMapTap(ref.read, convoyMapCenter);
                return;
              }
              final trips =
                  ref.read(watchTripsProvider).value ?? const <Trip>[];
              final active = _resolveActive(
                  trips, ref.read(selectedTripIdProvider));
              ref.read(selectedTripIdProvider.notifier).state =
                  active?.id ?? 'mock-trip';
            },
          );

    final tripsAsync = ref.watch(watchTripsProvider);
    if (!tripsAsync.hasError) {
      return Stack(
        children: [
          map,
          // Attribution is always ours (MapLibre's button is off-canvas
          // behind the sheet); keeps the OSM credit testable too.
          Positioned(
            right: 8,
            bottom: 8,
            child: Text(
              mapAttribution,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    backgroundColor:
                        Theme.of(context).colorScheme.surface.withAlpha(200),
                  ),
            ),
          ),
          if (_styleFailed && native)
            Positioned(
              top: 8,
              left: 16,
              right: 16,
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Row(
                    children: [
                      const Expanded(
                          child: Text(
                              'Failed to load map style — check connection')),
                      TextButton(
                        style: TextButton.styleFrom(
                          minimumSize: const Size(48, 48),
                        ),
                        onPressed: _retryStyle,
                        child: const Text('Retry'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          // Place details sheet (tap POI / long-press pin). Floats above the
          // trip vibe sheet's peek so its action bar stays reachable; the map
          // above it stays interactive (pan dismisses it — audit §6.5/§6.7).
          if (selectedPlace != null && !navigating)
            Positioned(
              left: 8,
              right: 8,
              top: 132,
              bottom: recenterBottomInset(
                    _exploreSheetPeekFraction,
                    MediaQuery.sizeOf(context).height,
                  ) +
                  8,
              child: PlaceDetailsSheetHost(poi: selectedPlace),
            ),
        ],
      );
    }
    // Stream error: keep the map, banner the failure with a retry.
    return Stack(
      children: [
        map,
        Positioned(
          top: 8,
          left: 16,
          right: 16,
          child: Card(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                children: [
                  const Expanded(child: Text("Couldn't load trips")),
                  TextButton(
                    style: TextButton.styleFrom(
                      minimumSize: const Size(48, 48),
                    ),
                    onPressed: () => ref.invalidate(watchTripsProvider),
                    child: const Text('Retry'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Test/fallback canvas: same destination semantics, no native view.
///
/// Used when [mapNativeProvider] is false (widget tests can't host
/// platform views). Keeps the destination-tap contract testable.
class _MapPlaceholder extends StatelessWidget {
  const _MapPlaceholder({
    required this.onDestinationTap,
    required this.onLongPress,
  });

  final VoidCallback onDestinationTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onDestinationTap,
      onLongPress: onLongPress,
      child: Semantics(
        label: 'Trip destination',
        button: true,
        child: Container(
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
          alignment: Alignment.center,
          child: const Text('Map preview', semanticsLabel: ''),
        ),
      ),
    );
  }
}
