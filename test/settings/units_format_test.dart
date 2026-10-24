import 'package:flutter_test/flutter_test.dart';
import 'package:navora/features/navigation/route_models.dart';
import 'package:navora/features/settings/units.dart';

/// W2-2: the single-source distance/speed formatter (audit §6.4 — no second
/// ETA/distance implementation may drift from the route labels).
void main() {
  group('metric formatter', () {
    const formatter = DistanceFormatter.metric;

    test('distance uses metres below 1 km and kilometres above', () {
      expect(formatter.formatDistance(0), '0 m');
      expect(formatter.formatDistance(350), '350 m');
      expect(formatter.formatDistance(999), '999 m');
      expect(formatter.formatDistance(1000), '1.0 km');
      expect(formatter.formatDistance(1049), '1.0 km');
      expect(formatter.formatDistance(1050), '1.1 km');
      expect(formatter.formatDistance(2300.5), '2.3 km');
    });

    test('kilometres label and speed label', () {
      expect(formatter.formatKilometres(2300.5), '2.3 km');
      expect(formatter.formatKilometres(1000), '1.0 km');
      expect(formatter.formatSpeed(0), '0 km/h');
      expect(formatter.formatSpeed(10), '36 km/h');
      expect(formatter.formatSpeed(11.1111), '40 km/h');
    });

    test('route label matches the historical metrics wording', () {
      expect(formatter.formatRouteLabel(2300.5, 320), '2.3 km · ~5 min');
      expect(formatter.formatRouteLabel(0, 0), '0.0 km · ~0 min');
    });
  });

  group('imperial formatter', () {
    const formatter = DistanceFormatter.imperial;

    test('distance uses feet below 0.1 mile and miles above', () {
      expect(formatter.formatDistance(0), '0 ft');
      expect(formatter.formatDistance(100), '328 ft');
      expect(formatter.formatDistance(160), '525 ft');
      expect(formatter.formatDistance(161), '0.1 mi');
      expect(formatter.formatDistance(1000), '0.6 mi');
      expect(formatter.formatDistance(1609.344), '1.0 mi');
      expect(formatter.formatDistance(2300.5), '1.4 mi');
    });

    test('kilometres label and speed label', () {
      expect(formatter.formatKilometres(2300.5), '1.4 mi');
      expect(formatter.formatSpeed(0), '0 mph');
      expect(formatter.formatSpeed(10), '22 mph');
      expect(formatter.formatSpeed(26.8224), '60 mph');
    });

    test('route label swaps the distance unit', () {
      expect(formatter.formatRouteLabel(2300.5, 320), '1.4 mi · ~5 min');
    });

    test('unit labels are honest for the settings row', () {
      expect(formatter.distanceUnitLabel, 'mi');
      expect(formatter.speedUnitLabel, 'mph');
      expect(DistanceFormatter.metric.distanceUnitLabel, 'km');
      expect(DistanceFormatter.metric.speedUnitLabel, 'km/h');
    });
  });

  group('single source: route/ETA labels delegate to the formatter', () {
    test('metric route formatters keep their exact wording', () {
      expect(formatStepDistance(350), DistanceFormatter.metric.formatDistance(350));
      expect(formatStepDistance(1200), DistanceFormatter.metric.formatDistance(1200));
      expect(
        formatRouteLabel(const _RouteFixture().route),
        DistanceFormatter.metric.formatRouteLabel(2300.5, 320),
      );
      expect(
        routePillLabel(const _RouteFixture().route),
        '5 min · 2.3 km',
      );
    });

    test('imperial output is genuinely different (no duplicate math)', () {
      expect(DistanceFormatter.imperial.formatDistance(100), '328 ft');
      expect(
        DistanceFormatter.imperial.formatDistance(350),
        isNot(DistanceFormatter.metric.formatDistance(350)),
      );
    });
  });
}

/// Minimal route used to compare the shared labels with the formatter.
class _RouteFixture {
  const _RouteFixture();

  TripRoute get route => const TripRoute(
        points: [],
        distanceM: 2300.5,
        durationS: 320,
        steps: [],
      );
}