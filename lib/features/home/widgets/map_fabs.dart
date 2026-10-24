import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:navora/features/home/providers/map_ui_providers.dart';
import 'package:navora/features/home/tracking/location_permission.dart';
import 'package:navora/features/navigation/route_providers.dart';
import 'package:navora/features/settings/settings_providers.dart';
import 'package:navora/features/settings/units.dart';
import 'package:url_launcher/url_launcher.dart';

/// Google Maps directions deep link for the default trip area (preserved
/// from pre-merge external navigation; in-app routing is now primary).
final directionsUri = Uri.parse(
  'https://www.google.com/maps/dir/?api=1&destination=$defaultMapCenterLat,$defaultMapCenterLng',
);

/// Directions link to ([destLat], [destLng]) from [origin].
Uri directionsUriTo(double destLat, double destLng, {LatLng? origin}) {
  final params = <String, String>{
    'api': '1',
    'destination': '$destLat,$destLng',
  };
  if (origin != null) {
    params['origin'] = '${origin.latitude},${origin.longitude}';
  }
  return Uri.https('www.google.com', '/maps/dir/', params);
}

/// Map floating actions: my-location + directions.
///
/// Location sets [mapFollowModeProvider] to [FollowMode.me]; when permission
/// is denied (or geolocator throws, e.g. offline/test env) a SnackBar
/// `Location off — showing trip area` is shown instead. Permanently denied
/// (`deniedForever`) adds a `Settings` action opening app settings.
/// Directions starts free in-app routing — nothing here ever opens an
/// external maps app.
class MapFabs extends ConsumerWidget {
  const MapFabs({super.key});

  /// Bounded by [locationTimeout]: a hung location stack (or test env with
  /// no geolocator plugin) falls through to the denied SnackBar, never a
  /// dead button or a crash.
  static const locationTimeout = Duration(seconds: 3);

  Future<LocationPermission> _permission() async {
    try {
      return await requestPermissionOnce().timeout(
        locationTimeout,
        onTimeout: () => LocationPermission.denied,
      );
    } catch (_) {
      return LocationPermission.denied;
    }
  }

