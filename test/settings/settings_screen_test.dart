import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:navora/features/home/map/map_tiles.dart';
import 'package:navora/features/home/providers/map_ui_providers.dart';
import 'package:navora/features/home/providers/search_history_provider.dart';
import 'package:navora/features/home/widgets/trip_drawer.dart';
import 'package:navora/features/navigation/route_providers.dart';
import 'package:navora/features/navigation/voice/voice_guidance_controller.dart';
import 'package:navora/features/settings/appearance.dart';
import 'package:navora/features/settings/keep_screen_on.dart';
import 'package:navora/features/settings/settings_host.dart';
import 'package:navora/features/settings/settings_providers.dart';
import 'package:navora/features/settings/settings_screen.dart';
import 'package:navora/features/settings/units.dart';
import 'package:navora/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// W2-2: the honest settings surface (units, appearance/auto-night, map
/// style, keep-screen-on, compass, voice, privacy, help) and its persist/
/// accessibility contract.

class FakeTtsAdapter implements TtsAdapter {
  FakeTtsAdapter({this.available = false});

  final bool available;
  final List<String> spoken = [];

  @override
  Future<bool> isAvailable() async => available;

  @override
  Future<bool> isLanguageAvailable(String language) async => available;

  @override
  Future<void> setLanguage(String language) async {}

  @override
  Future<void> setSpeechRate(double rate) async {}

  @override
  Future<void> speak(String text) async => spoken.add(text);

  @override
  Future<void> flush() async {}
}

class FakeWakeAdapter implements ScreenWakeAdapter {
  bool enabled = false;
  int enables = 0;
  int disables = 0;

  @override
  Future<void> enable() async {
    enabled = true;
    enables += 1;
  }

  @override
  Future<void> disable() async {
    enabled = false;
    disables += 1;
  }
}

/// Theme/map-style harness: MaterialApp reads the resolved theme while
/// SettingsHost owns hydration + auto-night map-style application.
class _AppearanceHarness extends ConsumerWidget {
  const _AppearanceHarness();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return MaterialApp(
      themeMode: ref.watch(appearanceThemeModeProvider),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: const SettingsHost(child: SettingsScreen()),
    );
  }
}

Future<ProviderContainer> pumpSettings(
  WidgetTester t, {
  FakeTtsAdapter? tts,
  FakeWakeAdapter? wake,
  List<Override> overrides = const [],
  Map<String, Object> prefs = const {},
  bool load = true,
  TextScaler? textScaler,
  Widget? home,
}) async {
  SharedPreferences.setMockInitialValues(prefs);
  // Tall surface so rows are laid out and hit-testable without fragile
  // edge taps (the settings list is long at 2x text scale too).
  t.view.physicalSize = const Size(800, 1400);
  t.view.devicePixelRatio = 1.0;
  addTearDown(() {
    t.view.resetPhysicalSize();
    t.view.resetDevicePixelRatio();
  });
  final fakeTts = tts ?? FakeTtsAdapter();
  final fakeWake = wake ?? FakeWakeAdapter();
  final container = ProviderContainer(overrides: [
    ttsAdapterProvider.overrideWithValue(fakeTts),
    screenWakeAdapterProvider.overrideWithValue(fakeWake),
    ...overrides,
  ]);
  addTearDown(container.dispose);
  if (load) await container.read(settingsProvider.notifier).load();
  await t.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: textScaler == null
            ? null
            : (context, child) => MediaQuery(
                  data: MediaQuery.of(context)
                      .copyWith(textScaler: textScaler),
                  child: child!,
                ),
        home: home ?? const SettingsScreen(),
      ),
    ),
  );
  await t.pump();
  return container;
}

Future<void> scrollTo(WidgetTester t, Finder finder) async {
  if (finder.evaluate().isEmpty) {
    await t.scrollUntilVisible(
      finder,
      160,
      scrollable: find.byType(Scrollable).first,
    );
  }
  await t.ensureVisible(finder);
  await t.pump();
}

