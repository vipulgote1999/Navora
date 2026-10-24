import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navora/features/home/providers/map_ui_providers.dart';
import 'package:navora/features/sensors/barometer.dart';
import 'package:navora/features/sensors/barometer_controller.dart';
import 'package:navora/features/sensors/sensor_models.dart';
import 'package:navora/features/sensors/sensor_providers.dart';

double pressureForAltitude(double altitudeM) =>
    standardSeaLevelPressureHpa *
    math.pow(1 - altitudeM / 44330.0, 5.255).toDouble();

class _FakeClock {
  DateTime now = DateTime.utc(2026, 10, 24, 9);
  void advance(Duration d) => now = now.add(d);
}

void main() {
  late StreamController<double> pressure;
  late _FakeClock clock;
  late BarometerController controller;

  setUp(() {
    pressure = StreamController<double>.broadcast();
    clock = _FakeClock();
    controller = BarometerController(
      source: () => pressure.stream,
      clock: () => clock.now,
      tracker: RelativeAltitudeTracker(smoothingAlpha: 1),
    );
  });

  tearDown(() {
    controller.stop();
    unawaited(pressure.close());
  });

  Future<void> emit(double hPa) async {
    pressure.add(hPa);
    // Two microtask turns: stream delivery + provider writes.
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
  }

  test('first sample marks availability and publishes a relative reading',
      () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    controller.start(container);
    await emit(1013.25);

    expect(container.read(sensorAvailabilityProvider).barometer, isTrue);
    final reading = container.read(barometerReadingProvider);
    expect(reading, isNotNull);
    expect(reading!.pressureHpa, 1013.25);
    expect(reading.altitudeM, closeTo(0, 0.05));
    // No GPS altitude baseline -> no fabricated absolute altitude.
    expect(container.read(myAltitudeMProvider), isNull);
  });

  test('absolute altitude is calibrated from myGpsAltitudeMProvider', () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.read(myGpsAltitudeMProvider.notifier).state = 560;
    controller.start(container);
    await emit(1013.25);
    expect(container.read(myAltitudeMProvider), closeTo(560, 0.05));

    clock.advance(const Duration(seconds: 1));
    await emit(pressureForAltitude(100));
    expect(container.read(myAltitudeMProvider), closeTo(660, 2));
  });

  test('a late GPS altitude attaches an absolute baseline without inventing '
      'earlier values', () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    controller.start(container);
    await emit(1013.25);
    expect(container.read(myAltitudeMProvider), isNull);

    container.read(myGpsAltitudeMProvider.notifier).state = 500;
    clock.advance(const Duration(seconds: 1));
    await emit(1013.25);
    expect(container.read(myAltitudeMProvider), closeTo(500, 0.05));
  });

  test('availability merge preserves the other sensors', () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.read(sensorAvailabilityProvider.notifier).state =
        const SensorAvailability(compass: true, accelerometer: true);
    controller.start(container);
    await emit(1013.25);

    final availability = container.read(sensorAvailabilityProvider);
    expect(availability.compass, isTrue);
    expect(availability.accelerometer, isTrue);
    expect(availability.barometer, isTrue);
  });

  test('a device without a barometer degrades honestly: no availability, no '
      'writes, no unhandled error', () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final errors = StreamController<double>.broadcast();
    final missing = BarometerController(
      source: () => errors.stream,
      clock: () => clock.now,
    );
    addTearDown(missing.stop);
    missing.start(container);
    errors.addError(StateError('no barometer on this device'));
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);

    expect(container.read(sensorAvailabilityProvider).barometer, isFalse);
    expect(container.read(barometerReadingProvider), isNull);
    expect(container.read(myAltitudeMProvider), isNull);
    expect(missing.hasBarometer, isFalse);
    await errors.close();
  });

  test('provider writes are throttled but a meaningful move still lands',
      () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    controller.start(container);
    await emit(1013.25);
    final firstReading = container.read(barometerReadingProvider)!;
    final firstAt = firstReading.at;

    // Same pressure within the write interval: no new provider write.
    await emit(1013.25);
    expect(
      container.read(barometerReadingProvider)!.at,
      firstAt,
    );

    // After the interval elapses, the next sample lands.
    clock.advance(barometerWriteInterval + const Duration(milliseconds: 100));
    await emit(1013.25);
    expect(
      container.read(barometerReadingProvider)!.at,
      isNot(firstAt),
    );
  });

  test('debug log is throttled (~1/s) and carries pressure + relative and '
      'absolute altitude for adb logcat evidence', () async {
    final logs = <String>[];
    final original = debugPrint;
    debugPrint = (String? message, {int? wrapWidth}) {
      if (message != null) logs.add(message);
    };
    addTearDown(() => debugPrint = original);

    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.read(myGpsAltitudeMProvider.notifier).state = 560;
    controller.start(container);
    await emit(1013.25);
    // Same second: a second sample must not log again.
    await emit(1013.25);
    clock.advance(const Duration(seconds: 1, milliseconds: 100));
    // A meaningful altitude change after the throttle window logs again.
    await emit(pressureForAltitude(10));

    final sensorLogs = logs.where((line) => line.startsWith('[Navora:sensors]'));
    expect(sensorLogs.where((line) => line.contains('baro=')), hasLength(2));
    expect(
      sensorLogs.where((line) => line.contains('altAbs=+570.0m')),
      hasLength(1),
    );
    expect(
      sensorLogs.any((line) => line.contains('altRel=') && line.contains('altAbs=')),
      isTrue,
    );
    expect(sensorLogs.where((line) => line.contains('barometer available')),
        hasLength(1));
  });

  test('stop unsubscribes and clears availability; later samples are ignored',
      () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    controller.start(container);
    await emit(1013.25);
    expect(container.read(sensorAvailabilityProvider).barometer, isTrue);

    controller.stop();
    expect(container.read(sensorAvailabilityProvider).barometer, isFalse);
    await emit(1000);
    expect(container.read(barometerReadingProvider)!.pressureHpa, 1013.25);
  });
}
