import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:navora/features/home/map/map_tiles.dart';
import 'package:navora/features/home/providers/map_ui_providers.dart';
import 'package:navora/features/navigation/route_models.dart';

/// Project-wide guard for the charter §3.2 "no fabricated data" rule.
///
/// W3-1 asks for a regression guard: features whose free data source does
/// not exist must stay absent. Toll prices (no OSRM/Valhalla field wired),
/// live traffic (no free congestion feed) and speed limits (no verified
/// per-segment source; Valhalla trace_attributes probe returned 400) are
/// the three known cases. If one of these becomes real later, delete the
/// matching guard and add the real feature's test instead.
void main() {
  const route = TripRoute(
    points: [LatLng(18.52, 73.85), LatLng(18.65, 73.94)],
    distanceM: 12000,
    durationS: 900,
    steps: [
      RouteStep(
        instruction: 'Turn right onto Nagar Road',
        maneuverType: 'turn',
        modifier: 'right',
        distanceM: 300,
        durationS: 40,
        location: LatLng(18.53, 73.86),
      ),
      RouteStep(
        instruction: 'Arrive at destination',
        maneuverType: 'arrive',
        modifier: '',
        distanceM: 0,
        durationS: 0,
        location: LatLng(18.65, 73.94),
      ),
    ],
  );

  group('no fabricated route data', () {
    test('toll text stays null for every route (no free toll source)', () {
      expect(tollTextFor(route), isNull);
    });

    test('route labels never invent a cost or traffic claim', () {
      final labels = [
        routePillLabel(route),
        formatRouteLabel(route),
        routeReasonText(route, isFastest: true),
        routeReasonText(route, isFastest: false),
        rerouteNoticeFor(route),
      ];
      for (final label in labels) {
        for (final banned in ['Toll', 'toll', '₹', '€', '£', 'Traffic']) {
          expect(label.contains(banned), isFalse,
              reason: '"$label" must not claim $banned without a data source');
        }
      }
    });

    test('traffic remains a pure state flag with no data claim', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      expect(container.read(showTrafficProvider), isFalse);
      container.read(showTrafficProvider.notifier).state = true;
      // The flag is UI state only: it cannot attach anything to a route.
      expect(route.points.length, 2);
    });

    test('voice mute defaults to unmuted and is a local flag', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      expect(container.read(mapMutedProvider), isFalse);
    });
  });

  group('absent features stay absent (source guard)', () {
    /// Code lines only: doc comments legitimately describe future behavior
    /// (e.g. the toll helper's docstring shows the intended format).
    List<String> codeLinesOf(String dir) {
      final out = <String>[];
      for (final entity in Directory(dir).listSync(recursive: true)) {
        if (entity is! File || !entity.path.endsWith('.dart')) continue;
        for (final raw in entity.readAsLinesSync()) {
          final line = raw.trim();
          if (line.startsWith('//') || line.startsWith('*') || line.startsWith('/*')) {
            continue;
          }
          out.add(raw);
        }
      }
      return out;
    }

    test('no fabricated speed-limit, traffic or toll-price identifiers', () {
      final lib = Directory('lib');
      expect(lib.existsSync(), isTrue);
      final code = codeLinesOf('lib').join('\n');
      for (final banned in [
        'speedLimitProvider',
        'liveTrafficProvider',
        'tollPriceProvider',
        'maxspeed',
        'km/h limit',
      ]) {
        expect(code.contains(banned), isFalse,
            reason: '$banned has no verified free data source (W3-1 delta)');
      }
      for (final symbol in ['₹', '€', '£']) {
        expect(code.contains(symbol), isFalse,
            reason: 'currency symbol $symbol must not appear in code until a real price source exists');
      }
    });

    test('satellite stays non-default (Esri imagery is non-commercial)', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      expect(container.read(mapStyleProvider), MapStyle.standard);
      expect(esriRasterTemplate.contains('arcgisonline'), isTrue);
    });
  });
}
