import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';
import 'package:navora/features/home/places/geocode_repository.dart';
import 'package:navora/features/home/places/places_repository.dart';
import 'package:navora/features/home/providers/map_ui_providers.dart';
import 'package:navora/features/navigation/route_providers.dart';
import 'package:navora/shared/services/telemetry.dart';

import 'car_channel.dart';
import 'car_navigation_snapshot.dart';

/// Keyless Photon lookup used by the car `search` command.
///
/// Overridden in tests; production reuses the same [PlacesRepository] the
/// phone search bar uses (single keyless provider, no new dependency).
final carSearchRepositoryProvider = Provider<PlacesRepository>((ref) {
  return PlacesRepository();
});

/// Minimum query length before a Photon request (matches the phone bar).
const carSearchMinChars = 3;

/// Executes commands the native car face posts over
/// EventChannel `navora/car/commands` on the phone providers.
///
/// Every command maps onto the same providers/entry points the phone UI uses:
/// selectTrip -> [selectedTripIdProvider], search -> [searchQueryProvider] +
/// search focus + Photon results pushed back to the car, startDemo ->
/// [startDemoConvoy] (the vibe-sheet entry), endNavigation ->
/// [exitNavigationFrom] (the single exit choke point, audit §6.9),
/// toggleMute -> [mapMutedProvider], selectSearchResult -> [startRouteTo].
/// Unknown commands are ignored and counted in telemetry (forward compat).
class CarCommandDispatcher {
  CarCommandDispatcher({CarChannel? channel, this.commands})
      : _channel = channel ?? CarChannel();

  final CarChannel _channel;

  /// Car command source; production leaves it null so [attach] listens to the
  /// channel EventChannel. Injectable for tests.
  final Stream<CarCommand>? commands;

  StreamSubscription<CarCommand>? _subscription;
  ProviderContainer? _container;

  /// Rows last pushed to the car; the native row index maps into this list.
  List<CarSearchResult> _lastSearchResults = const [];

  /// Subscribes to the car command EventChannel. Idempotent.
  void attach(ProviderContainer container) {
    if (_container != null) return;
    _container = container;
    final source = commands ?? _channel.commands;
    _subscription = source.listen((command) {
      unawaited(dispatch(command, container));
    });
  }

  /// Cancels the EventChannel subscription.
  Future<void> detach() async {
    await _subscription?.cancel();
    _subscription = null;
    _container = null;
  }

  /// Executes one command. Never throws: a bad command (or a broken host
  /// while answering a search) is logged and the phone stays usable.
  Future<void> dispatch(
    CarCommand command,
    ProviderContainer container,
  ) async {
    try {
      switch (command.command) {
        case CarChannel.cmdSelectTrip:
          _selectTrip(container, command.arg);
        case CarChannel.cmdEndNavigation:
          exitNavigationFrom(container.read);
          Telemetry.event('car_command', {'event': 'end_navigation'});
        case CarChannel.cmdToggleMute:
          final muted = container.read(mapMutedProvider);
          container.read(mapMutedProvider.notifier).state = !muted;
          Telemetry.event('car_command', {'event': 'toggle_mute', 'muted': !muted});
        case CarChannel.cmdStartDemo:
          final offline = await startDemoConvoy(container.read);
          Telemetry.event(
            'car_command',
            {'event': 'start_demo', 'offline': offline},
          );
        case CarChannel.cmdSearch:
          await _search(container, command.arg);
        case CarChannel.cmdSelectSearchResult:
          _selectSearchResult(container, command.arg);
        default:
          Telemetry.event('car_command', {
            'event': 'unknown',
            'command': command.command,
          });
      }
    } catch (error) {
      Telemetry.event('car_command', {
        'event': 'dispatch_failed',
        'command': command.command,
        'error': '${error.runtimeType}',
      });
    }
  }

  void _selectTrip(ProviderContainer container, String rawArg) {
    final tripId = rawArg.trim();
    if (tripId.isEmpty) {
      Telemetry.event('car_command', {'event': 'ignore_empty_trip'});
      return;
    }
    container.read(selectedTripIdProvider.notifier).state = tripId;
    Telemetry.event('car_command', {
      'event': 'select_trip',
      'tripId': tripId,
    });
  }

  /// Search flow: mirror the query into the phone search field (so the phone
  /// UI reflects what was typed in the car), then resolve Photon on the phone
  /// and push car-safe rows back. An offline failure is pushed as `failed:
  /// true` so the head unit can offer a retry instead of a false empty state.
  Future<void> _search(ProviderContainer container, String rawQuery) async {
    final query = rawQuery.trim();
    if (query.isEmpty) {
      Telemetry.event('car_command', {'event': 'ignore_empty_search'});
      return;
    }
    container.read(searchQueryProvider.notifier).state = query;
    final nonce = container.read(searchFieldFocusNonceProvider);
    container.read(searchFieldFocusNonceProvider.notifier).state = nonce + 1;

    var rows = <CarSearchResult>[];
    var failed = false;
    if (query.length >= carSearchMinChars) {
      final me = container.read(myPositionProvider);
      try {
        final results = await container
            .read(carSearchRepositoryProvider)
            .searchPhoton(
              query: query,
              lat: me?.latitude,
              lng: me?.longitude,
            );
        rows = [
          for (final result in results)
            CarSearchResult(
              title: result.title,
              subtitle: result.subtitle,
              lat: result.lat,
              lng: result.lng,
            ),
        ].where((row) => row.isValid).take(CarSearchResult.maxResults).toList();
      } catch (_) {
        failed = true;
      }
    }
    // Cache exactly what the car will display so a row index maps 1:1.
    _lastSearchResults = List<CarSearchResult>.unmodifiable(rows);

    try {
      await _channel.updateSearchResults(
        query: query,
        results: _lastSearchResults,
        failed: failed,
      );
    } catch (error) {
      Telemetry.event('car_command', {
        'event': 'search_push_failed',
        'error': '${error.runtimeType}',
      });
    }
    Telemetry.event('car_command', {
      'event': 'search',
      'query': query,
      'count': _lastSearchResults.length,
      'failed': failed,
    });
  }

  /// Car row tap: start guidance to the cached Photon result (same entry as
  /// tapping a search result on the phone). Stale/unknown indexes are ignored.
  void _selectSearchResult(ProviderContainer container, String rawArg) {
    final index = int.tryParse(rawArg.trim());
    if (index == null ||
        index < 0 ||
        index >= _lastSearchResults.length) {
      Telemetry.event('car_command', {
        'event': 'stale_search_result',
        'arg': rawArg,
      });
      return;
    }
    final row = _lastSearchResults[index];
    container.read(searchFocusProvider.notifier).state = PlaceSearchResult(
      title: row.title,
      subtitle: row.subtitle,
      lat: row.lat,
      lng: row.lng,
    );
    startRouteTo(container.read, LatLng(row.lat, row.lng));
    Telemetry.event('car_command', {
      'event': 'select_search_result',
      'title': row.title,
    });
  }
}
