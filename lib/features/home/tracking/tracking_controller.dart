import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:navora/features/home/providers/map_ui_providers.dart';
import 'package:navora/features/home/tracking/fix_throttle.dart';
import 'package:navora/features/navigation/drive_camera.dart'
    show courseMadeGood;
import 'package:navora/features/sensors/compass_controller.dart';
import 'package:navora/features/sensors/compass_fusion.dart';
import 'package:navora/features/sensors/sensor_models.dart';
import 'package:navora/features/sensors/sensor_providers.dart';

/// Throttled live-GPS writer owned by [MapShell] lifecycle.
///
/// [start] is idempotent (second call returns true without re-subscribing)
/// and returns false — without throwing — when permission is unavailable
/// or the stream errors. Silent by default: only `checkPermission`, never
/// `requestPermission`, never a prompt without a user tap — the caller
/// ignores a silent `false`. Pass `interactive: true` from an explicit
/// user gesture (e.g. a location button) to allow `requestPermission`;
/// the caller then shows the `Location off` SnackBar on `false`.
/// [stop] cancels the stream; safe to call idle.
///
/// The first fix after [start] still drops `accuracy > 50m`; later fixes
/// pass through [acceptFix]. The OS-level `distanceFilter: 15` pre-filter
/// matches the 15m throttle constant. Heading follows the unchanged rule:
/// `speed > 1` else null.
class TrackingController {
  StreamSubscription<Position>? _sub;
  Position? _lastFix;
  DateTime? _lastTime;

  /// Compass sensor controller started/stopped with the GPS stream (same
  /// Explore + resumed gate, audit §6.13).
  CompassController? _compass;

  /// GPS-vs-compass blend state (learns the magnetic declination).
  ///
  /// Resolved from [headingBlenderProvider] so the sensor sink shares the same
  /// learned offset: the sink publishes a fused heading at sensor rate while
  /// stationary, and the fix-time blend here owns the moving case.
  HeadingBlender? _blender;

  bool get isTracking => _sub != null;

