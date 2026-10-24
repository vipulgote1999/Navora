import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:navora/features/home/places/viewport.dart';

/// Viewport maths behind Organic Maps-style "search the visible map":
/// the camera centre + zoom becomes a degree box used to filter Photon
/// results (results are not distance-sorted server-side).
void main() {
  group('ViewportBox', () {
    test('contains points inside and rejects points outside', () {
      const box = ViewportBox(
        south: 18.48,
        west: 73.88,
        north: 18.52,
        east: 73.92,
      );
      expect(box.contains(18.5, 73.9), isTrue);
      expect(box.contains(18.48, 73.88), isTrue);
      expect(box.contains(18.52, 73.92), isTrue);
      expect(box.contains(18.6, 73.9), isFalse);
      expect(box.contains(18.5, 73.8), isFalse);
    });
  });

  group('viewportBoxFor', () {
    test('zoom 15 box is roughly a phone viewport around the centre', () {
      final box = viewportBoxFor(
        center: const LatLng(18.5, 73.9),
        zoom: 15,
      );
      expect(box.contains(18.5, 73.9), isTrue);
      // ~0.016 deg of latitude half-height at z15 for an 800 px viewport.
      expect(box.north - box.south, closeTo(0.032, 0.02));
      expect(box.east - box.west, inInclusiveRange(0.005, 0.04));
    });

    test('zooming in shrinks the box; panning moves it', () {
      final wide = viewportBoxFor(center: const LatLng(18.5, 73.9), zoom: 14);
      final tight = viewportBoxFor(center: const LatLng(18.5, 73.9), zoom: 17);
      expect(tight.north - tight.south, lessThan(wide.north - wide.south));
      final moved =
          viewportBoxFor(center: const LatLng(18.7, 73.7), zoom: 15);
      expect(moved.contains(18.5, 73.9), isFalse);
      expect(moved.contains(18.7, 73.7), isTrue);
    });

    test('clamps latitude to the MapLibre-renderable range', () {
      final box = viewportBoxFor(center: const LatLng(85.0, 0), zoom: 3);
      expect(box.south, greaterThanOrEqualTo(-85.0));
      expect(box.north, lessThanOrEqualTo(85.0));
    });
  });

  group('MapViewport', () {
    test('box derives from centre + zoom', () {
      const viewport = MapViewport(center: LatLng(18.5, 73.9), zoom: 15);
      expect(viewport.box.contains(18.5, 73.9), isTrue);
      expect(viewport.box.contains(18.7, 73.9), isFalse);
    });
  });
}
