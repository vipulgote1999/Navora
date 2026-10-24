import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:navora/features/car/car_channel.dart';
import 'package:navora/features/car/car_command_dispatcher.dart';
import 'package:navora/features/home/places/geocode_repository.dart';
import 'package:navora/features/home/providers/map_ui_providers.dart';
import 'package:navora/features/navigation/route_providers.dart';
import 'package:navora/features/trips/data/demo_bhosari_route.dart';
import 'package:navora/features/trips/data/demo_convoy_repository.dart';
import 'package:navora/features/trips/providers/trip_providers.dart';

import 'car_test_support.dart';

/// W0-2: car → phone command dispatch (navora/car/commands EventChannel).
///
/// Pins the contract from the plan card: selectTrip/search/startDemo/
/// endNavigation/toggleMute map onto the same providers and entry points the
/// phone UI uses; unknown commands are ignored and counted; End goes through
/// the single exitNavigation choke point (audit §6.9).

const _mgRoad = PlaceSearchResult(
  title: 'MG Road',
  subtitle: 'MG Road, Pune, India',
  lat: 18.5158,
  lng: 73.8867,
);

const _alandi = PlaceSearchResult(
  title: 'Alandi',
  subtitle: 'Alandi, Pune, India',
  lat: 18.6777,
  lng: 73.8989,
);

ProviderContainer _container({
  FakePlacesRepository? places,
  List<Override> extra = const [],
}) {
  return carTestContainer(overrides: [
    routingRepositoryProvider.overrideWithValue(CarTestRoutingRepository()),
    carSearchRepositoryProvider
        .overrideWithValue(places ?? FakePlacesRepository()),
    myPositionProvider.overrideWith((ref) => carTestOrigin),
    ...extra,
  ]);
}

CarCommandDispatcher _dispatcher(RecordingCarChannel channel) {
  final dispatcher = CarCommandDispatcher(channel: channel);
  addTearDown(dispatcher.detach);
  return dispatcher;
}

