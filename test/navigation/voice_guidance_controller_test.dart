import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:navora/features/home/providers/map_ui_providers.dart';
import 'package:navora/features/home/widgets/map_fabs.dart';
import 'package:navora/features/home/widgets/nav_banner.dart';
import 'package:navora/features/navigation/route_models.dart';
import 'package:navora/features/navigation/route_providers.dart';
import 'package:navora/features/navigation/voice/announcement_policy.dart';
import 'package:navora/features/navigation/voice/voice_guidance_controller.dart';
import 'package:navora/features/navigation/voice/voice_guidance_host.dart';

/// Controllable clock for the host/policy repeat guard in widget tests.
class _Clock {
  DateTime now = DateTime(2026, 1, 1, 9, 0);

  DateTime call() => now;

  void advance([Duration by = const Duration(seconds: 5)]) {
    now = now.add(by);
  }
}

/// Test double for the platform TTS engine: records the call order instead of
/// touching a device engine.
class _FakeTts implements TtsAdapter {
  _FakeTts({this.available = true, this.languageAvailable = true});

  bool available;
  bool languageAvailable;
  bool throwOnAvailable = false;
  bool throwOnSpeak = false;

  final List<String> events = [];
  final List<String> spoken = [];
  final List<String> languages = [];
  final List<double> rates = [];
  int flushCount = 0;

  @override
  Future<bool> isAvailable() async {
    events.add('isAvailable');
    if (throwOnAvailable) throw StateError('no TTS engine');
    return available;
  }

  @override
  Future<bool> isLanguageAvailable(String language) async {
    events.add('isLanguageAvailable:$language');
    return languageAvailable;
  }

  @override
  Future<void> setLanguage(String language) async {
    events.add('setLanguage:$language');
    languages.add(language);
  }

  @override
  Future<void> setSpeechRate(double rate) async {
    events.add('setSpeechRate:$rate');
    rates.add(rate);
  }

  @override
  Future<void> speak(String text) async {
    if (throwOnSpeak) throw StateError('speak failed');
    events.add('speak:$text');
    spoken.add(text);
  }

  @override
  Future<void> flush() async {
    events.add('flush');
    flushCount++;
  }
}

Announcement _announcement(String text) => Announcement(
      kind: AnnouncementKind.maneuver,
      threshold: AnnouncementThreshold.stepChange,
      text: text,
      stepIndex: 1,
      distanceM: 200,
      spokenAt: DateTime(2026, 1, 1, 9),
    );

const LatLng _stepA = LatLng(18.6545, 73.9412);
const LatLng _stepB = LatLng(18.6565, 73.9412); // ~222 m north of A
const LatLng _destination = LatLng(18.6585, 73.9412);

TripRoute _hostRoute() => const TripRoute(
      points: [_stepA, _stepB, _destination],
      distanceM: 444,
      durationS: 60,
      steps: [
        RouteStep(
          instruction: 'Head north',
          maneuverType: 'depart',
          modifier: '',
          distanceM: 222,
          durationS: 30,
          location: _stepA,
        ),
        RouteStep(
          instruction: 'Turn right onto MG Road',
          maneuverType: 'turn',
          modifier: 'right',
          distanceM: 222,
          durationS: 30,
          location: _stepB,
        ),
        RouteStep(
          instruction: 'Arrive at destination',
          maneuverType: 'arrive',
          modifier: '',
          distanceM: 0,
          durationS: 0,
          location: _destination,
        ),
      ],
    );

