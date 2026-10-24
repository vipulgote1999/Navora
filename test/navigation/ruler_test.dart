import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:navora/features/navigation/ruler.dart';

void main() {
  test('rulerDistanceM is the haversine great-circle distance', () {
    // One degree of latitude at the equator ≈ 111.2 km.
    expect(
      rulerDistanceM(const LatLng(0, 0), const LatLng(0, 1)),
      closeTo(111194.9, 60),
    );
    // Symmetric and zero for the same point.
    expect(
      rulerDistanceM(const LatLng(18.65, 73.94), const LatLng(18.75, 74.04)),
      closeTo(
        rulerDistanceM(const LatLng(18.75, 74.04), const LatLng(18.65, 73.94)),
        1e-6,
      ),
    );
    expect(rulerDistanceM(const LatLng(18.65, 73.94), const LatLng(18.65, 73.94)),
        0);
  });

  test('rulerDistanceM agrees with latlong2 Distance (no second math model)',
      () {
    const a = LatLng(18.6545, 73.9412);
    const b = LatLng(19.0760, 72.8777);
    // latlong2's Distance models the same great-circle scale (small
    // radius/algorithm delta); the ruler must not be a different order.
    final expected = const Distance()(a, b);
    expect(rulerDistanceM(a, b), closeTo(expected, expected * 0.002));
  });

  test('rulerBearingDeg returns the initial compass bearing', () {
    expect(rulerBearingDeg(const LatLng(0, 0), const LatLng(1, 0)),
        closeTo(0, 0.5));
    expect(rulerBearingDeg(const LatLng(0, 0), const LatLng(0, 1)),
        closeTo(90, 0.5));
    expect(rulerBearingDeg(const LatLng(1, 0), const LatLng(0, 0)),
        closeTo(180, 0.5));
    expect(rulerBearingDeg(const LatLng(0, 1), const LatLng(0, 0)),
        closeTo(270, 0.5));
  });

  test('rulerMidpoint sits halfway along the great circle', () {
    const a = LatLng(18.60, 73.90);
    const b = LatLng(18.80, 74.10);
    final mid = rulerMidpoint(a, b);
    expect(rulerDistanceM(a, mid) - rulerDistanceM(mid, b), closeTo(0, 1));
    expect(mid.latitude, closeTo(18.70, 0.02));
    expect(mid.longitude, closeTo(74.00, 0.02));
  });

  test('formatRulerDistance switches from metres to kilometres', () {
    expect(formatRulerDistance(0), '0 m');
    expect(formatRulerDistance(850.4), '850 m');
    expect(formatRulerDistance(999), '999 m');
    expect(formatRulerDistance(1000), '1.00 km');
    expect(formatRulerDistance(1234.5), '1.23 km');
    expect(formatRulerDistance(12345), '12.35 km');
    // Absent/hostile values never print NaN to the user.
    expect(formatRulerDistance(double.nan), '0 m');
    expect(formatRulerDistance(-4), '0 m');
  });

  test('RulerMeasurement.fromPoints needs exactly two tapped points', () {
    expect(RulerMeasurement.fromPoints(const []), isNull);
    expect(
      RulerMeasurement.fromPoints(const [LatLng(18.6, 73.9)]),
      isNull,
    );
    final measurement = RulerMeasurement.fromPoints(const [
      LatLng(18.60, 73.90),
      LatLng(18.70, 74.00),
    ]);
    expect(measurement, isNotNull);
    expect(measurement!.label, formatRulerDistance(measurement.distanceM));
    expect(measurement.midpoint.latitude, closeTo(18.65, 0.02));
  });
}
