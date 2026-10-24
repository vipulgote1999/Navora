import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navora/features/home/providers/map_ui_providers.dart';
import 'package:navora/features/sensors/compass_controller.dart';
import 'package:navora/features/sensors/sensor_models.dart';
import 'package:navora/features/sensors/sensor_providers.dart';

/// Sink obtained through a provider so we hold a real Riverpod `Ref` in tests.
final _sinkProvider =
    Provider<RiverpodSensorSink>((ref) => RiverpodSensorSink(ref));

ProviderContainer _container() {
  final container = ProviderContainer(
    overrides: [
      sensorDebugLoggerProvider.overrideWithValue(
        SensorDebugLogger(log: (String _) {}),
      ),
    ],
  );
  addTearDown(container.dispose);
  return container;
}

CompassReading _reading(double heading) =>
    CompassReading(headingDeg: heading, at: DateTime(2026, 1, 1, 12));

double _wrappedDelta(double a, double b) {
  final d = (a - b) % 360;
  return d > 180 ? d - 360 : d;
}

void main() {
  group('sensor-rate stationary heading (map arrow rotates without a fix)', () {
    test('stationary compass sample publishes the fused heading', () {
      final container = _container();
      final sink = container.read(_sinkProvider);

      sink.writeStationaryHeading(_reading(90));

      expect(container.read(myHeadingDegProvider), isNotNull);
      expect(
        _wrappedDelta(container.read(myHeadingDegProvider)!, 90).abs(),
        lessThan(1),
      );
    });

    test('a real GPS speed hands heading ownership back to the GPS course', () {
      final container = _container();
      final sink = container.read(_sinkProvider);
      sink.writeStationaryHeading(_reading(90));
      final before = container.read(myHeadingDegProvider);

      container.read(mySpeedMpsProvider.notifier).state = 6.0;
      sink.writeStationaryHeading(_reading(180));

      expect(container.read(myHeadingDegProvider), before);
    });

    test('the shared blender learns the declination on GPS fixes and the '
        'stationary heading carries it', () {
      final container = _container();
      final sink = container.read(_sinkProvider);
      final blender = container.read(headingBlenderProvider);

      // Sensor reads 100° magnetic while the GPS course says 110° true:
      // the blender learns a ~10° offset.
      for (var i = 0; i < 60; i++) {
        blender.update(
          sensorMagHeadingDeg: 100,
          gpsCourseTrueDeg: 110,
          speedMps: 12,
          motion: MotionState.moving,
        );
      }
      expect(blender.learnedOffsetDeg, closeTo(10, 2.5));

      sink.writeStationaryHeading(_reading(100));

      final heading = container.read(myHeadingDegProvider)!;
      expect(_wrappedDelta(heading, 110).abs(), lessThan(2.5));
    });

    test('no compass sample means no heading write (never fabricated north)',
        () {
      final container = _container();
      final sink = container.read(_sinkProvider);
      container.read(myHeadingDegProvider.notifier).state = 42;

      sink.writeStationaryHeading(null);

      expect(container.read(myHeadingDegProvider), 42);
    });
  });
}
