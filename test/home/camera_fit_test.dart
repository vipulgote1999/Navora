import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maplibre_gl/maplibre_gl.dart' show LatLng, LatLngBounds;
import 'package:navora/features/home/map/camera_fit.dart';

/// Pure camera-fit math for route framing (W0-1).
///
/// Route points are two clusters ~20 km apart (Bhosari -> Wagholi scale);
/// viewport/padding mirror a phone in nav mode: a 400x800 logical viewport
/// with 24 px side gutters, 120 px of top chrome (search bar + chips or the
/// guidance banner) and a tall bottom sheet.
const _viewport = Size(400, 800);
const _padding = EdgeInsets.fromLTRB(24, 120, 24, 360);

List<LatLng> _route() => const [
      LatLng(18.5000, 73.8000), // SW cluster
      LatLng(18.5400, 73.8300),
      LatLng(18.6000, 73.9000),
      LatLng(18.7000, 74.0000), // NE cluster
    ];

void main() {
  group('fitBoundsFor', () {
    test('frames every route point inside the padded viewport', () {
      final route = _route();
      final bounds = fitBoundsFor(
        route,
        viewport: _viewport,
        padding: _padding,
      );
      expect(bounds, isNotNull);
      for (final point in route) {
        expect(
          bounds!.contains(point),
          isTrue,
          reason: 'point ${point.latitude},${point.longitude} outside $bounds',
        );
      }
    });

    test('empty input returns null', () {
      expect(
        fitBoundsFor(const <LatLng>[], viewport: _viewport, padding: _padding),
        isNull,
      );
    });

    test('single point returns a non-degenerate bounds around it', () {
      const only = LatLng(18.6545, 73.9412);
      final bounds = fitBoundsFor(
        const [only],
        viewport: _viewport,
        padding: _padding,
      );
      expect(bounds, isNotNull);
      expect(bounds!.southwest.latitude,
          lessThan(bounds.northeast.latitude));
      expect(bounds.southwest.longitude,
          lessThan(bounds.northeast.longitude));
      expect(bounds.contains(only), isTrue);
    });

    test('honours the padding: corners exceed the raw data extremes', () {
      // Raw extremes of [route()].
      const rawSouthWest = LatLng(18.5000, 73.8000);
      const rawNorthEast = LatLng(18.7000, 74.0000);
      final bounds = fitBoundsFor(
        _route(),
        viewport: _viewport,
        padding: _padding,
      )!;
      expect(bounds.southwest.latitude, lessThan(rawSouthWest.latitude));
      expect(bounds.southwest.longitude, lessThan(rawSouthWest.longitude));
      expect(bounds.northeast.latitude, greaterThan(rawNorthEast.latitude));
      expect(bounds.northeast.longitude, greaterThan(rawNorthEast.longitude));
    });

    test('asymmetric padding shifts the framed box, not just its span', () {
      // The bottom sheet (360 px) is taller than the top chrome (120 px), so
      // the usable area sits high on screen and the framed box must shift
      // north (higher latitude centre) to keep the route in that band.
      final symmetric = fitBoundsFor(
        _route(),
        viewport: _viewport,
        padding: const EdgeInsets.all(24),
      )!;
      final sheetHeavy = fitBoundsFor(
        _route(),
        viewport: _viewport,
        padding: _padding,
      )!;
      double centreLat(LatLngBounds b) =>
          (b.southwest.latitude + b.northeast.latitude) / 2;
      expect(centreLat(sheetHeavy), greaterThan(centreLat(symmetric)));
    });

    test('too much padding degrades to the raw data bounds', () {
      final bounds = fitBoundsFor(
        _route(),
        viewport: _viewport,
        padding: const EdgeInsets.fromLTRB(0, 400, 0, 400),
      );
      expect(bounds, isNotNull);
      expect(bounds!.southwest.latitude, closeTo(18.5, 1e-9));
      expect(bounds.northeast.latitude, closeTo(18.7, 1e-9));
    });
  });

  group('recenterBottomInset', () {
    test('clears the nav sheet peek and stays on screen', () {
      final inset = recenterBottomInset(0.32, 800);
      expect(inset, greaterThanOrEqualTo(48));
      expect(inset, lessThanOrEqualTo(400));
    });

    test('increases with the sheet fraction (no magic 384)', () {
      expect(
        recenterBottomInset(0.4, 800),
        greaterThan(recenterBottomInset(0.3, 800)),
      );
      expect(
        recenterBottomInset(0.22, 800),
        lessThan(recenterBottomInset(0.32, 800)),
      );
    });

    test('never leaves the viewport or collapses below the 48 dp floor', () {
      expect(recenterBottomInset(0, 800), greaterThanOrEqualTo(48));
      expect(recenterBottomInset(-1, 800), greaterThanOrEqualTo(48));
      expect(recenterBottomInset(1, 800), lessThanOrEqualTo(800 * 0.75));
      expect(recenterBottomInset(0.32, 0), greaterThanOrEqualTo(48));
    });
  });
}
