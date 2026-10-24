import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:navora/features/navigation/elevation_profile.dart';

/// W3-FU-ELEV: pure elevation math + polyline sampling. No fabricated data —
/// a profile exists only when at least two usable (distance, elevation)
/// samples do; missing/NaN samples are dropped, never invented.
void main() {
  group('buildElevationProfile', () {
    test('computes ascent, descent, min and max from consecutive samples', () {
      final profile = buildElevationProfile(const [
        ElevationSample(distanceM: 0, elevationM: 500),
        ElevationSample(distanceM: 100, elevationM: 520),
        ElevationSample(distanceM: 200, elevationM: 510),
        ElevationSample(distanceM: 300, elevationM: 540),
      ]);
      expect(profile, isNotNull);
      expect(profile!.ascentM, closeTo(50, 1e-9));
      expect(profile.descentM, closeTo(10, 1e-9));
      expect(profile.minElevationM, closeTo(500, 1e-9));
      expect(profile.maxElevationM, closeTo(540, 1e-9));
      expect(profile.rangeM, closeTo(40, 1e-9));
      expect(profile.samples, hasLength(4));
    });

    test('a flat route has zero gain and loss', () {
      final profile = buildElevationProfile(const [
        ElevationSample(distanceM: 0, elevationM: 500),
        ElevationSample(distanceM: 1000, elevationM: 500),
      ]);
      expect(profile, isNotNull);
      expect(profile!.ascentM, 0);
      expect(profile.descentM, 0);
      expect(profile.maxElevationM, 500);
      expect(profile.minElevationM, 500);
    });

    test('sorts by distance before measuring gain (unordered input)', () {
      final profile = buildElevationProfile(const [
        ElevationSample(distanceM: 200, elevationM: 510),
        ElevationSample(distanceM: 0, elevationM: 500),
        ElevationSample(distanceM: 400, elevationM: 530),
      ]);
      expect(profile, isNotNull);
      expect(profile!.samples.map((s) => s.distanceM), [0, 200, 400]);
      expect(profile.ascentM, closeTo(30, 1e-9));
      expect(profile.descentM, closeTo(0, 1e-9));
      expect(profile.maxElevationM, 530);
    });

    test('empty, single and non-finite samples yield null (no fake profile)',
        () {
      expect(buildElevationProfile(const []), isNull);
      expect(
        buildElevationProfile(const [ElevationSample(distanceM: 0, elevationM: 500)]),
        isNull,
      );
      expect(
        buildElevationProfile(const [
          ElevationSample(distanceM: 0, elevationM: double.nan),
          ElevationSample(distanceM: 100, elevationM: 520),
        ]),
        isNull,
      );
      expect(
        buildElevationProfile(const [
          ElevationSample(distanceM: 0, elevationM: double.infinity),
          ElevationSample(distanceM: 100, elevationM: double.negativeInfinity),
        ]),
        isNull,
      );
    });

    test('non-finite samples are dropped when enough usable ones remain', () {
      final profile = buildElevationProfile(const [
        ElevationSample(distanceM: 0, elevationM: 500),
        ElevationSample(distanceM: 100, elevationM: double.nan),
        ElevationSample(distanceM: 200, elevationM: 520),
      ]);
      expect(profile, isNotNull);
      expect(profile!.samples, hasLength(2));
      expect(profile.ascentM, closeTo(20, 1e-9));
    });
  });

  group('samplePolyline', () {
    List<LatLng> longRoute(int count) => [
          for (var i = 0; i < count; i++)
            LatLng(18.5 + i * 0.0005, 73.9 + i * 0.0005),
        ];

    test('caps a long route at 100 samples and keeps both endpoints', () {
      final points = longRoute(250);
      final sample = samplePolyline(points, maxPoints: 100);
      expect(sample, hasLength(100));
      expect(sample.first, points.first);
      expect(sample.last, points.last);
    });

    test('short routes are kept as-is', () {
      final points = longRoute(5);
      expect(samplePolyline(points), points);
      expect(samplePolyline(points, maxPoints: 100), hasLength(5));
    });

    test('deduplicates consecutive identical vertices (API quota honesty)',
        () {
      const a = LatLng(18.5, 73.9);
      const b = LatLng(18.6, 74.0);
      expect(samplePolyline(const [a, a, a, b, b]), const [a, b]);
    });

    test('empty and single-point routes stay empty/single', () {
      expect(samplePolyline(const []), isEmpty);
      expect(samplePolyline(const [LatLng(18.5, 73.9)]), hasLength(1));
    });
  });

  group('cumulativeDistancesM', () {
    test('starts at zero and grows monotonically along the route', () {
      final distances = cumulativeDistancesM(const [
        LatLng(18.5000, 73.9000),
        LatLng(18.6000, 73.9000),
        LatLng(18.7000, 73.9000),
      ]);
      expect(distances, hasLength(3));
      expect(distances.first, 0);
      expect(distances[1], greaterThan(11000));
      expect(distances[1], lessThan(11200));
      expect(distances[2], greaterThan(distances[1]));
    });

    test('empty route has no distances', () {
      expect(cumulativeDistancesM(const []), isEmpty);
    });
  });
}
