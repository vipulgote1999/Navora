import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navora/features/car/car_channel.dart';
import 'package:navora/features/car/car_navigation_snapshot.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('CarNavigationSnapshot contract (must match CarBridge.kt / CarNavState.kt)', () {
    test('channel + keys stay in sync with native', () {
      expect(CarNavigationSnapshot.channelName, 'navora/car');
      expect(CarChannel.methodUpdate, 'updateNavigation');
      expect(CarChannel.methodClear, 'clearNavigation');
      expect(CarChannel.methodTrips, 'updateTrips');
      expect(CarNavigationSnapshot.keyDestination, 'destination');
      expect(CarNavigationSnapshot.keyDistanceM, 'distanceM');
      expect(CarNavigationSnapshot.keyDurationS, 'durationS');
    });

    test('rejects empty destination and negative values', () {
      expect(
        const CarNavigationSnapshot(
          destination: '  ', distanceM: 10, durationS: 5).isValid,
        isFalse);
      expect(
        const CarNavigationSnapshot(
          destination: 'Wagholi', distanceM: -1, durationS: 5).isValid,
        isFalse);
      expect(
        const CarNavigationSnapshot(
          destination: 'Wagholi', distanceM: 10, durationS: -2).isValid,
        isFalse);
      expect(
        const CarNavigationSnapshot(
          destination: 'Wagholi', distanceM: 8200, durationS: 720).isValid,
        isTrue);
    });

    test('truncates to car limits (40 title / 120 text / clamp range)', () {
      final long = List.filled(200, 'A').join();
      final s = CarNavigationSnapshot(
        destination: long, maneuverText: long, road: long,
        distanceM: 1e12, durationS: 1 << 30, stepM: -0.0);
      final map = s.toMap();
      expect((map['destination'] as String).length,
          CarNavigationSnapshot.maxTitleChars);
      expect((map['maneuverText'] as String).length,
          CarNavigationSnapshot.maxTextChars);
      expect((map['road'] as String).length,
          CarNavigationSnapshot.maxTitleChars);
      expect((map['distanceM'] as num).toDouble() <= 9999999, isTrue);
      expect((map['durationS'] as num).toInt() <= 99999, isTrue);
    });

    test('sanitizeTitles mirrors native: trim, drop empty, dedupe, cap 6', () {
      final out = CarNavigationSnapshot.sanitizeTitles([
        '  Weekend Convoy  ', '', '   ', 'Weekend Convoy',
        'Bhosari Demo', 'Airport Run', 'Trip 4', 'Trip 5', 'Trip 6', 'Trip 7',
        'A very long trip title that definitely exceeds forty characters limit here',
      ]);
      expect(out.length, CarNavigationSnapshot.maxTrips);
      expect(out.first, 'Weekend Convoy');
      expect(out.contains(''), isFalse);
      expect(out.toSet().length, out.length);
      expect(out.every((t) => t.length <= CarNavigationSnapshot.maxTitleChars), isTrue);
    });
  });

  group('CarChannel method calls', () {
    const channelName = 'navora/car';
    final calls = <MethodCall>[];

    setUp(() {
      calls.clear();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel(channelName),
        (call) async {
          calls.add(call);
          return true;
        },
      );
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(const MethodChannel(channelName), null);
    });

    test('updateNavigation sends snapshot map and returns true', () async {
      final ch = CarChannel();
      final ok = await ch.updateNavigation(const CarNavigationSnapshot(
        destination: 'Wagholi, Pune',
        maneuverText: 'Head north toward Nagar Road',
        road: 'Nagar Road',
        distanceM: 8200,
        durationS: 720,
        stepM: 350,
      ));
      expect(ok, isTrue);
      expect(calls.single.method, 'updateNavigation');
      final args = calls.single.arguments as Map;
      expect(args['destination'], 'Wagholi, Pune');
      expect(args['distanceM'], 8200);
    });

    test('updateNavigation short-circuits invalid snapshots (no platform call)', () async {
      final ch = CarChannel();
      final ok = await ch.updateNavigation(const CarNavigationSnapshot(
        destination: '', distanceM: 0, durationS: 0));
      expect(ok, isFalse);
      expect(calls, isEmpty);
    });

    test('updateTrips sanitizes before sending', () async {
      final ch = CarChannel();
      final ok = await ch.updateTrips([' A ', '', 'A', 'B']);
      expect(ok, isTrue);
      final args = calls.single.arguments as Map;
      expect(args['titles'], ['A', 'B']);
    });

    test('returns false when no host (MissingPluginException)', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(const MethodChannel(channelName), null);
      final ch = CarChannel();
      // No handler + no native host: invokeMethod throws MissingPluginException
      // on the test binding; wrapper must map it to false, not throw.
      final ok = await ch.updateTrips(['x']);
      expect(ok, isFalse);
    });
  });

  // W0-2: the live bridge (CarSyncController/CarCommandDispatcher) extends the
  // Dart<->Kotlin contract. Every name below must exist verbatim in
  // android/app/src/main/kotlin/com/navora/navora/car/CarBridge.kt.
  group('W0-2 bridge contract (must match CarBridge.kt / CarNavState.kt)', () {
    test('service + search + event-channel names mirror native', () {
      expect(CarChannel.methodSearchResults, 'updateSearchResults');
      expect(CarChannel.methodServiceStart, 'startNavigationService');
      expect(CarChannel.methodServiceStop, 'stopNavigationService');
      expect(CarChannel.eventChannelName, 'navora/car/commands');
      expect(CarChannel.keyCommand, 'command');
      expect(CarChannel.keyArg, 'arg');
      expect(CarChannel.keyAtMs, 'atMs');
      expect(CarNavigationSnapshot.keySearchQuery, 'query');
      expect(CarNavigationSnapshot.keySearchResults, 'results');
      expect(CarNavigationSnapshot.keySearchFailed, 'failed');
    });

    test('car command names mirror native', () {
      expect(CarChannel.cmdSelectTrip, 'selectTrip');
      expect(CarChannel.cmdSearch, 'search');
      expect(CarChannel.cmdStartDemo, 'startDemo');
      expect(CarChannel.cmdEndNavigation, 'endNavigation');
      expect(CarChannel.cmdToggleMute, 'toggleMute');
      expect(CarChannel.cmdSelectSearchResult, 'selectSearchResult');
    });

    test('CarCommand.tryParse accepts the native payload, rejects junk', () {
      final command = CarCommand.tryParse({
        'command': 'selectTrip',
        'arg': 'trip_1',
        'atMs': 42,
      });
      expect(command, isNotNull);
      expect(command!.command, 'selectTrip');
      expect(command.arg, 'trip_1');
      expect(command.atMs, 42);
      expect(CarCommand.tryParse(null), isNull);
      expect(CarCommand.tryParse('selectTrip'), isNull);
      expect(CarCommand.tryParse({'arg': 'missing command'}), isNull);
      expect(CarCommand.tryParse({'command': '  '}), isNull);
      expect(
        CarCommand.tryParse({'command': 'endNavigation'})!.arg,
        '',
      );
    });

    test('CarSearchResult sanitizes to car limits (40/120/5)', () {
      final long = List.filled(200, 'A').join();
      final rows = [
        for (var i = 0; i < 8; i++)
          CarSearchResult(
            title: 'Place $i',
            subtitle: 'Street $i, Pune',
            lat: 18.5 + i.toDouble() / 100,
            lng: 73.9,
          ),
      ];
      final maps = CarSearchResult.sanitizeList(rows);
      expect(maps, hasLength(CarSearchResult.maxResults));
      expect(maps.first[CarNavigationSnapshot.keySearchTitle], 'Place 0');

      final bad = CarSearchResult(
        title: 'Nowhere',
        subtitle: '',
        lat: 200,
        lng: -400,
      );
      expect(bad.isValid, isFalse);
      expect(CarSearchResult.sanitizeList([bad]), isEmpty);

      final longRow = CarSearchResult(
        title: '  $long  ',
        subtitle: long,
        lat: 18.6,
        lng: 73.9,
      );
      final map = longRow.toMap();
      expect(
        (map[CarNavigationSnapshot.keySearchTitle] as String).length,
        CarNavigationSnapshot.maxTitleChars,
      );
      expect(
        (map[CarNavigationSnapshot.keySearchSubtitle] as String).length,
        CarNavigationSnapshot.maxTextChars,
      );
    });

    test('updateSearchResults sends the sanitized payload', () async {
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel(CarChannel.methodChannelName),
        (call) async {
          calls.add(call);
          return true;
        },
      );
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
                const MethodChannel(CarChannel.methodChannelName), null);
      });
      final channel = CarChannel();
      final ok = await channel.updateSearchResults(
        query: 'Alandi',
        results: const [
          CarSearchResult(
            title: 'Alandi',
            subtitle: 'Alandi, Pune',
            lat: 18.6777,
            lng: 73.8989,
          ),
        ],
        failed: false,
      );
      expect(ok, isTrue);
      expect(calls.single.method, 'updateSearchResults');
      final args = calls.single.arguments as Map;
      expect(args[CarNavigationSnapshot.keySearchQuery], 'Alandi');
      expect(args[CarNavigationSnapshot.keySearchFailed], isFalse);
      final results = args[CarNavigationSnapshot.keySearchResults] as List;
      expect(results, hasLength(1));
      expect((results.single as Map)['title'], 'Alandi');
    });

    test('service methods return false when no host handles them', () async {
      final channel = CarChannel();
      expect(await channel.startNavigationService(), isFalse);
      expect(await channel.stopNavigationService(), isFalse);
    });

    test('commands stream parses native events and swallows stream errors',
        () async {
      final parsed = CarChannel(
        eventChannel: _FakeEventChannel(Stream<dynamic>.fromIterable([
          {'command': 'toggleMute', 'arg': '', 'atMs': 1},
          {'command': 'endNavigation', 'arg': '', 'atMs': 2},
        ])),
      );
      final commands = await parsed.commands.toList();
      expect(commands.map((c) => c.command), ['toggleMute', 'endNavigation']);

      final failing = CarChannel(
        eventChannel: _FakeEventChannel(
          Stream<dynamic>.error(PlatformException(code: 'NO_HOST')),
        ),
      );
      expect(await failing.commands.toList(), isEmpty);
    });
  });
}

/// EventChannel test double: lets the bridge test feed raw native payloads
/// without a platform host.
class _FakeEventChannel extends EventChannel {
  _FakeEventChannel(this._events) : super('navora/car/commands#fake');

  final Stream<dynamic> _events;

  @override
  Stream<dynamic> receiveBroadcastStream([dynamic arguments]) => _events;
}
