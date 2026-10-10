import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:navora/features/navigation/route_models.dart';

const kRouteWithRoad = TripRoute(
  points: [
    LatLng(18.6545, 73.9412),
    LatLng(18.6580, 73.9450),
    LatLng(18.6645, 73.9512),
  ],
  distanceM: 2300.5,
  durationS: 320.0,
  steps: [
    RouteStep(
      instruction: 'Head north',
      maneuverType: 'depart',
      modifier: 'north',
      distanceM: 400,
      durationS: 60,
      location: LatLng(18.6545, 73.9412),
    ),
    RouteStep(
      instruction: 'Turn right onto MG Road',
      maneuverType: 'turn',
      modifier: 'right',
      distanceM: 1500,
      durationS: 200,
      location: LatLng(18.6580, 73.9450),
    ),
    RouteStep(
      instruction: 'Arrive at destination',
      maneuverType: 'arrive',
      modifier: '',
      distanceM: 0,
      durationS: 0,
      location: LatLng(18.6645, 73.9512),
    ),
  ],
);

const kRouteWithoutRoad = TripRoute(
  points: [
    LatLng(18.6545, 73.9412),
    LatLng(18.6645, 73.9512),
  ],
  distanceM: 3100,
  durationS: 480,
  steps: [
    RouteStep(
      instruction: 'Head north',
      maneuverType: 'depart',
      modifier: 'north',
      distanceM: 400,
      durationS: 60,
      location: LatLng(18.6545, 73.9412),
    ),
    RouteStep(
      instruction: 'Arrive at destination',
      maneuverType: 'arrive',
      modifier: '',
      distanceM: 0,
      durationS: 0,
      location: LatLng(18.6645, 73.9512),
    ),
  ],
);

void main() {
  test('reroute notice uses fastest-route wording', () {
    expect(rerouteNoticeFor(kRouteWithRoad), startsWith('Fastest route now'));
  });

  test('reroute notice names the road when known', () {
    expect(rerouteNoticeFor(kRouteWithRoad), contains('MG Road'));
  });

  test('reroute notice has no road suffix when unnamed', () {
    expect(
      rerouteNoticeFor(kRouteWithoutRoad),
      'Fastest route now — updated for your position',
    );
  });

  test('reroute base copy is road-free', () {
    expect(
      rerouteBaseNotice,
      'Fastest route now — updated for your position',
    );
    expect(rerouteBaseNotice, isNot(contains('via')));
    expect(rerouteNoticeFor(kRouteWithoutRoad), rerouteBaseNotice);
  });
}
