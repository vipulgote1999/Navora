import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:navora/features/sensors/compass_controller.dart';
import 'package:navora/features/sensors/compass_fusion.dart';
import 'package:navora/features/sensors/sensor_models.dart';

class _FakeStreams implements SensorStreams {
  final accel = StreamController<AccelSample>.broadcast();
  final mag = StreamController<MagSample>.broadcast();
  final gyro = StreamController<GyroSample>.broadcast();

  @override
  Stream<AccelSample> get accelerometer => accel.stream;
  @override
  Stream<MagSample> get magnetometer => mag.stream;
  @override
  Stream<GyroSample> get gyroscope => gyro.stream;

  Future<void> close() async {
    await accel.close();
    await mag.close();
    await gyro.close();
  }
}

class _RecordingSink implements SensorSink {
  bool running = false;
  SensorAvailability availability = const SensorAvailability();
  MotionState motion = MotionState.unknown;
  final List<CompassReading?> readings = [];
  final List<CompassReading?> stationaryReadings = [];

  CompassReading? get lastReading =>
      readings.isEmpty ? null : readings.last;

  @override
  void writeCompassReading(CompassReading? reading) => readings.add(reading);
  @override
  void writeMotionState(MotionState state) => motion = state;
  @override
  void writeAvailability(SensorAvailability next) => availability = next;
  @override
  void writeRunning(bool value) => running = value;
  @override
  void writeStationaryHeading(CompassReading? reading) =>
      stationaryReadings.add(reading);
}

double _headingOf(CompassReading? reading) =>
    reading == null ? double.nan : reading.headingDeg;