  Future<bool> start(WidgetRef ref, {bool interactive = false}) async {
    if (_sub != null) return true;
    try {
      final permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied && interactive) {
        final requested = await Geolocator.requestPermission();
        if (requested == LocationPermission.denied ||
            requested == LocationPermission.deniedForever) {
          return false;
        }
      } else if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        return false;
      }
      // Sensors share the tracking lifecycle: compass/motion only run while
      // the map is the active surface, so no background sensor drain.
      _startCompass(ref);
      const settings = LocationSettings(
        accuracy: LocationAccuracy.high,
        distanceFilter: 15,
      );
      _sub = Geolocator.getPositionStream(locationSettings: settings).listen(
        (pos) => _onFix(ref, pos, DateTime.now()),
        onError: (_) => unawaited(stop()),
      );
      return true;
    } catch (_) {
      await stop();
      return false;
    }
  }

  void _onFix(WidgetRef ref, Position pos, DateTime now) {
    final last = _lastFix;
    final lastTime = _lastTime;
    if (last == null || lastTime == null) {
      // No baseline: publish unless the fix itself is too poor.
      if (pos.accuracy > 50) return;
    } else {
      final distM = Geolocator.distanceBetween(
        last.latitude,
        last.longitude,
        pos.latitude,
        pos.longitude,
      );
      final dtSec = now.difference(lastTime).inMilliseconds / 1000.0;
      if (!acceptFix(
        distM: distM,
        dtSec: dtSec,
        accuracyM: pos.accuracy,
        speedMps: pos.speed,
      )) {
        return;
      }
    }
    _lastFix = pos;
    _lastTime = now;
    final fix = LatLng(pos.latitude, pos.longitude);
    ref.read(myPositionProvider.notifier).state = fix;
    ref.read(myAccuracyMProvider.notifier).state =
        pos.accuracy > 0 ? pos.accuracy : null;
    // GPS altitude for later barometer baselines. Sane-range filtered: an
    // impossible sentinel value is published as unknown, never fabricated.
    ref.read(myGpsAltitudeMProvider.notifier).state =
        gpsAltitudeM(pos.altitude);
    // Fused heading: the GPS course (true north) wins while moving; the fused
    // compass (+ learned declination) wins while stationary/slow so the map's
    // blue arrow/chevron keeps pointing where the device faces when stopped.
    // The chevron reads myHeadingDegProvider — no map-side change needed.
    final lastLatLng = last == null
        ? null
        : LatLng(last.latitude, last.longitude);
    _blender ??= ref.read(headingBlenderProvider);
    final blended = resolveHeadingForFix(
      blender: _blender!,
      speedMps: pos.speed,
      gpsHeadingDeg: pos.heading,
      compassReading: ref.read(compassReadingProvider),
      motionState: ref.read(motionStateProvider),
      lastFix: lastLatLng,
      fix: fix,
    );
    ref.read(myHeadingDegProvider.notifier).state = blended.headingDeg;
    // DEBUG-only, change-throttled: one [Navora:sensors] line for emulator
    // verification via 'adb logcat | grep Navora:sensors'.
    ref.read(sensorDebugLoggerProvider).update(fusedDeg: blended.headingDeg);
    // Same rule for speed: the drive camera holds zoom and the speed
    // badge hides while stopped (Google Maps behaviour).
    ref.read(mySpeedMpsProvider.notifier).state =
        pos.speed > 1 ? pos.speed : null;
  }

  /// Starts the compass sensor controller alongside GPS tracking (idempotent,
  /// never throws: a missing plugin/sensor only flips availability flags).
  void _startCompass(WidgetRef ref) {
    if (_compass != null) return;
    try {
      final controller = ref.read(compassControllerProvider);
      _compass = controller;
      controller.start();
    } catch (_) {
      _compass = null;
    }
  }

  Future<void> stop() async {
    await _sub?.cancel();
    _sub = null;
    _lastFix = null;
    _lastTime = null;
    _blender?.reset();
    _blender = null;
    final compass = _compass;
    _compass = null;
    if (compass != null) {
      await compass.stop();
    }
  }
}

/// Sane-range filter for GPS altitude (metres).
///
/// Geolocator always returns a number, but values outside this range are
/// unknown/sentinel values — they are NOT published as an altitude (no
/// fabricated elevation data). [-1000, 9000] m covers the Dead Sea shore to
/// the Everest summit.
double? gpsAltitudeM(double? altitudeM) {
  if (altitudeM == null || !altitudeM.isFinite) return null;
  if (altitudeM < -1000 || altitudeM > 9000) return null;
  return altitudeM;
}

/// Heading for one accepted GPS fix: GPS course vs fused compass.
///
/// Pure decision used by [TrackingController._onFix] (testable without the
/// geolocator plugin). The GPS course from the fix is trusted at real speed;
/// the displacement-derived course-made-good is a hint at slow/no-GPS-heading
/// speeds, and the blender lets the fused compass win when stopped.
HeadingBlendResult resolveHeadingForFix({
  required HeadingBlender blender,
  required double speedMps,
  required double? gpsHeadingDeg,
  required CompassReading? compassReading,
  required MotionState motionState,
  required LatLng? lastFix,
  required LatLng fix,
}) {
  final speed = speedMps.isFinite ? speedMps : 0.0;
  double? gpsCourse;
  if (speed > 1 && gpsHeadingDeg != null && gpsHeadingDeg.isFinite) {
    gpsCourse = gpsHeadingDeg;
  } else {
    gpsCourse = courseMadeGood(lastFix, fix);
  }
  return blender.update(
    sensorMagHeadingDeg: compassReading?.headingDeg,
    gpsCourseTrueDeg: gpsCourse,
    speedMps: speed,
    motion: motionState,
  );
}
