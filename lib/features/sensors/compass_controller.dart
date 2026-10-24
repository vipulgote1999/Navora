import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sensors_plus/sensors_plus.dart';

import 'package:navora/features/home/providers/map_ui_providers.dart';

import 'compass_fusion.dart';
import 'sensor_models.dart';
import 'sensor_providers.dart';

/// Raw accelerometer sample (m/s², gravity included) in device coordinates.
class AccelSample {
  const AccelSample(this.x, this.y, this.z, this.at);

  final double x;
  final double y;
  final double z;
  final DateTime at;
}

/// Raw magnetometer sample (µT) in device coordinates.
class MagSample {
  const MagSample(this.x, this.y, this.z, this.at);

  final double x;
  final double y;
  final double z;
  final DateTime at;
}

/// Raw gyroscope sample (rad/s, z axis = out of the screen).
class GyroSample {
  const GyroSample(this.z, this.at);

  final double z;
  final DateTime at;
}

/// Injectable raw sensor stream seam (production = sensors_plus, fake in
/// tests). Keeping the plugin behind this interface is what makes the
/// controller unit-testable and keeps platform failures contained.
abstract class SensorStreams {
  Stream<AccelSample> get accelerometer;
  Stream<MagSample> get magnetometer;
  Stream<GyroSample> get gyroscope;
}

/// Production sensors_plus streams, capped at ~20 Hz (50 ms) — the compass
/// does not need 100+ Hz, and the lower rate protects battery and jank.
class SensorsPlusStreams implements SensorStreams {
  const SensorsPlusStreams({
    this.samplingPeriod = const Duration(milliseconds: 50),
  });

  final Duration samplingPeriod;

  @override
  Stream<AccelSample> get accelerometer =>
      accelerometerEventStream(samplingPeriod: samplingPeriod)
          .map((event) => AccelSample(event.x, event.y, event.z, DateTime.now()));

  @override
  Stream<MagSample> get magnetometer =>
      magnetometerEventStream(samplingPeriod: samplingPeriod)
          .map((event) => MagSample(event.x, event.y, event.z, DateTime.now()));

  @override
  Stream<GyroSample> get gyroscope =>
      gyroscopeEventStream(samplingPeriod: samplingPeriod)
          .map((event) => GyroSample(event.z, DateTime.now()));
}

/// Write-only sink for the provider surface, so the controller can be driven
/// from a unit test without a Riverpod container.
abstract class SensorSink {
  void writeCompassReading(CompassReading? reading);
  void writeMotionState(MotionState state);
  void writeAvailability(SensorAvailability availability);
  void writeRunning(bool running);

  /// Stationary-only fused heading update at sensor rate.
  ///
  /// Called on every emitted compass sample; the production sink decides
  /// whether the device is actually stationary (it reads the live speed) and
  /// publishes the fused heading so the map arrow rotates immediately instead
  /// of waiting for the next GPS fix. A no-op sink is valid in tests.
  void writeStationaryHeading(CompassReading? reading);
}

/// Production sink: writes the sensor providers.
class RiverpodSensorSink implements SensorSink {
  RiverpodSensorSink(this._ref);

  final Ref _ref;

  @override
  void writeCompassReading(CompassReading? reading) {
    _ref.read(compassReadingProvider.notifier).state = reading;
  }

  @override
  void writeMotionState(MotionState state) {
    _ref.read(motionStateProvider.notifier).state = state;
  }

  @override
  void writeAvailability(SensorAvailability availability) {
    _ref.read(sensorAvailabilityProvider.notifier).state = availability;
  }

  @override
  void writeRunning(bool running) {
    _ref.read(sensorsRunningProvider.notifier).state = running;
  }

  /// Publishes the fused stationary heading at sensor rate.
  ///
  /// Skipped while a real GPS speed says "moving": the tracking pipeline owns
  /// the heading then (true-north GPS course), and racing it would jitter the
  /// arrow. The same shared [HeadingBlender] learns the declination on fixes,
  /// so this stationary value already carries the learned offset.
  @override
  void writeStationaryHeading(CompassReading? reading) {
    if (reading == null) return;
    final speed = _ref.read(mySpeedMpsProvider);
    if (speed != null && speed.isFinite && speed >= 1.5) return;
    final fused = _ref
        .read(headingBlenderProvider)
        .stationaryHeadingDeg(reading.headingDeg);
    if (fused == null) return;
    _ref.read(myHeadingDegProvider.notifier).state = fused;
    _ref.read(sensorDebugLoggerProvider).update(fusedDeg: fused);
  }
}