void main() {
  late _FakeStreams streams;
  late _RecordingSink sink;
  var now = DateTime(2026, 1, 1, 12);
  DateTime clock() => now;

  CompassController controller({Duration minEmitInterval = const Duration(milliseconds: 50)}) =>
      CompassController(
        streams: streams,
        sink: sink,
        clock: clock,
        minEmitInterval: minEmitInterval,
        debugLogger: SensorDebugLogger(log: (message) {}),
      );

  setUp(() {
    now = DateTime(2026, 1, 1, 12);
    streams = _FakeStreams();
    sink = _RecordingSink();
  });

  tearDown(() async {
    await streams.close();
  });

  Future<void> flush() async {
    await pumpEventQueue();
  }

  test('start reports capability honestly (barometer stays false)', () async {
    final c = controller();
    c.start();
    await flush();
    expect(sink.running, isTrue);
    expect(sink.availability.accelerometer, isTrue);
    expect(sink.availability.compass, isTrue);
    expect(sink.availability.gyroscope, isTrue);
    expect(sink.availability.barometer, isFalse);
    await c.stop();
    expect(sink.running, isFalse);
  });

  test('computes a tilt-compensated compass reading from accel+mag', () async {
    final c = controller();
    c.start();
    await flush();
    // Flat device pointing north: accel (0,0,9.81), field (0,20,-40).
    streams.accel.add(AccelSample(0, 0, 9.81, now));
    await flush();
    expect(sink.readings, isEmpty, reason: 'no heading before the magnetometer');
    streams.mag.add(MagSample(0, 20, -40, now));
    await flush();
    expect(sink.lastReading, isNotNull);
    expect(headingDeltaDeg(0, _headingOf(sink.lastReading)), closeTo(0, 0.5));
    expect(sink.lastReading!.accuracy, CompassAccuracy.high);
    await c.stop();
  });

  test('reads heading 90 when the device faces east', () async {
    final c = controller();
    c.start();
    await flush();
    streams.accel.add(AccelSample(0, 0, 9.81, now));
    streams.mag.add(MagSample(-20, 0, -40, now)); // east: x = -Bh
    await flush();
    expect(sink.lastReading, isNotNull);
    expect(headingDeltaDeg(90, _headingOf(sink.lastReading)), closeTo(0, 0.5));
    await c.stop();
  });

  test('writes motion state with hysteresis from the accelerometer', () async {
    final c = controller();
    c.start();
    await flush();
    for (var i = 0; i < 14; i++) {
      now = now.add(const Duration(milliseconds: 20));
      streams.accel.add(AccelSample(0, 0, 9.81 + (i.isEven ? 3.0 : -3.0), now));
    }
    await flush();
    expect(sink.motion, MotionState.moving);
    for (var i = 0; i < 16; i++) {
      now = now.add(const Duration(milliseconds: 20));
      streams.accel.add(AccelSample(0, 0, 9.81 + (i.isEven ? 0.01 : -0.01), now));
    }
    await flush();
    expect(sink.motion, MotionState.stationary);
    await c.stop();
  });

  test('rate-caps compass writes to the sampling budget', () async {
    final c = controller(minEmitInterval: const Duration(milliseconds: 50));
    c.start();
    await flush();
    streams.accel.add(AccelSample(0, 0, 9.81, now));
    await flush();
    streams.mag.add(MagSample(0, 20, -40, now));
    await flush();
    expect(sink.readings, hasLength(1));
    // Same frozen clock: a second sample is inside the emit interval.
    streams.mag.add(MagSample(5, 20, -40, now));
    await flush();
    expect(sink.readings, hasLength(1));
    now = now.add(const Duration(milliseconds: 60));
    streams.mag.add(MagSample(10, 20, -40, now));
    await flush();
    expect(sink.readings, hasLength(2));
    await c.stop();
  });

  test('gyro assist produces an intermediate reading between mag samples',
      () async {
    // No emit throttle here: the test advances the clock by 20 ms per step.
    final c = controller(minEmitInterval: Duration.zero);
    c.start();
    await flush();
    streams.accel.add(AccelSample(0, 0, 9.81, now));
    streams.mag.add(MagSample(0, 20, -40, now));
    await flush();
    expect(sink.lastReading, isNotNull);
    expect(headingDeltaDeg(0, _headingOf(sink.lastReading)), closeTo(0, 0.5));

    now = now.add(const Duration(milliseconds: 20));
    streams.gyro.add(GyroSample(1.0, now));
    await flush();
    expect(sink.readings, hasLength(2));
    // 1 rad/s * 0.02 s = -1.1459 deg (Android +z decreases clockwise heading).
    expect(headingDeltaDeg(0, _headingOf(sink.lastReading)),
        closeTo(-1.1459, 0.2));
    await c.stop();
  });

  test('stream errors degrade availability without throwing', () async {
    final c = controller();
    c.start();
    await flush();
    streams.mag.addError(StateError('sensor died'));
    await flush();
    // The controller keeps the other streams alive but flags the compass
    // as unavailable instead of pretending.
    expect(sink.availability.compass, isFalse);
    expect(sink.availability.accelerometer, isTrue);
    await c.stop();
    expect(sink.running, isFalse);
  });

  test('a stream that cannot be subscribed reports unavailable, no throw',
      () async {
    final broken = _BrokenStreams();
    final brokenSink = _RecordingSink();
    final c = CompassController(
      streams: broken,
      sink: brokenSink,
      clock: clock,
      debugLogger: SensorDebugLogger(log: (message) {}),
    );
    c.start();
    await flush();
    expect(brokenSink.running, isFalse);
    expect(brokenSink.availability.any, isFalse);
    await c.stop();
  });

  group('SensorDebugLogger (debug-only device verification)', () {
    late List<String> lines;
    late DateTime logNow;

    SensorDebugLogger logger() => SensorDebugLogger(
          clock: () => logNow,
          log: lines.add,
        );

    setUp(() {
      lines = [];
      logNow = DateTime(2026, 1, 1, 12);
    });

    test('logs one combined line with compass/acc/motion/fused', () {
      logger().update(
        compassDeg: 123.44,
        accuracy: CompassAccuracy.high,
        motion: MotionState.stationary,
        fusedDeg: 120.04,
      );
      expect(lines, hasLength(1));
      expect(lines.single, contains('[Navora:sensors]'));
      expect(lines.single, contains('compass=123.4'));
      expect(lines.single, contains('acc=high'));
      expect(lines.single, contains('motion=stationary'));
      expect(lines.single, contains('fused=120.0'));
    });

    test('throttles to ~1/s and only logs meaningful changes', () {
      final log = logger();
      log.update(
        compassDeg: 100,
        accuracy: CompassAccuracy.high,
        motion: MotionState.moving,
        fusedDeg: 100,
      );
      expect(lines, hasLength(1));
      // Same values inside the window: no duplicate line.
      logNow = logNow.add(const Duration(milliseconds: 200));
      log.update(
        compassDeg: 100.2,
        accuracy: CompassAccuracy.high,
        motion: MotionState.moving,
        fusedDeg: 100.3,
      );
      expect(lines, hasLength(1));
      // Meaningful change but still inside the 1 s window: still throttled.
      logNow = logNow.add(const Duration(milliseconds: 300));
      log.update(
        compassDeg: 140,
        accuracy: CompassAccuracy.high,
        motion: MotionState.moving,
        fusedDeg: 140,
      );
      expect(lines, hasLength(1));
      // Window elapsed: the change is logged once.
      logNow = logNow.add(const Duration(milliseconds: 700));
      log.update(
        compassDeg: 141,
        accuracy: CompassAccuracy.high,
        motion: MotionState.moving,
        fusedDeg: 141,
      );
      expect(lines, hasLength(2));
      expect(lines.last, contains('compass=141.0'));
    });

    test('logs availability once at start', () {
      final log = logger();
      log.availability(const SensorAvailability(
        compass: true,
        accelerometer: true,
        gyroscope: false,
        barometer: false,
      ));
      expect(lines, hasLength(1));
      expect(lines.single, contains('availability'));
      expect(lines.single, contains('compass=true'));
      expect(lines.single, contains('gyro=false'));
      // Not spammed on repeated calls with the same capability.
      log.availability(const SensorAvailability(
        compass: true,
        accelerometer: true,
      ));
      expect(lines, hasLength(1));
    });
  });
}

/// Streams whose membership throws on subscribe (missing sensor / plugin).
class _BrokenStreams implements SensorStreams {
  @override
  Stream<AccelSample> get accelerometer =>
      Stream.error(StateError('no accelerometer'));
  @override
  Stream<MagSample> get magnetometer =>
      Stream.error(StateError('no magnetometer'));
  @override
  Stream<GyroSample> get gyroscope => Stream.error(StateError('no gyroscope'));
}
