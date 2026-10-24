import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:navora/app.dart';
import 'package:navora/features/car/car_channel.dart';
import 'package:navora/features/car/car_sync_controller.dart';
import 'package:navora/features/home/providers/map_ui_providers.dart';
import 'package:navora/features/navigation/route_providers.dart';
import 'package:navora/features/trips/data/mock_trip_datasource.dart';
import 'package:navora/features/trips/providers/trip_providers.dart';
import 'package:navora/shared/models/trip.dart';

import 'car_test_support.dart';

/// W0-2: live phone → car navigation sync (CarSyncController).
///
/// Regression guards pinned here: audit §6.3 (car sync only reads providers,
/// never sets navigating), §6.9 (exit is the shared exitNavigation choke
/// point), §6.12 (snapshot validation + 6-trip cap preserved), §6.13 (no
/// second position listener — the controller subscribes to the existing
/// providers only).

/// Container wired for guided navigation: a fake OSRM repository plus route
/// endpoints; the visible cross-turn state starts in explore mode.
ProviderContainer _navContainer({
  List<Override> extra = const [],
  CarTestRoutingRepository? routing,
}) {
  return carTestContainer(overrides: [
    routingRepositoryProvider
        .overrideWithValue(routing ?? CarTestRoutingRepository()),
    routeOriginProvider.overrideWith((ref) => carTestOrigin),
    routeDestinationProvider.overrideWith((ref) => carTestDestination),
    ...extra,
  ]);
}

