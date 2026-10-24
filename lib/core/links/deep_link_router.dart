import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';
import 'package:navora/core/links/link_parser.dart';
import 'package:navora/features/home/places/geocode_repository.dart';
import 'package:navora/features/home/providers/map_ui_providers.dart';
import 'package:navora/features/navigation/route_providers.dart';
import 'package:navora/features/navigation/routing_repository.dart';
import 'package:navora/features/trips/ui/join_trip_screen.dart';

/// Single app navigator used for link-driven screens.
///
/// A deep link must never create a second [Navigator]; [NavoraApp] wires this
/// key into its [MaterialApp] and the router pushes the join preview through
/// it. Cold-start links that arrive before the navigator mounts are held by
/// [DeepLinkRouter] and flushed on the first frame.
final GlobalKey<NavigatorState> appNavigatorKey = GlobalKey<NavigatorState>();

/// Window in which a repeated link is treated as the same intent.
///
/// Android can deliver one VIEW intent twice (warm launch + onNewIntent);
/// routing it twice would stack two join screens or refetch a route.
const Duration deepLinkDedupeWindow = Duration(seconds: 1);

/// Opens the join preview for [code], pushing onto [appNavigatorKey].
typedef JoinLinkOpener = void Function(String code);

/// Routes parsed [AppLink]s into app state and screens.
///
/// State-only links (place/geo/route) write the existing providers — the same
/// ones the map/sheet already react to, so there is no second camera, route or
/// search implementation. Only the join preview needs navigation; a
/// cold-start join link is kept pending until [flushPending].
class DeepLinkRouter {
  DeepLinkRouter({DateTime Function()? clock, JoinLinkOpener? openJoin})
      : _clock = clock ?? DateTime.now,
        _openJoinOverride = openJoin;

  final DateTime Function() _clock;
  final JoinLinkOpener? _openJoinOverride;
  String? _lastKey;
  DateTime? _lastAt;
  AppLink? _pending;

  /// True while a cold-start link waits for the navigator to mount.
  bool get hasPending => _pending != null;

  /// Parses [uri] and routes it. Returns true when the link is recognised.
  ///
  /// Never throws and never navigates for unknown links.
  bool handleUri(ProviderReader read, Uri uri) {
    final link = parseAppLink(uri);
    if (link == null) return false;
    return handleLink(read, link);
  }

  /// Routes an already-parsed [link]. Returns true (it was a valid link).
  bool handleLink(ProviderReader read, AppLink link) {
    if (_isDuplicate(link)) return true;
    switch (link) {
      case JoinLink():
        _routeJoin(link.code);
      case PlaceLink():
        _showPlace(read, link.lat, link.lng, link.name);
      case GeoLink():
        _showPlace(read, link.lat, link.lng, link.label);
      case RouteLink():
        _previewRoute(read, link);
    }
    return true;
  }

  /// Flushes a cold-start link once the navigator is mounted. Safe to call
  /// repeatedly; a no-op when nothing is pending.
  void flushPending(ProviderReader read) {
    final link = _pending;
    if (link == null) return;
    _pending = null;
    if (link is JoinLink) _routeJoin(link.code);
  }

  bool _isDuplicate(AppLink link) {
    final key = appLinkKey(link);
    final now = _clock();
    final lastAt = _lastAt;
    if (_lastKey == key &&
        lastAt != null &&
        now.difference(lastAt) < deepLinkDedupeWindow) {
      return true;
    }
    _lastKey = key;
    _lastAt = now;
    return false;
  }

  void _routeJoin(String code) {
    final opener = _openJoinOverride;
    if (opener != null) {
      opener(code);
      return;
    }
    final navigator = appNavigatorKey.currentState;
    if (navigator == null) {
      // Cold start: the link launched the app before the first frame.
      _pending = JoinLink(code);
      return;
    }
    navigator.push(
      MaterialPageRoute<String>(
        builder: (_) => JoinTripScreen(initialCode: code),
      ),
    );
  }

  /// Place/geo link: the map camera and the place card both key off
  /// [searchFocusProvider] (ConvoyMap's listener + the vibe sheet's result
  /// card), so one provider write drives both.
  void _showPlace(ProviderReader read, double lat, double lng, String? name) {
    final label = name?.trim();
    read(searchFocusProvider.notifier).state = PlaceSearchResult(
      title: (label == null || label.isEmpty) ? 'Dropped pin' : label,
      subtitle: '${lat.toStringAsFixed(5)}, ${lng.toStringAsFixed(5)}',
      lat: lat,
      lng: lng,
    );
    // Dismiss any live suggestion list so the pinned card is not covered.
    read(searchResultsProvider.notifier).state = const [];
    read(searchingProvider.notifier).state = false;
  }