/// DEBUG-ONLY, change-throttled sensor log for device verification.
///
/// The Lead verifies sensor wiring on the emulator with
/// `adb logcat | grep Navora:sensors`, so this emits one combined line
/// (`[Navora:sensors] compass=123.4 acc=high motion=stationary fused=120.0`)
/// at most once per [minInterval] and only when a value changed meaningfully.
/// Wrapped in [kDebugMode]: release builds never print (and the strings are
/// never shipped as user-visible data).
class SensorDebugLogger {
  SensorDebugLogger({
    DateTime Function()? clock,
    this.minInterval = const Duration(seconds: 1),
    this.changeThresholdDeg = 2,
    void Function(String message)? log,
  })  : _clock = clock ?? DateTime.now,
        _log = log ?? debugPrint;

  static const String prefix = '[Navora:sensors]';

  final Duration minInterval;
  final double changeThresholdDeg;
  final DateTime Function() _clock;
  final void Function(String message) _log;

  double? _compassDeg;
  CompassAccuracy? _accuracy;
  MotionState _motion = MotionState.unknown;
  double? _fusedDeg;

  bool _hasLogged = false;
  DateTime? _lastLoggedAt;
  double? _lastLoggedCompassDeg;
  double? _lastLoggedFusedDeg;
  CompassAccuracy? _lastLoggedAccuracy;
  MotionState _lastLoggedMotion = MotionState.unknown;

  bool _hasAvailability = false;
  SensorAvailability? _lastAvailability;

  /// Merges new values and emits the combined line when it is due.
  void update({
    double? compassDeg,
    CompassAccuracy? accuracy,
    MotionState? motion,
    double? fusedDeg,
  }) {
    if (!kDebugMode) return;
    if (compassDeg != null && compassDeg.isFinite) {
      _compassDeg = normalizeHeadingDeg(compassDeg);
    }
    if (accuracy != null) _accuracy = accuracy;
    if (motion != null) _motion = motion;
    if (fusedDeg != null && fusedDeg.isFinite) {
      _fusedDeg = normalizeHeadingDeg(fusedDeg);
    }

    final significant = !_hasLogged ||
        _accuracy != _lastLoggedAccuracy ||
        _motion != _lastLoggedMotion ||
        _headingChanged(_lastLoggedCompassDeg, _compassDeg) ||
        _headingChanged(_lastLoggedFusedDeg, _fusedDeg);
    if (!significant) return;

    final now = _clock();
    if (_hasLogged && now.difference(_lastLoggedAt!) < minInterval) return;

    _hasLogged = true;
    _lastLoggedAt = now;
    _lastLoggedCompassDeg = _compassDeg;
    _lastLoggedFusedDeg = _fusedDeg;
    _lastLoggedAccuracy = _accuracy;
    _lastLoggedMotion = _motion;
    _log('$prefix compass=${_formatDeg(_compassDeg)} '
        'acc=${_accuracy?.name ?? 'unknown'} '
        'motion=${_motion.name} '
        'fused=${_formatDeg(_fusedDeg)}');
  }

  /// Logs the device capability once (and again only if it changes).
  void availability(SensorAvailability availability) {
    if (!kDebugMode) return;
    if (_hasAvailability && _sameAvailability(_lastAvailability!, availability)) {
      return;
    }
    _hasAvailability = true;
    _lastAvailability = availability;
    _log('$prefix availability compass=${availability.compass} '
        'accel=${availability.accelerometer} '
        'gyro=${availability.gyroscope} '
        'baro=${availability.barometer}');
  }

  bool _headingChanged(double? previous, double? next) {
    if (previous == null && next == null) return false;
    if (previous == null || next == null) return true;
    return headingDeltaDeg(previous, next).abs() >= changeThresholdDeg;
  }

  static bool _sameAvailability(
    SensorAvailability a,
    SensorAvailability b,
  ) =>
      a.compass == b.compass &&
      a.accelerometer == b.accelerometer &&
      a.gyroscope == b.gyroscope &&
      a.barometer == b.barometer;

  static String _formatDeg(double? value) =>
      value == null ? 'unknown' : value.toStringAsFixed(1);
}

/// Owns the compass sensor subscriptions for the app (lifecycle owner).
///
/// Started/stopped by the tracking pipeline (same Explore+resumed gate as GPS,
/// audit §6.13). Writes [compassReadingProvider], [motionStateProvider],
/// [sensorAvailabilityProvider] and [sensorsRunningProvider]; a stream error or
/// missing sensor only flips capability flags and never throws.
class CompassController {
  CompassController({
    required this.streams,
    required this.sink,
    this.rotationQuarterTurns,
    DateTime Function()? clock,
    SensorDebugLogger? debugLogger,
    this.minEmitInterval = const Duration(milliseconds: 50),
    this.emaAlpha = 0.25,
    MotionDetector? motionDetector,
    GyroAssist? gyroAssist,
  })  : _clock = clock ?? DateTime.now,
        _debugLog = debugLogger,
        _motion = motionDetector ?? MotionDetector(),
        _gyro = gyroAssist ?? GyroAssist();