void main() {
  group('i18n scaffold', () {
    test('English is the default (and currently only) locale', () {
      expect(AppLocalizations.supportedLocales, isNotEmpty);
      expect(
        AppLocalizations.supportedLocales.map((locale) => locale.languageCode),
        contains('en'),
      );
      expect(AppLocalizations.localizationsDelegates, isNotEmpty);
    });
  });

  group('settings rows: 48dp + Semantics + current value', () {
    testWidgets('every control is >=48dp and announces its current value',
        (t) async {
      await pumpSettings(t);
      final rows = <Key>[
        const Key('settings-units'),
        const Key('settings-appearance'),
        const Key('settings-map-style'),
        const Key('settings-keep-screen-on'),
        const Key('settings-compass'),
        const Key('settings-voice-enabled'),
        const Key('settings-voice-test'),
        const Key('settings-clear-search-history'),
        const Key('settings-clear-saved-trips'),
      ];
      for (final key in rows) {
        await scrollTo(t, find.byKey(key));
        expect(t.getSize(find.byKey(key)).height, greaterThanOrEqualTo(48),
            reason: 'row $key must be at least 48dp');
      }
      // Current values are announced (not just painted).
      await scrollTo(t, find.byKey(const Key('settings-units')));
      expect(
        find.bySemanticsLabel(
            RegExp(r'^Units, (Metric|Imperial)')),
        findsOneWidget,
      );
      await scrollTo(t, find.byKey(const Key('settings-appearance')));
      expect(
        find.bySemanticsLabel(RegExp(r'^Appearance, ')),
        findsOneWidget,
      );
      await scrollTo(t, find.byKey(const Key('settings-keep-screen-on')));
      expect(
        find.bySemanticsLabel(
            RegExp(r'^Keep screen on while navigating, (on|off)')),
        findsOneWidget,
      );
    });
  });

  group('persistence', () {
    testWidgets('units change persists and drives the shared formatter',
        (t) async {
      final container = await pumpSettings(t);
      await scrollTo(t, find.byKey(const Key('settings-units')));
      await t.tap(find.byKey(const Key('settings-units')));
      await t.pump();

      expect(container.read(settingsProvider).units, UnitSystem.imperial);
      expect(find.text('Imperial (mi, mph)'), findsOneWidget);
      expect(container.read(distanceFormatterProvider).formatDistance(1000),
          '0.6 mi');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(SettingsStore.keyUnits), 'imperial');

      // Round-trip through a fresh container (app restart equivalent).
      final reopened = ProviderContainer();
      addTearDown(reopened.dispose);
      await reopened.read(settingsProvider.notifier).load();
      expect(reopened.read(settingsProvider).units, UnitSystem.imperial);
    });

    testWidgets('appearance change persists and is reflected in the theme',
        (t) async {
      final container = await pumpSettings(t);
      await scrollTo(t, find.byKey(const Key('settings-appearance')));
      await t.tap(find.byKey(const Key('settings-appearance')));
      await t.pump();

      // Default is dark (dark-first app); the row cycles to dawn-to-dusk.
      expect(container.read(settingsProvider).appearanceMode,
          AppearanceMode.dawnDusk);
      expect(find.text('Dawn to dusk'), findsOneWidget);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(SettingsStore.keyAppearance), 'dawnDusk');
    });

    testWidgets('map style row cycles, persists and updates the map callback',
        (t) async {
      final container = await pumpSettings(t);
      await scrollTo(t, find.byKey(const Key('settings-map-style')));
      await t.tap(find.byKey(const Key('settings-map-style')));
      await t.pump();

      expect(container.read(mapStyleProvider), MapStyle.bright);
      expect(container.read(settingsProvider).mapStyleId, MapStyle.bright);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(mapStyleKey), 'bright');
    });
  });

  group('auto-night', () {
    Future<ProviderContainer> pumpNight(WidgetTester t, DateTime clock) async {
      SharedPreferences.setMockInitialValues({
        SettingsStore.keyAppearance: 'dawnDusk',
      });
      final container = ProviderContainer(overrides: [
        ttsAdapterProvider.overrideWithValue(FakeTtsAdapter()),
        screenWakeAdapterProvider.overrideWithValue(FakeWakeAdapter()),
        settingsClockProvider.overrideWithValue(() => clock),
        myPositionProvider.overrideWith(
          (ref) => const LatLng(18.6545, 73.9412),
        ),
      ]);
      addTearDown(container.dispose);
      await t.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const _AppearanceHarness(),
        ),
      );
      await t.pump();
      await t.pump();
      return container;
    }

    testWidgets('night clock resolves dark theme + dark map style', (t) async {
      final container = await pumpNight(t, DateTime(2026, 10, 24, 23));
      expect(container.read(settingsProvider).appearanceMode,
          AppearanceMode.dawnDusk);
      expect(container.read(appearanceThemeModeProvider), ThemeMode.dark);
      expect(container.read(mapStyleProvider), MapStyle.dark);
    });

    testWidgets('day clock resolves light theme + the preferred map style',
        (t) async {
      final container = await pumpNight(t, DateTime(2026, 10, 24, 12));
      expect(container.read(appearanceThemeModeProvider), ThemeMode.light);
      expect(container.read(mapStyleProvider), MapStyle.standard);
    });
  });

  group('voice section', () {
    testWidgets('reports TTS unavailability honestly and never pretends',
        (t) async {
      await pumpSettings(t, tts: FakeTtsAdapter(available: false));
      await t.pump();
      await scrollTo(t, find.byKey(const Key('settings-voice-test')));
      expect(find.text('Voice guidance unavailable on this device'),
          findsOneWidget);

      await t.tap(find.byKey(const Key('settings-voice-test')));
      await t.pump();
      expect(find.text('Voice engine unavailable on this device'),
          findsOneWidget);
    });

    testWidgets('volume test speaks when the engine is available',
        (t) async {
      final tts = FakeTtsAdapter(available: true);
      await pumpSettings(t, tts: tts);
      await t.pump();
      await scrollTo(t, find.byKey(const Key('settings-voice-test')));
      expect(find.text('Voice guidance available'), findsOneWidget);

      await t.tap(find.byKey(const Key('settings-voice-test')));
      await t.pump();
      expect(tts.spoken, isNotEmpty);
      expect(find.text('Test prompt sent to the voice engine'),
          findsOneWidget);
    });

    testWidgets('voice toggle mirrors the shared mute flag', (t) async {
      final container = await pumpSettings(t);
      await scrollTo(t, find.byKey(const Key('settings-voice-enabled')));
      expect(container.read(mapMutedProvider), isFalse);
      await t.tap(find.byKey(const Key('settings-voice-enabled')));
      await t.pump();
      expect(container.read(settingsProvider).voiceEnabled, isFalse);
      expect(container.read(mapMutedProvider), isTrue);
    });

    testWidgets('voice language row announces the engine language',
        (t) async {
      await pumpSettings(t);
      await scrollTo(t, find.byKey(const Key('settings-voice-language')));
      expect(find.textContaining('en-US'), findsOneWidget);
    });
  });

  group('privacy', () {
    testWidgets('clear actions require an explicit confirmation', (t) async {
      final container = await pumpSettings(t);
      container.read(savedTripIdsProvider.notifier).state = ['trip_1'];
      container.read(searchHistoryProvider.notifier).state = [
        SearchHistoryEntry(
          query: 'Alandi',
          lat: 18.67,
          lng: 73.89,
          at: DateTime(2026, 10, 24),
        ),
      ];
      await t.pump();

      await scrollTo(t, find.byKey(const Key('settings-clear-saved-trips')));
      await t.tap(find.byKey(const Key('settings-clear-saved-trips')));
      await t.pumpAndSettle();
      expect(find.text('Clear?'), findsOneWidget);
      // Nothing is cleared before confirming.
      expect(container.read(savedTripIdsProvider), ['trip_1']);
      await t.tap(find.text('Cancel'));
      await t.pumpAndSettle();
      expect(container.read(savedTripIdsProvider), ['trip_1']);

      await t.tap(find.byKey(const Key('settings-clear-saved-trips')));
      await t.pumpAndSettle();
      await t.tap(find.text('Clear'));
      await t.pumpAndSettle();
      expect(container.read(savedTripIdsProvider), isEmpty);
    });

    testWidgets('clear search history confirms and empties the MRU list',
        (t) async {
      final container = await pumpSettings(t);
      container.read(searchHistoryProvider.notifier).state = [
        SearchHistoryEntry(
          query: 'Alandi',
          lat: 18.67,
          lng: 73.89,
          at: DateTime(2026, 10, 24),
        ),
      ];
      await t.pump();
      await scrollTo(t, find.byKey(const Key('settings-clear-search-history')));
      await t.tap(find.byKey(const Key('settings-clear-search-history')));
      await t.pumpAndSettle();
      await t.tap(find.text('Clear'));
      await t.pumpAndSettle();
      expect(container.read(searchHistoryProvider), isEmpty);
    });
  });

  group('help and about', () {
    testWidgets('shows OSM, MapLibre and OpenFreeMap attribution', (t) async {
      await pumpSettings(t);
      final attribution = find.byKey(const Key('settings-attribution'));
      await scrollTo(t, attribution);
      expect(find.textContaining('OpenStreetMap'), findsOneWidget);
      expect(find.textContaining('MapLibre'), findsOneWidget);
      expect(find.textContaining('OpenFreeMap'), findsOneWidget);
      expect(find.textContaining('1.0.0'), findsOneWidget);
    });
  });

  group('accessibility at 2x text scale', () {
    testWidgets('all rows render without overflow', (t) async {
      await pumpSettings(t, textScaler: const TextScaler.linear(2));
      final keys = [
        const Key('settings-units'),
        const Key('settings-voice-test'),
        const Key('settings-clear-saved-trips'),
        const Key('settings-attribution'),
      ];
      for (final key in keys) {
        await scrollTo(t, find.byKey(key));
        expect(t.getSize(find.byKey(key)).height, greaterThanOrEqualTo(48));
      }
      expect(t.takeException(), isNull);
    });
  });

  group('navigation entries', () {
    testWidgets('drawer has a Settings entry that opens the screen',
        (t) async {
      SharedPreferences.setMockInitialValues({});
      final tts = FakeTtsAdapter();
      final wake = FakeWakeAdapter();
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            ttsAdapterProvider.overrideWithValue(tts),
            screenWakeAdapterProvider.overrideWithValue(wake),
          ],
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const Scaffold(drawer: TripDrawer()),
          ),
        ),
      );
      await t.pump();
      t.state<ScaffoldState>(find.byType(Scaffold)).openDrawer();
      await t.pumpAndSettle();
      expect(find.text('Settings'), findsOneWidget);
      await t.tap(find.byKey(const Key('drawer-settings')));
      await t.pumpAndSettle();
      expect(find.byType(SettingsScreen), findsOneWidget);
    });
  });

  group('keep screen on', () {
    testWidgets('wake lock is active only while guiding and enabled',
        (t) async {
      final wake = FakeWakeAdapter();
      final container = await pumpSettings(
        t,
        wake: wake,
        home: const SettingsHost(child: SizedBox.shrink()),
      );
      // keepScreenOn defaults to on (Organic Maps-style drive default).
      expect(container.read(settingsProvider).keepScreenOn, isTrue);
      container.read(navigatingProvider.notifier).state = true;
      await t.pump();
      await t.pump();
      expect(wake.enabled, isTrue, reason: 'guiding must hold the screen on');

      container.read(navigatingProvider.notifier).state = false;
      await t.pump();
      await t.pump();
      expect(wake.enabled, isFalse, reason: 'explore must not hold a wake lock');
    });

    testWidgets('disabling keep-screen-on releases the wake lock', (t) async {
      final wake = FakeWakeAdapter();
      final container = await pumpSettings(
        t,
        wake: wake,
        prefs: {SettingsStore.keyKeepScreenOn: false},
        home: const SettingsHost(child: SizedBox.shrink()),
      );
      container.read(navigatingProvider.notifier).state = true;
      await t.pump();
      await t.pump();
      expect(wake.enabled, isFalse);
    });
  });

  group('load fallbacks', () {
    test('unknown persisted values fall back to typed defaults', () async {
      SharedPreferences.setMockInitialValues({
        SettingsStore.keyUnits: 'hologram',
        SettingsStore.keyAppearance: 'hologram',
        SettingsStore.keyMapStyleId: 'hologram',
      });
      final container = ProviderContainer();
      addTearDown(container.dispose);
      await container.read(settingsProvider.notifier).load();
      final settings = container.read(settingsProvider);
      expect(settings.units, UnitSystem.metric);
      expect(settings.appearanceMode, AppearanceMode.system);
      expect(settings.mapStyleId, MapStyle.standard);
      expect(settings.keepScreenOn, isTrue);
      expect(settings.voiceEnabled, isTrue);
      expect(settings.voiceLanguage, isNotEmpty);
    });
  });
}
