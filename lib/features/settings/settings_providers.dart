import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:navora/features/home/map/map_tiles.dart';
import 'package:navora/features/home/providers/map_ui_providers.dart';

import 'appearance.dart';
import 'units.dart';

/// What heavy network work may use while on a metered connection.
///
/// Navora has no offline pack downloader yet, so this value is persisted for
/// the future download manager and is NOT surfaced as a fake control
/// (charter §3.2: no fabricated settings).
enum MobileDataPolicy { always, wifiOnly }

/// Default guidance language. Must match `voiceLanguage` in
/// `lib/features/navigation/voice/voice_guidance_controller.dart`; route
/// instruction text is English today (i18n scaffold is incremental).
const String defaultVoiceLanguage = 'en-US';

/// Parses a persisted [MobileDataPolicy] name; unknown -> always.
MobileDataPolicy parseMobileDataPolicy(String? name) {
  if (name == null) return MobileDataPolicy.always;
  return MobileDataPolicy.values.asNameMap()[name.trim()] ??
      MobileDataPolicy.always;
}

/// Persisted user preferences (Organic Maps `set.general` parity).
@immutable
class SettingsState {
  const SettingsState({
    this.units = UnitSystem.metric,
    this.appearanceMode = AppearanceMode.dark,
    this.keepScreenOn = true,
    this.voiceEnabled = true,
    this.streetNames = true,
    this.voiceLanguage = defaultVoiceLanguage,
    this.mobileDataPolicy = MobileDataPolicy.always,
    this.mapStyleId = MapStyle.standard,
    this.compassEnabled = true,
  });

  final UnitSystem units;
  final AppearanceMode appearanceMode;
  final bool keepScreenOn;
  final bool voiceEnabled;
  final bool streetNames;
  final String voiceLanguage;
  final MobileDataPolicy mobileDataPolicy;
  final MapStyle mapStyleId;
  final bool compassEnabled;

  /// True when appearance follows the local dawn/dusk times.
  bool get autoNight => appearanceMode == AppearanceMode.dawnDusk;