  final SensorStreams streams;
  final SensorSink sink;

  /// Display rotation quarter-turns provider (0..3); applied to the
  /// device-frame compass azimuth so landscape/portrait agree.
  final int Function()? rotationQuarterTurns;

  /// Minimum spacing between compass writes (rate cap, ~20 Hz by default).
  final Duration minEmitInterval;

  /// Wrap-aware smoothing of raw tilt-compensated headings.
  final double emaAlpha;

  final DateTime Function() _clock;
  final SensorDebugLogger? _debugLog;
  final MotionDetector _motion;
  final GyroAssist _gyro;

  StreamSubscription<AccelSample>? _accelSub;
  StreamSubscription<MagSample>? _magSub;
  StreamSubscription<GyroSample>? _gyroSub;

  AccelSample? _lastAccel;
  MagSample? _lastMag;
  double? _headingDeg;
  CompassAccuracy _accuracy = CompassAccuracy.unreliable;
  DateTime? _lastEmitAt;
  DateTime? _lastHeadingAt;

  bool _running = false;
  int _activeStreams = 0;
  bool _accelOk = false;
  bool _magOk = false;
  bool _gyroOk = false;

  bool get isRunning => _running;

  /// Subscribes to the available sensor streams. Idempotent.
  void start() {
    if (_running) return;
    _running = true;

    try {
      _accelSub = streams.accelerometer.listen(
        _onAccel,
        onError: (Object _) => _onStreamError(SensorKind.accelerometer),
        cancelOnError: true,
      );
      _accelOk = true;
      _activeStreams += 1;
    } catch (_) {
      _accelOk = false;
    }
    try {
      _magSub = streams.magnetometer.listen(
        _onMag,
        onError: (Object _) => _onStreamError(SensorKind.magnetometer),
        cancelOnError: true,
      );
      _magOk = true;
      _activeStreams += 1;
    } catch (_) {
      _magOk = false;
    }
    try {
      _gyroSub = streams.gyroscope.listen(
        _onGyro,
        onError: (Object _) => _onStreamError(SensorKind.gyroscope),
        cancelOnError: true,
      );
      _gyroOk = true;
      _activeStreams += 1;
    } catch (_) {
      _gyroOk = false;
    }

    // Honest capability report: a sensor is only "available" when its stream
    // attached; the compass additionally needs both accelerometer+mag.
    _writeAvailability();
    if (_activeStreams == 0) {
      _running = false;
      sink.writeRunning(false);
      return;
    }
    sink.writeRunning(true);
  }

  /// Cancels the subscriptions and clears transient state.
  Future<void> stop() async {
    final subscriptions = <StreamSubscription<Object?>?>[
      _accelSub,
      _magSub,
      _gyroSub,
    ];
    _accelSub = null;
    _magSub = null;
    _gyroSub = null;
    for (final subscription in subscriptions) {
      try {
        await subscription?.cancel();
      } catch (_) {
        // A dying stream must never throw on teardown.
      }
    }
    _lastAccel = null;
    _lastMag = null;
    _headingDeg = null;
    _accuracy = CompassAccuracy.unreliable;
    _lastEmitAt = null;
    _lastHeadingAt = null;
    _activeStreams = 0;
    _accelOk = false;
    _magOk = false;
    _gyroOk = false;
    _motion.reset();
    _gyro.reset();
    if (_running) {
      _running = false;
      sink.writeRunning(false);
    }
  }

  void _onAccel(AccelSample sample) {
    _lastAccel = sample;
    final magnitude = math.sqrt(
      sample.x * sample.x + sample.y * sample.y + sample.z * sample.z,
    );
    final previous = _motion.state;
    final next = _motion.add(magnitude);
    if (next != previous) {
      sink.writeMotionState(next);
      _debugLog?.update(motion: next);
    }
    _recomputeHeading();
  }

  void _onMag(MagSample sample) {
    _lastMag = sample;
    _recomputeHeading();
  }

  void _onGyro(GyroSample sample) {
    final base = _headingDeg;
    final lastAt = _lastHeadingAt;
    if (base == null || lastAt == null) return;
    final now = _clock();
    if (_withinEmitInterval(now)) return;
    final dtSec = now.difference(lastAt).inMicroseconds / 1e6;
    final assisted = _gyro.integrate(
      headingDeg: base,
      gyroZRadps: sample.z,
      dtSec: dtSec,
    );
    if (assisted == null) return;
    _headingDeg = assisted;
    _lastEmitAt = now;
    _lastHeadingAt = now;
    final reading =
        CompassReading(headingDeg: assisted, at: now, accuracy: _accuracy);
    sink.writeCompassReading(reading);
    // Sensor-rate fused heading while stationary: the map arrow must rotate
    // with the device immediately, not only on the next GPS fix.
    sink.writeStationaryHeading(reading);
    _debugLog?.update(compassDeg: assisted, accuracy: _accuracy);
  }