void main() {
  group('CarSyncController navigation push', () {
    test('navigating with a route pushes one car-safe snapshot', () async {
      final channel = RecordingCarChannel();
      final clock = TestClock();
      final container = _navContainer();
      container.read(myPositionProvider.notifier).state = carTestOrigin;
      container.read(navigatingProvider.notifier).state = true;

      final controller = CarSyncController(
        channel: channel,
        clock: clock.call,
      );
      addTearDown(controller.detach);
      controller.attach(container);
      await settleCarBridge();

      expect(channel.navigation, hasLength(1));
      final snapshot = channel.navigation.single;
      expect(snapshot.isValid, isTrue);
      expect(snapshot.destination, isNotEmpty);
      expect(snapshot.maneuverText, 'Head north');
      expect(snapshot.road, 'NH48');
      expect(snapshot.distanceM, 2300.5);
      expect(snapshot.durationS, 320);
      expect(snapshot.stepM, closeTo(0, 0.001));
      expect(
        channel.calls.where((call) => call == 'updateNavigation'),
        hasLength(1),
      );
      // The foreground service starts with the first push.
      expect(channel.calls, contains('startNavigationService'));
    });

    test('throttle: >=2 s AND (>=20 m move or step change)', () async {
      final channel = RecordingCarChannel();
      final clock = TestClock();
      final container = _navContainer();
      container.read(myPositionProvider.notifier).state = carTestOrigin;
      container.read(navigatingProvider.notifier).state = true;

      final controller = CarSyncController(
        channel: channel,
        clock: clock.call,
      );
      addTearDown(controller.detach);
      controller.attach(container);
      await settleCarBridge();
      expect(channel.navigation, hasLength(1));

      // Inside the 2 s window even a 40 m move must not push.
      clock.advance(const Duration(seconds: 1));
      container.read(myPositionProvider.notifier).state =
          const LatLng(18.65486, 73.9412); // ~40 m north
      await controller.syncNow();
      expect(channel.navigation, hasLength(1));

      // Past 2 s with a real move: another push.
      clock.advance(const Duration(seconds: 1, milliseconds: 100));
      container.read(myPositionProvider.notifier).state =
          const LatLng(18.65508, 73.9412); // 25 m further
      await controller.syncNow();
      expect(channel.navigation, hasLength(2));

      // Past 2 s but no move and no step change: throttled.
      clock.advance(const Duration(seconds: 1, milliseconds: 100));
      await controller.syncNow();
      expect(channel.navigation, hasLength(2));

      // A step change after the window pushes the new maneuver.
      clock.advance(const Duration(seconds: 1, milliseconds: 100));
      container.read(myPositionProvider.notifier).state =
          const LatLng(18.6580, 73.9450); // turn location (step 2)
      await controller.syncNow();
      expect(channel.navigation, hasLength(3));
      expect(channel.navigation.last.maneuverText,
          'Turn right onto MG Road');
    });

    test('exit clears the car face and stops the foreground service',
        () async {
      final channel = RecordingCarChannel();
      final clock = TestClock();
      final container = _navContainer();
      container.read(myPositionProvider.notifier).state = carTestOrigin;
      container.read(navigatingProvider.notifier).state = true;

      final controller = CarSyncController(
        channel: channel,
        clock: clock.call,
      );
      addTearDown(controller.detach);
      controller.attach(container);
      await settleCarBridge();
      expect(channel.calls, contains('startNavigationService'));

      // End navigation (phone or car): the shared exit choke point runs.
      container.read(navigatingProvider.notifier).state = false;
      await settleCarBridge();

      expect(
        channel.calls,
        containsAllInOrder([
          'startNavigationService',
          'clearNavigation',
          'stopNavigationService',
        ]),
      );
      // Idle syncs must not spam the native side.
      final before = channel.calls.length;
      await controller.syncNow();
      expect(channel.calls.length, before);
    });

    test('platform exceptions are swallowed, logged, UI state unaffected',
        () async {
      final telemetry = TelemetryCapture();
      final channel = RecordingCarChannel(failing: true);
      final clock = TestClock();
      final container = _navContainer();
      container.read(myPositionProvider.notifier).state = carTestOrigin;
      container.read(navigatingProvider.notifier).state = true;

      final controller = CarSyncController(
        channel: channel,
        clock: clock.call,
      );
      addTearDown(controller.detach);
      controller.attach(container);
      await settleCarBridge();

      // No exception escaped and the UI providers are untouched.
      expect(container.read(navigatingProvider), isTrue);
      expect(telemetry.events, isNotEmpty);
      expect(
        telemetry.named('car_sync').any(
              (fields) => '${fields['event']}'.contains('failed') ||
                  '${fields['event']}'.contains('unavailable'),
            ),
        isTrue,
      );

      // Exit through a throwing host must not throw either.
      container.read(navigatingProvider.notifier).state = false;
      await settleCarBridge();
      expect(container.read(navigatingProvider), isFalse);
    });

    test('missing native host returns false, logs, never throws', () async {
      final telemetry = TelemetryCapture();
      final channel = RecordingCarChannel(hostAvailable: false);
      final clock = TestClock();
      final container = _navContainer();
      container.read(myPositionProvider.notifier).state = carTestOrigin;
      container.read(navigatingProvider.notifier).state = true;

      final controller = CarSyncController(
        channel: channel,
        clock: clock.call,
      );
      addTearDown(controller.detach);
      controller.attach(container);
      await settleCarBridge();

      expect(channel.navigation, isEmpty);
      expect(
        channel.calls.where((call) => call == 'updateNavigation'),
        hasLength(1),
      );
      expect(container.read(navigatingProvider), isTrue);
      expect(telemetry.named('car_sync'), isNotEmpty);
    });
  });

  group('CarSyncController trip list', () {
    test('pushes sanitized titles capped at six (audit §6.12)', () async {
      final repo = MockTripDataSource();
      // Seeded directly so no async join-code generation is needed.
      repo.trips['t1'] = _trip('  Trip One  ');
      repo.trips['t2'] = _trip('Trip Two');
      repo.trips['t3'] = _trip('Trip Three');
      repo.trips['t4'] = _trip('Trip Four');
      repo.trips['t5'] = _trip('Trip Five');
      repo.trips['t6'] = _trip('Trip Six');
      repo.trips['t7'] = _trip('Trip Seven');
      repo.trips['t8'] = _trip('Trip Eight');

      final channel = RecordingCarChannel();
      final clock = TestClock();
      final container = carTestContainer(overrides: [
        routingRepositoryProvider
            .overrideWithValue(CarTestRoutingRepository()),
        tripRepositoryProvider.overrideWithValue(repo),
      ]);
      final controller = CarSyncController(
        channel: channel,
        clock: clock.call,
      );
      addTearDown(controller.detach);
      controller.attach(container);
      await settleCarBridge();

      expect(channel.trips, isNotEmpty);
      final titles = channel.trips.last;
      expect(titles, hasLength(6));
      expect(titles.first, 'Trip One');
      expect(
        channel.calls.where((call) => call == 'updateTrips'),
        hasLength(1),
      );
    });
  });

  group('CarBridgeHost (app.dart wiring)', () {
    testWidgets('instantiated once and pushes while guiding', (t) async {
      final channel = RecordingCarChannel();
      final container = _navContainer();
      await t.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: CarBridgeHost(
            channel: channel,
            commands: Stream<CarCommand>.empty(),
            child: const SizedBox.shrink(),
          ),
        ),
      );
      container.read(myPositionProvider.notifier).state = carTestOrigin;
      container.read(navigatingProvider.notifier).state = true;
      await t.pump();
      await t.pump();

      expect(channel.navigation, hasLength(1));
      expect(
        channel.calls.where((call) => call == 'startNavigationService'),
        hasLength(1),
      );
    });

    testWidgets('no Android host: EventChannel/plugin errors are swallowed',
        (t) async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      await t.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const CarBridgeHost(child: SizedBox.shrink()),
        ),
      );
      await t.pump();
      container.read(navigatingProvider.notifier).state = true;
      await t.pump();
      await t.pump();
      expect(t.takeException(), isNull);
    });
  });
}

Trip _trip(String name) => Trip(
      id: 'id-$name',
      name: name,
      origin: 'Pune',
      destination: 'Lonavala',
      status: TripStatus.planning,
      hostUid: 'mock-uid',
      joinCode: 'TRIP-AB12',
      maxParticipants: 5,
    );