  Future<void> _locate(BuildContext context, WidgetRef ref) async {
    try {
      final permission = await _permission();
      if (permission == LocationPermission.deniedForever) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: const Text('Location off — showing trip area'),
              action: SnackBarAction(
                label: 'Settings',
                onPressed: () {
                  Geolocator.openAppSettings();
                },
              ),
            ),
          );
        }
        return;
      }
      if (permission == LocationPermission.denied) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Location off — showing trip area'),
            ),
          );
        }
        return;
      }
      // Permission granted: read the real GPS fix (bounded — a hung stack
      // falls through to the SnackBar, never a dead button or stale map).
      try {
        final pos = await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.high,
          ),
        ).timeout(
          locationTimeout,
          onTimeout: () => throw TimeoutException('location fix timed out'),
        );
        ref.read(myPositionProvider.notifier).state =
            LatLng(pos.latitude, pos.longitude);
        ref.read(myAccuracyMProvider.notifier).state =
            pos.accuracy > 0 ? pos.accuracy : null;
        // Heading is meaningful only while moving — stationary fixes report
        // stale/zero bearings, so the wedge hides (Google Maps behaviour).
        // Same rule for speed: the drive camera holds zoom while stopped.
        ref.read(myHeadingDegProvider.notifier).state =
            pos.speed > 1 ? pos.heading : null;
        ref.read(mySpeedMpsProvider.notifier).state =
            pos.speed > 1 ? pos.speed : null;
        ref.read(mapFollowModeProvider.notifier).state = FollowMode.me;
      } catch (_) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Location off — showing trip area'),
            ),
          );
        }
      }
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Location off — showing trip area')),
        );
      }
    }
  }

  /// Starts free in-app routing (OSRM, no keys, never leaves the app).
  ///
  /// Destination prefers the pinned search result, else the default trip
  /// area; origin is the last GPS fix when known, else the trip area.
  /// Enables follow-me; never throws.
  void _directions(WidgetRef ref) {
    const fallback =
        LatLng(defaultMapCenterLat, defaultMapCenterLng);
    final focus = ref.read(searchFocusProvider);
    setRouteEndpoints(
      ref,
      ref.read(myPositionProvider) ?? fallback,
      focus != null ? LatLng(focus.lat, focus.lng) : fallback,
    );
    ref.read(routeNoticeProvider.notifier).state = null;
    ref.read(navigatingProvider.notifier).state = true;
    ref.read(mapFollowModeProvider.notifier).state = FollowMode.me;
  }

  /// Preserved external Google Maps fallback (pre-merge behavior).
  ///
  /// Not wired to UI — in-app routing via [_directions] is primary.
  /// Kept so the deep-link helpers stay tested/usable.
  Future<void> openExternalDirections(WidgetRef ref) async {
    try {
      final focus = ref.read(searchFocusProvider);
      final origin = ref.read(myPositionProvider);
      final uri = focus != null
          ? directionsUriTo(focus.lat, focus.lng, origin: origin)
          : origin != null
              ? directionsUriTo(
                  defaultMapCenterLat, defaultMapCenterLng, origin: origin)
              : directionsUri;
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      // Offline / no handler: stay on the map, never crash.
    }
  }

  /// White circular Maps-style control with a 48dp hit box.
  Widget _control({
    required String label,
    required IconData icon,
    required VoidCallback? onPressed,
    String? heroTag,
    String? tooltip,
    bool? toggled,
  }) {
    final button = FloatingActionButton.small(
      heroTag: heroTag,
      backgroundColor: Colors.white,
      foregroundColor: const Color(0xFF5F6368),
      elevation: 2,
      onPressed: onPressed,
      child: Icon(icon),
    );
    final labeled = Semantics(
      label: label,
      button: true,
      toggled: toggled,
      child: button,
    );
    final boxed = ConstrainedBox(
      constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
      child: Center(child: labeled),
    );
    if (tooltip == null) return boxed;
    return Tooltip(message: tooltip, child: boxed);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Google Maps: once guiding, the directions entry disappears and the
    // right side becomes the drive stack (mic/search parked with
    // tooltips, sound toggle, compass reset, recenter).
    final navigating = ref.watch(navigatingProvider);
    final muted = ref.watch(mapMutedProvider);
    // W2-2: compass reset can be hidden by the settings row (Organic Maps
    // keeps the compass optional); defaults on so explore behaviour is
    // unchanged.
    final compassEnabled = ref.watch(
      settingsProvider.select((settings) => settings.compassEnabled),
    );
    if (!navigating) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _control(
            label: 'My location',
            icon: Icons.my_location,
            heroTag: 'my-location',
            onPressed: () => _locate(context, ref),
          ),
          const SizedBox(height: 12),
          ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            child: Center(
              child: Semantics(
                label: 'Get directions',
                button: true,
                child: FloatingActionButton(
                  heroTag: 'get-directions',
                  backgroundColor: const Color(0xFF1A73E8),
                  foregroundColor: Colors.white,
                  elevation: 2,
                  onPressed: () => _directions(ref),
                  child: const Icon(Icons.directions),
                ),
              ),
            ),
          ),
        ],
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _control(
          label: 'Voice search',
          icon: Icons.mic,
          heroTag: 'voice-search',
          tooltip: 'Voice guidance coming soon',
          onPressed: null,
        ),
        const SizedBox(height: 12),
        _control(
          label: 'Search along route',
          icon: Icons.search,
          heroTag: 'route-search',
          tooltip: 'Search along route coming soon',
          onPressed: null,
        ),
        const SizedBox(height: 12),
        _control(
          label: 'Report',
          icon: Icons.add_circle_outline,
          heroTag: 'report',
          onPressed: () => ReportSheet.show(context),
        ),
        const SizedBox(height: 12),
        _control(
          label: muted ? 'Unmute voice' : 'Mute voice',
          icon: muted ? Icons.volume_off : Icons.volume_up,
          heroTag: 'sound-toggle',
          // W1-4: the toggle state is exposed to screen readers; the voice
          // host honours the same flag (mute flushes active speech).
          toggled: muted,
          onPressed: () =>
              ref.read(mapMutedProvider.notifier).state = !muted,
        ),
        if (compassEnabled) ...[
          const SizedBox(height: 12),
          _control(
            label: 'Reset north',
            icon: Icons.explore,
            heroTag: 'compass-reset',
            onPressed: () =>
                ref.read(compassResetNonceProvider.notifier).state++,
          ),
        ],
        const SizedBox(height: 12),
        _control(
          label: 'My location',
          icon: Icons.my_location,
          heroTag: 'my-location',
          onPressed: () => _locate(context, ref),
        ),
      ],
    );
  }
}