  void _recomputeHeading() {
    final accel = _lastAccel;
    final mag = _lastMag;
    if (accel == null || mag == null) return;
    final raw = tiltCompensatedHeadingDeg(
      ax: accel.x,
      ay: accel.y,
      az: accel.z,
      mx: mag.x,
      my: mag.y,
      mz: mag.z,
    );
    if (raw == null) return;
    final now = _clock();
    if (_withinEmitInterval(now)) return;
    final corrected = correctCompassAzimuthForDisplayRotation(
      raw,
      rotationQuarterTurns?.call() ?? 0,
    );
    _headingDeg = circularEmaDeg(_headingDeg, corrected, alpha: emaAlpha);
    _accuracy = _accuracyForField(mag);
    _lastEmitAt = now;
    _lastHeadingAt = now;
    final reading =
        CompassReading(headingDeg: _headingDeg!, at: now, accuracy: _accuracy);
    sink.writeCompassReading(reading);
    // Sensor-rate fused heading while stationary (see writeStationaryHeading).
    sink.writeStationaryHeading(reading);
    _debugLog?.update(compassDeg: _headingDeg, accuracy: _accuracy);
  }

  bool _withinEmitInterval(DateTime now) {
    final last = _lastEmitAt;
    if (last == null) return false;
    return now.isBefore(last.add(minEmitInterval));
  }

  /// Field-strength plausibility -> accuracy hint (no fabricated calibration:
  /// an out-of-range field is reported as low/unreliable so the UI can hint).
  static CompassAccuracy _accuracyForField(MagSample mag) {
    final strength =
        math.sqrt(mag.x * mag.x + mag.y * mag.y + mag.z * mag.z);
    if (!strength.isFinite) return CompassAccuracy.unreliable;
    if (strength >= 20 && strength <= 80) return CompassAccuracy.high;
    if (strength >= 10 && strength <= 120) return CompassAccuracy.medium;
    return CompassAccuracy.low;
  }

  void _onStreamError(SensorKind kind) {
    _activeStreams = math.max(0, _activeStreams - 1);
    switch (kind) {
      case SensorKind.accelerometer:
        _accelOk = false;
      case SensorKind.magnetometer:
        _magOk = false;
      case SensorKind.gyroscope:
        _gyroOk = false;
    }
    _writeAvailability();
    if (_activeStreams == 0) {
      unawaited(stop());
    }
  }

  void _writeAvailability() {
    final availability = SensorAvailability(
      compass: _accelOk && _magOk,
      accelerometer: _accelOk,
      gyroscope: _gyroOk,
      // Barometer capability is owned by the barometer controller (task-21).
      barometer: false,
    );
    sink.writeAvailability(availability);
    _debugLog?.availability(availability);
  }
}

/// Which raw stream failed (availability bookkeeping).
enum SensorKind { accelerometer, magnetometer, gyroscope }

/// Raw stream source (tests override with fakes; production = sensors_plus).
final sensorStreamsProvider = Provider<SensorStreams>((ref) {
  return const SensorsPlusStreams();
});

/// Shared debug logger (one combined line per meaningful change).
final sensorDebugLoggerProvider = Provider<SensorDebugLogger>((ref) {
  return SensorDebugLogger();
});

/// Compass lifecycle owner. Started/stopped by the tracking pipeline.
final compassControllerProvider = Provider<CompassController>((ref) {
  final controller = CompassController(
    streams: ref.watch(sensorStreamsProvider),
    sink: RiverpodSensorSink(ref),
    debugLogger: ref.watch(sensorDebugLoggerProvider),
    rotationQuarterTurns: () =>
        ref.read(displayRotationQuarterTurnsProvider),
  );
  ref.onDispose(() {
    unawaited(controller.stop());
  });
  return controller;
});

/// True when the last compass sample is unreliable/low accuracy — the UI may
/// hint "move in a figure-8 to calibrate". Never a SnackBar; a quiet chip or
/// nothing at all is acceptable.
final compassNeedsCalibrationProvider = Provider<bool>((ref) {
  final reading = ref.watch(compassReadingProvider);
  if (reading == null) return false;
  return reading.accuracy == CompassAccuracy.unreliable ||
      reading.accuracy == CompassAccuracy.low;
});
