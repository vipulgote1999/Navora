import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:navora/features/car/car_channel.dart';
import 'package:navora/features/car/car_navigation_snapshot.dart';
import 'package:navora/features/home/places/geocode_repository.dart';
import 'package:navora/features/home/places/places_repository.dart';
import 'package:navora/features/navigation/route_models.dart';
import 'package:navora/features/navigation/routing_repository.dart';
import 'package:navora/shared/services/telemetry.dart';

/// Shared fakes for the Android Auto bridge tests (W0-2).
///
/// Not a test file (`*_test.dart`) on purpose: `flutter test` only runs the
/// test entry points.

/// Origin / destination used across the bridge tests.
const carTestOrigin = LatLng(18.6545, 73.9412);
const carTestDestination = LatLng(18.6645, 73.9512);

/// Three-step route around Pune: depart → turn right → arrive.
TripRoute carTestRoute() => const TripRoute(
      points: [
        LatLng(18.6545, 73.9412),
        LatLng(18.6580, 73.9450),
        LatLng(18.6645, 73.9512),
      ],
      distanceM: 2300.5,
      durationS: 320,
      steps: [
        RouteStep(
          instruction: 'Head north',
          maneuverType: 'depart',
          modifier: 'north',
          distanceM: 400,
          durationS: 60,
          location: LatLng(18.6545, 73.9412),
          ref: 'NH48',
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

/// Routing fake: every request resolves to the canned route immediately.
class CarTestRoutingRepository extends RoutingRepository {
  CarTestRoutingRepository([TripRoute? route]) : route = route ?? carTestRoute();

  final TripRoute route;
  int calls = 0;

  @override
  Future<List<TripRoute>> fetchRoutesForMode({
    required LatLng origin,
    required LatLng destination,
    required RouteMode mode,
    List<LatLng> waypoints = const [],
    client,
  }) async {
    calls += 1;
    return [route];
  }
}

/// Records every physical bridge call and lets a test simulate a throwing or
/// absent native host, without touching the real MethodChannel.
class RecordingCarChannel extends CarChannel {
  RecordingCarChannel({
    this.failing = false,
    this.hostAvailable = true,
  }) : super(channel: const MethodChannel('navora/car#test'));

  /// Throws [PlatformException] from every bridge call (host bug simulation).
  final bool failing;

  /// Returns false from every bridge call (no native host / plugin missing).
  final bool hostAvailable;

  final List<String> calls = [];
  final List<CarNavigationSnapshot> navigation = [];
  final List<List<String>> trips = [];
  final List<({String query, List<CarSearchResult> results, bool failed})>
      searches = [];

  @override
  Future<bool> updateNavigation(CarNavigationSnapshot snapshot) async {
    calls.add('updateNavigation');
    if (failing) {
      throw PlatformException(code: 'BOOM', message: 'push failed');
    }
    if (!hostAvailable) return false;
    navigation.add(snapshot);
    return true;
  }

  @override
  Future<bool> clearNavigation() async {
    calls.add('clearNavigation');
    if (failing) {
      throw PlatformException(code: 'BOOM', message: 'clear failed');
    }
    return hostAvailable;
  }

  @override
  Future<bool> updateTrips(List<String> titles) async {
    calls.add('updateTrips');
    if (failing) {
      throw PlatformException(code: 'BOOM', message: 'trips failed');
    }
    trips.add(titles);
    return hostAvailable;
  }

  @override
  Future<bool> updateSearchResults({
    required String query,
    required List<CarSearchResult> results,
    required bool failed,
  }) async {
    calls.add('updateSearchResults');
    if (failing) {
      throw PlatformException(code: 'BOOM', message: 'search failed');
    }
    searches.add((query: query, results: results, failed: failed));
    return hostAvailable;
  }

  @override
  Future<bool> startNavigationService() async {
    calls.add('startNavigationService');
    if (failing) {
      throw PlatformException(code: 'BOOM', message: 'service start failed');
    }
    return hostAvailable;
  }

  @override
  Future<bool> stopNavigationService() async {
    calls.add('stopNavigationService');
    if (failing) {
      throw PlatformException(code: 'BOOM', message: 'service stop failed');
    }
    return hostAvailable;
  }
}

/// Places fake: deterministic Photon results or an offline failure.
class FakePlacesRepository extends PlacesRepository {
  FakePlacesRepository({
    this.results = const [],
    this.failing = false,
  });

  final List<PlaceSearchResult> results;
  final bool failing;
  final List<String> queries = [];

  @override
  Future<List<PlaceSearchResult>> searchPhoton({
    required String query,
    double? lat,
    double? lng,
    client,
  }) async {
    queries.add(query);
    if (failing) throw StateError('offline');
    return results;
  }
}

/// Deterministic clock for the >= 2 s throttle tests.
class TestClock {
  DateTime now = DateTime(2026, 10, 24, 12);

  DateTime call() => now;

  void advance(Duration delta) => now = now.add(delta);
}

/// Lets queued microtasks + provider futures settle (listener → push chains).
Future<void> settleCarBridge([int times = 12]) async {
  for (var i = 0; i < times; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

/// Container disposed automatically at the end of the test.
ProviderContainer carTestContainer({
  List<Override> overrides = const [],
}) {
  final container = ProviderContainer(overrides: overrides);
  addTearDown(container.dispose);
  return container;
}

/// Captures [Telemetry.event] calls for assertions (restored on teardown).
class TelemetryCapture {
  final List<({String name, Map<String, Object?> fields})> events = [];

  TelemetryCapture() {
    Telemetry.sink = (name, fields) => events.add((name: name, fields: fields));
    addTearDown(() => Telemetry.sink = Telemetry.debugSink);
  }

  Iterable<Map<String, Object?>> named(String name) =>
      events.where((e) => e.name == name).map((e) => e.fields);

  bool hasEvent(String name, String eventValue) => named(name)
      .any((fields) => fields['event'] == eventValue || fields.values.contains(eventValue));
}
