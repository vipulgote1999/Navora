import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:navora/features/navigation/route_models.dart';

const kFastRoute = TripRoute(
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

const kUnnamedRoute = TripRoute(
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
  test('fastest reason reads Maps-style', () {
    expect(routeReasonText(kFastRoute, isFastest: true), 'Fastest route now');
  });

  test('OSRM toll text is null (no toll data)', () {
    expect(tollTextFor(kFastRoute), isNull);
  });

  test('alternate reason names the road', () {
    expect(
      routeReasonText(kFastRoute, isFastest: false),
      'Alternate via MG Road',
    );
  });

  test('alternate reason without a named road', () {
    expect(
      routeReasonText(kUnnamedRoute, isFastest: false),
      'Alternate route',
    );
  });

  test('road name is bare, via label adds the prefix', () {
    // The reason line builds from the bare name — never coupled to the
    // 'via ' prefix of routeViaName.
    expect(routeRoadName(kFastRoute), 'MG Road');
    expect(routeViaName(kFastRoute), 'via MG Road');
    expect(routeRoadName(kUnnamedRoute), isEmpty);
  });
}