/// Road-report stub sheet for the drive stack (Maps `Add a report`).
///
/// Stable entry point for Task 4 (which wires the `Add a report` menu row
/// to this sheet — reuse it, don't build a second sheet):
///
/// ```dart
/// ReportSheet.show(context);
/// ```
///
/// Rows (Crash / Hazard / Traffic) write a debug log and confirm with a
/// SnackBar `Report noted — coming soon`. Full reporting lands later.
class ReportSheet extends StatelessWidget {
  const ReportSheet({super.key});

  /// Opens the report stub in a modal bottom sheet. Never throws.
  static Future<void> show(BuildContext context) {
    try {
      return showModalBottomSheet<void>(
        context: context,
        builder: (_) => const ReportSheet(),
      );
    } catch (_) {
      return Future.value();
    }
  }

  void _report(BuildContext context, String kind) {
    debugPrint('report: $kind');
    Navigator.of(context).pop();
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Report noted — coming soon')),
    );
  }

  Widget _row(BuildContext context, {required String kind, required IconData icon}) {
    return Semantics(
      label: 'Report $kind',
      button: true,
      // Explicit 48dp floor — ListTile's default height alone is not a
      // guaranteed minimum hit box.
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: ListTile(
          minVerticalPadding: 12,
          leading: Icon(icon),
          title: Text(kind),
          onTap: () => _report(context, kind),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _row(context, kind: 'Crash', icon: Icons.car_crash_outlined),
          _row(context, kind: 'Hazard', icon: Icons.warning_amber_outlined),
          _row(context, kind: 'Traffic', icon: Icons.traffic_outlined),
        ],
      ),
    );
  }
}

/// GPS speed pill for drive mode (bottom-start, Maps position).
///
/// Always on while guiding: null/unknown speed renders `0 km/h` (Maps
/// standstill behavior). Hidden only when not navigating. One Text widget
/// so readers and tests see `42 km/h` verbatim.
class NavSpeedPill extends ConsumerWidget {
  const NavSpeedPill({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final navigating = ref.watch(navigatingProvider);
    final speed = ref.watch(mySpeedMpsProvider);
    // W2-2: units come from the settings' single distance formatter; the
    // metric default keeps the historical `42 km/h` wording.
    final formatter = ref.watch(distanceFormatterProvider);
    // Google Maps: the speed circle stays on for the whole drive, showing
    // `0 km/h` at standstill (evidence maps-active3.png) — it hides only
    // when not navigating (explore behavior unchanged).
    if (!navigating) return const SizedBox.shrink();
    final speedLabel = formatter.formatSpeed(speed ?? 0);
    final unitWords = formatter.unitSystem == UnitSystem.metric
        ? 'kilometres per hour'
        : 'miles per hour';
    return Semantics(
      label: 'Current speed $speedLabel $unitWords',
      excludeSemantics: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(20),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withAlpha(40),
              blurRadius: 8,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Text(
          speedLabel,
          style: const TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.w700,
            color: Color(0xFF202124),
          ),
        ),
      ),
    );
  }
}