void main() {
  test('selectTrip sets selectedTripIdProvider', () async {
    final container = _container();
    final dispatcher = _dispatcher(RecordingCarChannel());

    await dispatcher.dispatch(
      const CarCommand(command: CarChannel.cmdSelectTrip, arg: 'trip_42'),
      container,
    );

    expect(container.read(selectedTripIdProvider), 'trip_42');
  });

  test('endNavigation runs the shared exitNavigation choke point', () async {
    final container = _container(extra: [
      selectedTripIdProvider.overrideWith((ref) => 'trip_1'),
    ]);
    final dispatcher = _dispatcher(RecordingCarChannel());
    container.read(navigatingProvider.notifier).state = true;
    container.read(routeDestinationProvider.notifier).state =
        carTestDestination;

    await dispatcher.dispatch(
      const CarCommand(command: CarChannel.cmdEndNavigation),
      container,
    );

    expect(container.read(navigatingProvider), isFalse);
    expect(container.read(routeDestinationProvider), isNull);
    expect(container.read(routeOriginProvider), isNull);
    expect(container.read(selectedTripIdProvider), isNull);
  });

  test('toggleMute flips mapMutedProvider', () async {
    final container = _container();
    final dispatcher = _dispatcher(RecordingCarChannel());
    expect(container.read(mapMutedProvider), isFalse);

    await dispatcher.dispatch(
      const CarCommand(command: CarChannel.cmdToggleMute),
      container,
    );
    expect(container.read(mapMutedProvider), isTrue);

    await dispatcher.dispatch(
      const CarCommand(command: CarChannel.cmdToggleMute),
      container,
    );
    expect(container.read(mapMutedProvider), isFalse);
  });

  test('startDemo reuses the sheet demo entry (single source of truth)',
      () async {
    final fromCar = _container();
    final fromSheet = _container();
    final dispatcher = _dispatcher(RecordingCarChannel());

    await dispatcher.dispatch(
      const CarCommand(command: CarChannel.cmdStartDemo),
      fromCar,
    );
    // The very same helper the vibe-sheet button calls.
    final offline = await startDemoConvoy(fromSheet.read);
    await settleCarBridge();

    expect(offline, isFalse);
    for (final container in [fromCar, fromSheet]) {
      expect(container.read(navigatingProvider), isTrue);
      expect(container.read(selectedTripIdProvider), demoTripId);
      expect(container.read(demoRepositoryProvider), isNotNull);
      expect(container.read(routeDestinationProvider), demoBhosariDestination);
      expect(container.read(mapFollowModeProvider), FollowMode.me);
    }
    expect(
      fromCar.read(demoRepositoryProvider)!.demoTripId,
      fromSheet.read(demoRepositoryProvider)!.demoTripId,
    );
  });

  test('search sets the query, focuses the field and pushes Photon results',
      () async {
    final places = FakePlacesRepository(results: const [_mgRoad, _alandi]);
    final container = _container(places: places);
    final channel = RecordingCarChannel();
    final dispatcher = _dispatcher(channel);
    final nonceBefore = container.read(searchFieldFocusNonceProvider);

    await dispatcher.dispatch(
      const CarCommand(command: CarChannel.cmdSearch, arg: 'MG Road'),
      container,
    );

    expect(container.read(searchQueryProvider), 'MG Road');
    expect(container.read(searchFieldFocusNonceProvider), nonceBefore + 1);
    expect(places.queries, ['MG Road']);
    expect(channel.searches, hasLength(1));
    expect(channel.searches.single.query, 'MG Road');
    expect(channel.searches.single.failed, isFalse);
    expect(
      channel.searches.single.results.map((result) => result.title),
      ['MG Road', 'Alandi'],
    );
  });

  test('search failure pushes an honest empty result (retry state)', () async {
    final places = FakePlacesRepository(failing: true);
    final container = _container(places: places);
    final channel = RecordingCarChannel();
    final dispatcher = _dispatcher(channel);

    await dispatcher.dispatch(
      const CarCommand(command: CarChannel.cmdSearch, arg: 'Wagholi'),
      container,
    );

    // UI state stays usable; the car gets an explicit failure, not a throw.
    expect(container.read(searchQueryProvider), 'Wagholi');
    expect(channel.searches.single.failed, isTrue);
    expect(channel.searches.single.results, isEmpty);
  });

  test('search shorter than 3 chars degrades without a network call',
      () async {
    final places = FakePlacesRepository(results: const [_mgRoad]);
    final container = _container(places: places);
    final channel = RecordingCarChannel();
    final dispatcher = _dispatcher(channel);

    await dispatcher.dispatch(
      const CarCommand(command: CarChannel.cmdSearch, arg: 'MG'),
      container,
    );

    expect(places.queries, isEmpty);
    expect(channel.searches.single.results, isEmpty);
    expect(channel.searches.single.failed, isFalse);
  });

  test('selectSearchResult starts guidance to the pushed result', () async {
    final places = FakePlacesRepository(results: const [_mgRoad, _alandi]);
    final container = _container(places: places);
    final dispatcher = _dispatcher(RecordingCarChannel());

    await dispatcher.dispatch(
      const CarCommand(command: CarChannel.cmdSearch, arg: 'Alandi'),
      container,
    );
    await dispatcher.dispatch(
      const CarCommand(
        command: CarChannel.cmdSelectSearchResult,
        arg: '1',
      ),
      container,
    );

    expect(container.read(searchFocusProvider)?.title, 'Alandi');
    expect(container.read(navigatingProvider), isTrue);
    expect(
      container.read(routeDestinationProvider),
      const LatLng(18.6777, 73.8989),
    );
    expect(container.read(mapFollowModeProvider), FollowMode.me);
  });

  test('selectSearchResult with a stale index is ignored, never throws',
      () async {
    final container = _container();
    final dispatcher = _dispatcher(RecordingCarChannel());

    await dispatcher.dispatch(
      const CarCommand(
        command: CarChannel.cmdSelectSearchResult,
        arg: '7',
      ),
      container,
    );
    await dispatcher.dispatch(
      const CarCommand(
        command: CarChannel.cmdSelectSearchResult,
        arg: 'not-a-number',
      ),
      container,
    );

    expect(container.read(navigatingProvider), isFalse);
    expect(container.read(searchFocusProvider), isNull);
  });

  test('unknown commands are ignored and counted in telemetry', () async {
    final telemetry = TelemetryCapture();
    final container = _container();
    final dispatcher = _dispatcher(RecordingCarChannel());

    await dispatcher.dispatch(
      const CarCommand(command: 'warpDrive', arg: 'warp 9'),
      container,
    );

    expect(container.read(navigatingProvider), isFalse);
    expect(container.read(selectedTripIdProvider), isNull);
    expect(telemetry.named('car_command'), isNotEmpty);
    expect(
      telemetry.named('car_command').any((fields) =>
          fields['event'] == 'unknown' || fields['command'] == 'warpDrive'),
      isTrue,
    );
  });

  test('attach dispatches the EventChannel stream in order and detaches',
      () async {
    final container = _container();
    final commands = StreamController<CarCommand>();
    addTearDown(commands.close);
    final dispatcher = CarCommandDispatcher(
      channel: RecordingCarChannel(),
      commands: commands.stream,
    );
    addTearDown(dispatcher.detach);
    dispatcher.attach(container);

    commands.add(const CarCommand(command: CarChannel.cmdToggleMute));
    await settleCarBridge();
    expect(container.read(mapMutedProvider), isTrue);

    commands.add(
      const CarCommand(command: CarChannel.cmdSelectTrip, arg: 'trip_7'),
    );
    await settleCarBridge();
    expect(container.read(selectedTripIdProvider), 'trip_7');

    await dispatcher.detach();
    commands.add(const CarCommand(command: CarChannel.cmdToggleMute));
    await settleCarBridge();
    expect(container.read(mapMutedProvider), isTrue);
  });
}
