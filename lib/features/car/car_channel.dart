import 'package:flutter/services.dart';
import 'package:navora/shared/services/telemetry.dart';

import 'car_navigation_snapshot.dart';

/// One command posted by the native car face (EventChannel
/// `navora/car/commands`) for Dart to execute on the phone.
///
/// Mirrors the `CarNavState.postCarCommand` payload in CarBridge.kt.
class CarCommand {
  final String command;
  final String arg;
  final int atMs;

  const CarCommand({required this.command, this.arg = '', this.atMs = 0});

  /// Parses a raw EventChannel event. Malformed payloads return null so the
  /// dispatcher never sees a half-built command (forward compatible: an
  /// unknown-but-well-formed command is kept and ignored by the dispatcher).
  static CarCommand? tryParse(Object? event) {
    if (event is! Map) return null;
    final rawCommand = event[CarChannel.keyCommand];
    if (rawCommand is! String) return null;
    final command = rawCommand.trim();
    if (command.isEmpty) return null;
    final rawArg = event[CarChannel.keyArg];
    final rawAtMs = event[CarChannel.keyAtMs];
    return CarCommand(
      command: command,
      arg: rawArg is String ? rawArg : '',
      atMs: rawAtMs is num ? rawAtMs.toInt() : 0,
    );
  }
}

/// Thin wrapper over MethodChannel('navora/car') + EventChannel
/// ('navora/car/commands').
///
/// Dart remains the source of truth (route_providers / tracking_controller);
/// this only mirrors the snapshot into CarNavState for the head unit and
/// receives car-button commands back. No-ops with false when the host is
/// unavailable (iOS, desktop, tests) - every method never throws and never
/// blocks the phone UI.
class CarChannel {
  static const methodChannelName = CarNavigationSnapshot.channelName;
  static const eventChannelName = 'navora/car/commands';
  static const methodUpdate = 'updateNavigation';
  static const methodClear = 'clearNavigation';
  static const methodTrips = 'updateTrips';
  static const methodGetState = 'getState';
  static const methodSearchResults = 'updateSearchResults';
  static const methodServiceStart = 'startNavigationService';
  static const methodServiceStop = 'stopNavigationService';

  /// EventChannel payload keys (must match MainActivity).
  static const keyCommand = 'command';
  static const keyArg = 'arg';
  static const keyAtMs = 'atMs';

  /// Car -> phone command names (must match CarBridge.kt CMD_*).
  static const cmdSelectTrip = 'selectTrip';
  static const cmdSearch = 'search';
  static const cmdStartDemo = 'startDemo';
  static const cmdEndNavigation = 'endNavigation';
  static const cmdToggleMute = 'toggleMute';
  static const cmdSelectSearchResult = 'selectSearchResult';

  final MethodChannel channel;
  final EventChannel eventChannel;

  CarChannel({MethodChannel? channel, EventChannel? eventChannel})
      : channel = channel ?? const MethodChannel(methodChannelName),
        eventChannel = eventChannel ?? const EventChannel(eventChannelName);

  /// Commands posted by the car host. Parsed, malformed events dropped and
  /// stream errors (no host / plugin missing) swallowed + telemetry-counted:
  /// listening must never crash or spam the UI the way a raw EventChannel
  /// error would.
  Stream<CarCommand> get commands {
    return eventChannel
        .receiveBroadcastStream()
        .map<CarCommand?>((event) => CarCommand.tryParse(event))
        .where((command) => command != null)
        .cast<CarCommand>()
        .handleError((Object error) {
      Telemetry.event('car_command_stream_error', {
        'error': '${error.runtimeType}',
      });
    });
  }

  /// Pushes the active guidance snapshot to the car. Returns false when
  /// invalid or when no native host handles the call.
  Future<bool> updateNavigation(CarNavigationSnapshot snapshot) async {
    if (!snapshot.isValid) return false;
    return (await _invoke(methodUpdate, snapshot.toMap())) ?? false;
  }

  Future<bool> clearNavigation() async =>
      await _invoke(methodClear, null) ?? false;

  Future<bool> updateTrips(List<String> titles) async =>
      await _invoke(methodTrips, {
        CarNavigationSnapshot.keyTitles:
            CarNavigationSnapshot.sanitizeTitles(titles),
      }) ??
      false;

  /// Pushes the car-search rows (Photon results resolved on the phone).
  /// [failed] lets the car show an honest retry state instead of pretending
  /// the query returned nothing.
  Future<bool> updateSearchResults({
    required String query,
    required List<CarSearchResult> results,
    required bool failed,
  }) async =>
      await _invoke(methodSearchResults, {
        CarNavigationSnapshot.keySearchQuery: query.trim(),
        CarNavigationSnapshot.keySearchResults:
            CarSearchResult.sanitizeList(results),
        CarNavigationSnapshot.keySearchFailed: failed,
      }) ??
      false;

  /// Starts the navigation foreground service (ongoing notification).
  Future<bool> startNavigationService() async =>
      await _invoke(methodServiceStart, null) ?? false;

  /// Stops the navigation foreground service on navigation exit.
  Future<bool> stopNavigationService() async =>
      await _invoke(methodServiceStop, null) ?? false;

  /// Invokes [method], mapping every platform failure to null so callers
  /// can distinguish "host said false" from "host threw/absent".
  Future<bool?> _invoke(String method, Object? arguments) async {
    try {
      final ok = await channel.invokeMethod<bool>(method, arguments);
      return ok ?? true;
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }
}
