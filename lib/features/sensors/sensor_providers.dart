import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import 'compass_fusion.dart';
import 'display_rotation.dart';
import 'sensor_models.dart';

/// Riverpod surface for the sensor layer (sensor parity, 2026-10-24).
///
/// Controllers write these; widgets and the tracking pipeline read them.
/// Every provider starts as "unknown" (`null` / default) and a missing sensor
/// simply never writes it — the UI must degrade honestly instead of showing a
/// fabricated heading/altitude (charter §3.2).
///
/// This file owns only the provider declarations so the compass controller
/// (`compass_controller.dart`) and the barometer controller
/// (`barometer_controller.dart`) can be developed independently.

/// Latest magnetic-north compass sample, or null until the first fix /
/// when the device has no usable compass.
final compassReadingProvider =
    StateProvider<CompassReading?>((ref) => null);

/// Latest coarse motion state from the accelerometer.
final motionStateProvider = StateProvider<MotionState>((ref) => MotionState.unknown);

/// Shared GPS-vs-compass blend state (learns the magnetic declination).
///
/// One instance for the app: the tracking pipeline feeds it on each accepted
/// fix (GPS course + compass sample), and the sensor sink feeds it at sensor
/// rate while stationary so the map arrow rotates *immediately* with the
/// device instead of waiting for the next GPS fix. Sharing the instance is
/// what lets both paths use the same learned offset.
final headingBlenderProvider = Provider<HeadingBlender>((ref) => HeadingBlender());

/// Latest raw barometer sample (pressure + relative altitude when known).
final barometerReadingProvider =
    StateProvider<BarometerReading?>((ref) => null);

/// Current barometric altitude in metres, **absolute** once the controller has
/// anchored the pressure baseline to a valid GPS altitude; null until then
/// (the relative pressure delta lives on [barometerReadingProvider]).
/// Never a fabricated altitude — no GPS baseline means no absolute value.
final myAltitudeMProvider = StateProvider<double?>((ref) => null);

/// Current display rotation in quarter turns (0=0°, 1=90°, 2=180°, 3=270°).
/// Written by the map shell from `View.of(context).display.rotation`; the
/// compass controller applies the correction so the map arrow points the
/// same way in landscape and portrait (Organic Maps / OsmAnd parity).
final displayRotationQuarterTurnsProvider = StateProvider<int>((ref) => 0);

/// Platform display-rotation source (channel; degrades to 0 off-device).
final displayRotationChannelProvider =
    Provider<DisplayRotationChannel>((ref) => const DisplayRotationChannel());

/// Which sensors this device exposes (written once by the sensor controller).
final sensorAvailabilityProvider =
    StateProvider<SensorAvailability>((ref) => const SensorAvailability());

/// True while the sensor controller is subscribed (device app active and the
/// map/guidance surface mounted). Widgets use this to avoid showing compass
/// chrome on devices/emulators where the streams never start.
final sensorsRunningProvider = StateProvider<bool>((ref) => false);