  SettingsState copyWith({
    UnitSystem? units,
    AppearanceMode? appearanceMode,
    bool? autoNight,
    bool? keepScreenOn,
    bool? voiceEnabled,
    bool? streetNames,
    String? voiceLanguage,
    MobileDataPolicy? mobileDataPolicy,
    MapStyle? mapStyleId,
    bool? compassEnabled,
  }) {
    var mode = appearanceMode ?? this.appearanceMode;
    if (autoNight != null) {
      if (autoNight) {
        mode = AppearanceMode.dawnDusk;
      } else if (mode == AppearanceMode.dawnDusk) {
        mode = AppearanceMode.system;
      }
    }
    return SettingsState(
      units: units ?? this.units,
      appearanceMode: mode,
      keepScreenOn: keepScreenOn ?? this.keepScreenOn,
      voiceEnabled: voiceEnabled ?? this.voiceEnabled,
      streetNames: streetNames ?? this.streetNames,
      voiceLanguage: voiceLanguage ?? this.voiceLanguage,
      mobileDataPolicy: mobileDataPolicy ?? this.mobileDataPolicy,
      mapStyleId: mapStyleId ?? this.mapStyleId,
      compassEnabled: compassEnabled ?? this.compassEnabled,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is SettingsState &&
      other.units == units &&
      other.appearanceMode == appearanceMode &&
      other.keepScreenOn == keepScreenOn &&
      other.voiceEnabled == voiceEnabled &&
      other.streetNames == streetNames &&
      other.voiceLanguage == voiceLanguage &&
      other.mobileDataPolicy == mobileDataPolicy &&
      other.mapStyleId == mapStyleId &&
      other.compassEnabled == compassEnabled;

  @override
  int get hashCode => Object.hash(
        units,
        appearanceMode,
        keepScreenOn,
        voiceEnabled,
        streetNames,
        voiceLanguage,
        mobileDataPolicy,
        mapStyleId,
        compassEnabled,
      );
}

/// Typed shared_preferences persistence for [SettingsState].
///
/// Every read/write is guarded: a corrupt or missing preference degrades to
/// the typed default instead of throwing into the UI (charter §3.3).
class SettingsStore {
  const SettingsStore();

  static const keyUnits = 'navora_settings_units';
  static const keyAppearance = 'navora_settings_appearance';
  static const keyKeepScreenOn = 'navora_settings_keep_screen_on';
  static const keyVoiceEnabled = 'navora_settings_voice_enabled';
  static const keyStreetNames = 'navora_settings_street_names';
  static const keyVoiceLanguage = 'navora_settings_voice_language';
  static const keyMobileDataPolicy = 'navora_settings_mobile_data_policy';
  static const keyMapStyleId = 'navora_settings_map_style';
  static const keyCompassEnabled = 'navora_settings_compass_enabled';

  static UnitSystem parseUnits(String? name) {
    if (name == null) return UnitSystem.metric;
    return UnitSystem.values.asNameMap()[name.trim()] ?? UnitSystem.metric;
  }

  Future<SettingsState> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final storedStyle = prefs.getString(keyMapStyleId) ??
          prefs.getString(mapStyleKey);
      const defaults = SettingsState();
      final storedAppearance = prefs.getString(keyAppearance);
      return SettingsState(
        units: parseUnits(prefs.getString(keyUnits)),
        // Missing appearance keeps the dark-first default; a present but
        // unknown value falls back to system (documented in appearance.dart).
        appearanceMode: storedAppearance == null
            ? defaults.appearanceMode
            : parseAppearanceMode(storedAppearance),
        keepScreenOn: prefs.getBool(keyKeepScreenOn) ?? true,
        voiceEnabled: prefs.getBool(keyVoiceEnabled) ?? true,
        streetNames: prefs.getBool(keyStreetNames) ?? true,
        voiceLanguage:
            prefs.getString(keyVoiceLanguage) ?? defaultVoiceLanguage,
        mobileDataPolicy:
            parseMobileDataPolicy(prefs.getString(keyMobileDataPolicy)),
        mapStyleId: mapStyleForId(storedStyle),
        compassEnabled: prefs.getBool(keyCompassEnabled) ?? true,
      );
    } catch (_) {
      // Corrupt/offline prefs: typed defaults, never throw at startup.
      return const SettingsState();
    }
  }

  Future<void> save(SettingsState state) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(keyUnits, state.units.name);
      await prefs.setString(keyAppearance, state.appearanceMode.name);
      await prefs.setBool(keyKeepScreenOn, state.keepScreenOn);
      await prefs.setBool(keyVoiceEnabled, state.voiceEnabled);
      await prefs.setBool(keyStreetNames, state.streetNames);
      await prefs.setString(keyVoiceLanguage, state.voiceLanguage);
      await prefs.setString(keyMobileDataPolicy, state.mobileDataPolicy.name);
      await prefs.setString(keyMapStyleId, mapStyleIdFor(state.mapStyleId));
      // Mirror the legacy map-style key so the existing map hydrator (and
      // the in-map style cycler) keep working across restarts.
      await prefs.setString(mapStyleKey, mapStyleIdFor(state.mapStyleId));
      await prefs.setBool(keyCompassEnabled, state.compassEnabled);
    } catch (_) {
      // Persist failed: in-memory state still applies, never throw.
    }
  }
}

/// Storage seam: overridable in tests.
final settingsStoreProvider = Provider<SettingsStore>((ref) {
  return const SettingsStore();
});

/// Wall clock seam for the auto-night resolver (tests inject a fixed time).
final settingsClockProvider = Provider<DateTime Function()>((ref) {
  return DateTime.now;
});

/// Minute tick the auto-night resolver watches so the theme switches while
/// the app stays open (SettingsHost increments it).
final settingsTickProvider = StateProvider<int>((ref) => 0);

