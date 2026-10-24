import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:navora/features/home/providers/map_ui_providers.dart';
import 'package:sensors_plus/sensors_plus.dart';

import 'barometer.dart';
import 'sensor_models.dart';
import 'sensor_providers.dart';

/// Pressure (hPa) source. Production uses sensors_plus; tests inject a
/// controlled stream so no platform channel ever runs.
typedef BarometerPressureStream = Stream<double> Function();

/// Minimum interval between provider writes (~2 Hz) — bounds UI rebuilds while
/// keeping the altitude fresh enough for per-fix track samples.
const Duration barometerWriteInterval = Duration(milliseconds: 500);

/// Debug-log throttle: at most one [Navora:sensors] line per second.
const Duration barometerLogInterval = Duration(seconds: 1);

/// Meaningful-change gate for the debug log (metres of absolute altitude).
const double barometerLogDeltaM = 1.0;

/// Production barometer stream: Android pressure sensor in hPa.
Stream<double> productionBarometerPressureStream() {
  return barometerEventStream(samplingPeriod: SensorInterval.normalInterval)
      .map((event) => event.pressure);
}

/// Owns the barometer subscription and translates pressure into honest
/// altitude providers.
///
/// Lifecycle: [start] subscribes while the map surface is mounted, [stop]
/// cancels. A device without a barometer delivers a stream error (or nothing):
/// availability stays/becomes false, no provider values are written and
/// nothing throws — the UI degrades honestly (charter §3.3).
class BarometerController {
  BarometerController({
    BarometerPressureStream? source,
    DateTime Function()? clock,
    RelativeAltitudeTracker? tracker,
  })  : _source = source ?? productionBarometerPressureStream,
        _clock = clock ?? DateTime.now,
        tracker = tracker ?? RelativeAltitudeTracker();

  final BarometerPressureStream _source;
  final DateTime Function() _clock;

  /// Pure math: calibrated on the first sample, exposed for tests/diagnostics.
  final RelativeAltitudeTracker tracker;

  ProviderContainer? _container;
  StreamSubscription<double>? _subscription;
  bool _running = false;
  bool _hasBarometer = false;
  DateTime? _lastWriteAt;
  double? _lastWrittenAltitude;
  DateTime? _lastLogAt;
  double? _lastLoggedAltitude;

  bool get isRunning => _running;

  /// True once the platform actually delivered a pressure sample.
  bool get hasBarometer => _hasBarometer;

  void start(ProviderContainer container) {
    if (_running) return;
    _running = true;
    _container = container;
    _log('barometer stream starting');
    try {
      _subscription = _source().listen(
        _onPressure,
        onError: (Object _) => _markUnavailable(),
        cancelOnError: true,
      );
    } catch (_) {
      _markUnavailable();
    }
  }

  void stop() {
    unawaited(_subscription?.cancel());
    _subscription = null;
    _running = false;
    final container = _container;
    _container = null;
    if (_hasBarometer) {
      _hasBarometer = false;
      _mergeAvailability(container, false);
    }
  }

  /// Visible for tests/diagnostics: process one raw sample.
  @visibleForTesting
  void onPressure(double pressureHpa) => _onPressure(pressureHpa);

  void _onPressure(double pressureHpa) {
    final container = _container;
    if (!_running || container == null) return;
    if (!pressureHpa.isFinite || pressureHpa <= 0) return;

    if (!_hasBarometer) {
      _hasBarometer = true;
      _mergeAvailability(container, true);
      _log('barometer available');
    }

    // Calibrate from the latest GPS altitude when available. Without it the
    // tracker still produces relative altitude but never an absolute one.
    final gpsAltitude = container.read(myGpsAltitudeMProvider);
    if (!tracker.isCalibrated) {
      tracker.calibrate(pressureHpa, gpsAltitudeM: gpsAltitude);
    } else if (!tracker.hasAbsoluteBaseline && gpsAltitude != null) {
      tracker.attachGpsBaseline(gpsAltitude);
    }
    final absolute = tracker.addPressure(pressureHpa);
    final relative = tracker.relativeAltitudeM;
    final at = _clock();

    if (_shouldWrite(at, absolute ?? relative)) {
      container.read(barometerReadingProvider.notifier).state = BarometerReading(
        pressureHpa: pressureHpa,
        at: at,
        altitudeM: relative,
      );
      container.read(myAltitudeMProvider.notifier).state = absolute;
      _lastWriteAt = at;
      _lastWrittenAltitude = absolute ?? relative;
    }

    _maybeLog(pressureHpa, relative, absolute, at);
  }

  bool _shouldWrite(DateTime at, double? altitude) {
    final lastAt = _lastWriteAt;
    if (lastAt == null) return true;
    if (at.difference(lastAt) >= barometerWriteInterval) return true;
    final previous = _lastWrittenAltitude;
    if (altitude == null || previous == null) return false;
    return (altitude - previous).abs() >= 0.5;
  }

  void _mergeAvailability(ProviderContainer? container, bool available) {
    if (container == null) return;
    try {
      final previous = container.read(sensorAvailabilityProvider);
      if (previous.barometer == available) return;
      // Merge, never replace: compass/motion controllers own their flags.
      container.read(sensorAvailabilityProvider.notifier).state =
          SensorAvailability(
        compass: previous.compass,
        gyroscope: previous.gyroscope,
        accelerometer: previous.accelerometer,
        barometer: available,
      );
    } catch (_) {
      // Container already disposed (teardown/app exit): nothing to report.
    }
  }

  void _markUnavailable() {
    _hasBarometer = false;
    unawaited(_subscription?.cancel());
    _subscription = null;
    _mergeAvailability(_container, false);
    _log('barometer unavailable');
  }

  void _maybeLog(
    double pressureHpa,
    double? relative,
    double? absolute,
    DateTime at,
  ) {
    if (!kDebugMode) return;
    final lastAt = _lastLogAt;
    if (lastAt != null && at.difference(lastAt) < barometerLogInterval) return;
    final previous = _lastLoggedAltitude;
    if (lastAt != null &&
        previous != null &&
        absolute != null &&
        (absolute - previous).abs() < barometerLogDeltaM) {
      return;
    }
    _lastLogAt = at;
    _lastLoggedAltitude = absolute;
    String signed(double? value) =>
        value == null ? 'unknown' : '${value >= 0 ? '+' : ''}${value.toStringAsFixed(1)}m';
    _log(
      'baro=${pressureHpa.toStringAsFixed(1)}hPa '
      'altRel=${signed(relative)} altAbs=${signed(absolute)}',
    );
  }

  void _log(String message) {
    if (!kDebugMode) return;
    debugPrint('[Navora:sensors] $message');
  }
}

/// App-wide barometer controller (disposed with the container).
final barometerControllerProvider = Provider<BarometerController>((ref) {
  final controller = BarometerController();
  ref.onDispose(controller.stop);
  return controller;
});