void main() {
  group('voice guidance controller', () {
    test('speaks the instruction in the configured language', () async {
      final tts = _FakeTts();
      final controller = VoiceGuidanceController(tts: tts);
      addTearDown(controller.dispose);

      await controller.announce(_announcement('Turn right onto MG Road'));

      expect(tts.spoken, ['Turn right onto MG Road']);
      expect(tts.languages, [voiceLanguage]);
      expect(tts.rates, [voiceSpeechRate]);
    });

    test('flushes before a new maneuver so prompts never queue up', () async {
      final tts = _FakeTts();
      final controller = VoiceGuidanceController(tts: tts);
      addTearDown(controller.dispose);

      await controller.announce(_announcement('Turn right onto MG Road'));
      await controller.announce(
        _announcement('In 100 meters, turn left onto Nagar Road'),
      );

      expect(tts.flushCount, 2);
      final flushIndex = tts.events.indexOf('flush');
      final speakIndex =
          tts.events.indexWhere((event) => event.startsWith('speak:'));
      expect(flushIndex, isNonNegative);
      expect(speakIndex, greaterThan(flushIndex));
      expect(tts.spoken, [
        'Turn right onto MG Road',
        'In 100 meters, turn left onto Nagar Road',
      ]);
    });

    test('missing TTS engine yields available=false and never throws', () async {
      final tts = _FakeTts(available: false);
      final controller = VoiceGuidanceController(tts: tts);
      addTearDown(controller.dispose);

      expect(await controller.isAvailable(), isFalse);
      await expectLater(
        controller.announce(_announcement('Turn right onto MG Road')),
        completes,
      );
      expect(tts.spoken, isEmpty);
    });

    test('a throwing engine degrades to silence, never to an exception',
        () async {
      final tts = _FakeTts()..throwOnAvailable = true;
      final controller = VoiceGuidanceController(tts: tts);
      addTearDown(controller.dispose);

      expect(await controller.isAvailable(), isFalse);
      await expectLater(
        controller.announce(_announcement('Turn right onto MG Road')),
        completes,
      );
      expect(tts.spoken, isEmpty);
    });

    test('unavailable language is reported honestly and speaks nothing',
        () async {
      final tts = _FakeTts(languageAvailable: false);
      final controller = VoiceGuidanceController(tts: tts);
      addTearDown(controller.dispose);

      expect(await controller.isAvailable(), isFalse);
      await controller.announce(_announcement('Turn right onto MG Road'));
      expect(tts.spoken, isEmpty);
    });

    test('mute stops active speech and silences new prompts', () async {
      final tts = _FakeTts();
      final controller = VoiceGuidanceController(tts: tts);
      addTearDown(controller.dispose);

      await controller.announce(_announcement('Turn right onto MG Road'));
      final flushes = tts.flushCount;

      await controller.setMuted(true);
      // The active utterance is cut immediately (flush = stop + clear queue).
      expect(tts.flushCount, flushes + 1);

      await controller.announce(_announcement('In 100 meters, turn left'));
      expect(tts.spoken, ['Turn right onto MG Road']);

      await controller.setMuted(false);
      expect(controller.isMuted, isFalse);
      await controller.announce(_announcement('In 100 meters, turn left'));
      expect(tts.spoken.last, 'In 100 meters, turn left');
    });

    test('availability probe is cached and the provider reports it honestly',
        () async {
      final tts = _FakeTts(available: false);
      final container = ProviderContainer(
        overrides: [ttsAdapterProvider.overrideWithValue(tts)],
      );
      addTearDown(container.dispose);

      expect(
        await container.read(voiceGuidanceAvailabilityProvider.future),
        isFalse,
      );
      await container.read(voiceGuidanceControllerProvider).isAvailable();
      expect(tts.events.where((event) => event == 'isAvailable').length, 1);
    });
  });

  group('voice guidance host', () {
    Future<ProviderContainer> pumpHost(
      WidgetTester t,
      _FakeTts tts,
      _Clock clock,
    ) async {
      final container = ProviderContainer(
        overrides: [
          ttsAdapterProvider.overrideWithValue(tts),
          routeProvider.overrideWith((ref) => Future.value(_hostRoute())),
          navigatingProvider.overrideWith((ref) => true),
          routeDestinationProvider.overrideWith((ref) => _destination),
        ],
      );
      addTearDown(container.dispose);
      await t.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: Scaffold(
              body: VoiceGuidanceHost(clock: clock.call),
            ),
          ),
        ),
      );
      await t.pump();
      return container;
    }

    Future<void> settle(WidgetTester t) async {
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
      await t.pump(const Duration(milliseconds: 50));
    }

    testWidgets('announces the step change once and arrival once', (t) async {
      final tts = _FakeTts();
      final clock = _Clock();
      final container = await pumpHost(t, tts, clock);

      container.read(myPositionProvider.notifier).state = _stepA;
      await settle(t);
      expect(tts.spoken, contains('Head north'));
      expect(tts.spoken.where((text) => text == 'Head north').length, 1);

      // A later fix on the same step does not repeat the prompt.
      clock.advance(const Duration(seconds: 2));
      container.read(myPositionProvider.notifier).state =
          const LatLng(18.6546, 73.9412);
      await settle(t);
      expect(tts.spoken.where((text) => text == 'Head north').length, 1);

      // Arrival is terminal and speaks exactly once.
      container.read(myPositionProvider.notifier).state = _destination;
      await settle(t);
      expect(tts.spoken, contains(arrivalAnnouncement));
      expect(
        tts.spoken.where((text) => text == arrivalAnnouncement).length,
        1,
      );

      // The host renders nothing: it never rebuilds map widgets.
      expect(t.getSize(find.byType(VoiceGuidanceHost)), Size.zero);
    });

    testWidgets('mute flushes active speech and silences new prompts',
        (t) async {
      final tts = _FakeTts();
      final clock = _Clock();
      final container = await pumpHost(t, tts, clock);

      container.read(myPositionProvider.notifier).state = _stepA;
      await settle(t);
      expect(tts.spoken, contains('Head north'));

      final flushes = tts.flushCount;
      container.read(mapMutedProvider.notifier).state = true;
      await settle(t);
      expect(tts.flushCount, greaterThan(flushes));

      clock.advance(const Duration(seconds: 10));
      container.read(myPositionProvider.notifier).state =
          const LatLng(18.6562, 73.9412);
      await settle(t);
      expect(tts.spoken.where((text) => text.contains('MG Road')), isEmpty);
    });
  });

  group('mute toggle wiring', () {
    testWidgets('drive-stack mute toggle is 48dp with toggled semantics',
        (t) async {
      await t.pumpWidget(
        ProviderScope(
          overrides: [navigatingProvider.overrideWith((ref) => true)],
          child: const MaterialApp(home: Scaffold(body: MapFabs())),
        ),
      );
      await t.pump();

      final mute = find.bySemanticsLabel('Mute voice');
      expect(mute, findsOneWidget);
      final size = t.getSize(mute);
      expect(size.height, greaterThanOrEqualTo(48));
      expect(size.width, greaterThanOrEqualTo(48));

      bool? toggled(String label) => t
          .widgetList<Semantics>(find.byType(Semantics))
          .firstWhere((widget) => widget.properties.label == label)
          .properties
          .toggled;
      expect(toggled('Mute voice'), isFalse);

      await t.tap(mute);
      await t.pump();
      expect(toggled('Unmute voice'), isTrue);
    });

    testWidgets('banner voice button toggles the shared mute flag', (t) async {
      final container = ProviderContainer(
        overrides: [
          routesProvider.overrideWith((ref) => Future.value([_hostRoute()])),
          voiceGuidanceAvailabilityProvider.overrideWith(
            (ref) => Future.value(true),
          ),
          navigatingProvider.overrideWith((ref) => true),
        ],
      );
      addTearDown(container.dispose);
      container.read(myPositionProvider.notifier).state = _stepA;
      await t.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: Scaffold(body: NavHeaderBanner())),
        ),
      );
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));

      expect(find.bySemanticsLabel('Mute voice'), findsOneWidget);
      await t.tap(find.bySemanticsLabel('Mute voice'));
      await t.pump();
      expect(container.read(mapMutedProvider), isTrue);
      expect(find.bySemanticsLabel('Unmute voice'), findsOneWidget);
    });

    testWidgets('banner shows an honest unavailable state with no TTS engine',
        (t) async {
      final container = ProviderContainer(
        overrides: [
          routesProvider.overrideWith((ref) => Future.value([_hostRoute()])),
          voiceGuidanceAvailabilityProvider.overrideWith(
            (ref) => Future.value(false),
          ),
          navigatingProvider.overrideWith((ref) => true),
        ],
      );
      addTearDown(container.dispose);
      container.read(myPositionProvider.notifier).state = _stepA;
      await t.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: Scaffold(body: NavHeaderBanner())),
        ),
      );
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));

      expect(find.bySemanticsLabel('Voice guidance unavailable'), findsOneWidget);
      expect(find.bySemanticsLabel('Mute voice'), findsNothing);
      expect(container.read(mapMutedProvider), isFalse);
    });
  });
}