  /// Route link: endpoints flow through the shared route providers (never
  /// local state — audit guards 1/2), which trigger the single route fetch.
  void _previewRoute(ProviderReader read, RouteLink link) {
    setRouteEndpointsFrom(read, link.origin, link.destination);
    // setRouteEndpointsFrom clears stops for new endpoints; the link's own
    // stops go back through the same provider (capped at [maxWaypoints]).
    read(waypointsProvider.notifier).state = List<LatLng>.unmodifiable(
      link.waypoints.take(maxWaypoints),
    );
    read(routeModeProvider.notifier).state = routeModeForLink(link.mode);
    read(selectedRouteIndexProvider.notifier).state = 0;
  }
}

/// Maps a parsed [LinkTravelMode] onto the app's route modes.
RouteMode routeModeForLink(LinkTravelMode mode) => switch (mode) {
      LinkTravelMode.drive => RouteMode.drive,
      LinkTravelMode.bike => RouteMode.bike,
      LinkTravelMode.foot => RouteMode.foot,
    };

/// Stable dedupe identity for [link] (structural, not object identity).
String appLinkKey(AppLink link) => switch (link) {
      JoinLink(:final code) => 'join:$code',
      PlaceLink(:final lat, :final lng, :final name) =>
        'place:$lat,$lng,${name ?? ''}',
      GeoLink(:final lat, :final lng, :final label) =>
        'geo:$lat,$lng,${label ?? ''}',
      RouteLink(
        :final origin,
        :final destination,
        :final waypoints,
        :final mode,
      ) =>
        'route:${origin.latitude},${origin.longitude}'
            '->${destination.latitude},${destination.longitude}'
            ':${waypoints.map((p) => '${p.latitude},${p.longitude}').join('|')}'
            ':${mode.name}',
    };

/// The app-wide router instance (dedupe window + cold-start pending link).
final deepLinkRouterProvider = Provider<DeepLinkRouter>((ref) {
  return DeepLinkRouter();
});

/// Subscribes the platform deep-link channel (app_links) and routes every
/// incoming URI ([DeepLinkRouter]) — warm links immediately, the cold-start
/// link on the first frame once the navigator exists.
///
/// [links] and [initialLink] are injectable so tests can drive links without
/// any platform channel; production leaves them null and uses app_links.
class DeepLinkHost extends ConsumerStatefulWidget {
  const DeepLinkHost({
    super.key,
    required this.child,
    this.links,
    this.initialLink,
  });

  final Widget child;
  final Stream<Uri>? links;
  final Future<Uri?> Function()? initialLink;

  @override
  ConsumerState<DeepLinkHost> createState() => _DeepLinkHostState();
}

class _DeepLinkHostState extends ConsumerState<DeepLinkHost> {
  StreamSubscription<Uri>? _subscription;

  @override
  void initState() {
    super.initState();
    _subscription = _links().listen(
      _onLink,
      onError: (Object _) {
        // Plugin/channel failure: links are a bonus, never a crash path.
      },
    );
    // Cold start: the VIEW intent that launched the app. Read after the first
    // frame so MaterialApp's navigator (appNavigatorKey) is mounted.
    WidgetsBinding.instance.addPostFrameCallback((_) => _handleColdStart());
  }

  Stream<Uri> _links() {
    final injected = widget.links;
    if (injected != null) return injected;
    try {
      return AppLinks().uriLinkStream;
    } catch (_) {
      return const Stream<Uri>.empty();
    }
  }

  Future<Uri?> _readInitialLink() async {
    final injected = widget.initialLink;
    if (injected != null) return injected();
    try {
      return await AppLinks().getInitialLink();
    } catch (_) {
      return null;
    }
  }

  void _onLink(Uri uri) {
    if (!mounted) return;
    final router = ref.read(deepLinkRouterProvider);
    router.handleUri(ref.read, uri);
    // A link may arrive before the first frame (navigator not mounted yet).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      router.flushPending(ref.read);
    });
  }

  Future<void> _handleColdStart() async {
    final router = ref.read(deepLinkRouterProvider);
    final uri = await _readInitialLink();
    if (!mounted || uri == null) return;
    router.handleUri(ref.read, uri);
    router.flushPending(ref.read);
  }

  @override
  void dispose() {
    _subscription?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