/// Platform brightness, guarded so a provider read can never throw before
/// the binding exists (pure tests).
final systemBrightnessProvider = Provider<Brightness>((ref) {
  try {
    return WidgetsBinding.instance.platformDispatcher.platformBrightness;
  } catch (_) {
    return Brightness.dark;
  }
});

/// Persisted user settings with typed defaults.
final settingsProvider = NotifierProvider<SettingsNotifier, SettingsState>(
  SettingsNotifier.new,
);

/// Single owner of [SettingsState]; every setter persists asynchronously
/// and never throws (a failed write leaves the in-memory value applied).
class SettingsNotifier extends Notifier<SettingsState> {
  @override
  SettingsState build() => const SettingsState();

  /// Hydrates from shared_preferences (called once by SettingsHost).
  Future<void> load() async {
    state = await ref.read(settingsStoreProvider).load();
  }

  Future<void> update(SettingsState next) async {
    if (next == state) return;
    state = next;
    await ref.read(settingsStoreProvider).save(next);
  }

  Future<void> setUnits(UnitSystem units) =>
      update(state.copyWith(units: units));

  Future<void> setAppearance(AppearanceMode mode) =>
      update(state.copyWith(appearanceMode: mode));

  Future<void> setKeepScreenOn(bool value) =>
      update(state.copyWith(keepScreenOn: value));

  Future<void> setVoiceEnabled(bool value) =>
      update(state.copyWith(voiceEnabled: value));

  Future<void> setStreetNames(bool value) =>
      update(state.copyWith(streetNames: value));

  Future<void> setMobileDataPolicy(MobileDataPolicy policy) =>
      update(state.copyWith(mobileDataPolicy: policy));

  Future<void> setMapStyleId(MapStyle style) =>
      update(state.copyWith(mapStyleId: style));

  Future<void> setCompassEnabled(bool value) =>
      update(state.copyWith(compassEnabled: value));
}

/// Effective unit system (settings -> formatter).
final unitSystemProvider = Provider<UnitSystem>((ref) {
  return ref.watch(settingsProvider.select((settings) => settings.units));
});

/// Single distance/speed formatter for labels that can pick a unit system
/// (speed pill, settings examples). Metrics stay metric by default so the
/// existing route labels are unchanged (audit §6.4).
final distanceFormatterProvider = Provider<DistanceFormatter>((ref) {
  return DistanceFormatter(ref.watch(unitSystemProvider));
});

/// Resolved MaterialApp theme mode (pure resolution, live clock tick).
///
/// `system`/`light`/`dark` need no sun math; `dawnDusk` uses the documented
/// local approximation so it works offline and keyless.
final appearanceThemeModeProvider = Provider<ThemeMode>((ref) {
  final settings = ref.watch(settingsProvider);
  final brightness = ref.watch(systemBrightnessProvider);
  if (settings.appearanceMode != AppearanceMode.dawnDusk) {
    return switch (settings.appearanceMode) {
      AppearanceMode.system => ThemeMode.system,
      AppearanceMode.light => ThemeMode.light,
      AppearanceMode.dark => ThemeMode.dark,
      AppearanceMode.dawnDusk => ThemeMode.dark,
    };
  }
  ref.watch(settingsTickProvider);
  final now = ref.watch(settingsClockProvider)();
  final position = ref.watch(myPositionProvider);
  final sun = approximateSunTimes(
    date: now,
    latitude: position?.latitude ?? defaultMapCenterLat,
    longitude: position?.longitude ?? defaultMapCenterLng,
    utcOffset: now.timeZoneOffset,
  );
  return resolveAppearance(
    mode: settings.appearanceMode,
    now: now,
    sunrise: sun.sunrise,
    sunset: sun.sunset,
    systemBrightness: brightness,
  );
});

/// Clears locally saved trip ids (settings privacy action).
Future<void> clearSavedTrips(WidgetRef ref) async {
  ref.read(savedTripIdsProvider.notifier).state = const [];
  try {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(savedTripIdsKey);
  } catch (_) {
    // Persist failed: the in-memory clear still applies, never throw.
  }
}
