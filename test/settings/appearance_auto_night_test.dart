import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:navora/features/home/map/map_tiles.dart';
import 'package:navora/features/home/providers/map_ui_providers.dart';
import 'package:navora/features/settings/appearance.dart';
import 'package:navora/features/settings/settings_providers.dart';

/// W2-2: pure appearance/auto-night resolver + the providers the app reads.
void main() {
  final sunrise = DateTime(2026, 10, 24, 6, 45);
  final sunset = DateTime(2026, 10, 24, 18, 20);

  ThemeMode resolveAt(
    AppearanceMode mode,
    DateTime now, {
    Brightness brightness = Brightness.dark,
  }) =>
      resolveAppearance(
        mode: mode,
        now: now,
        sunrise: sunrise,
        sunset: sunset,
        systemBrightness: brightness,
      );

  group('fixed appearance modes', () {
    test('follow-system returns ThemeMode.system', () {
      expect(resolveAt(AppearanceMode.system, sunrise.add(const Duration(hours: 4))),
          ThemeMode.system);
    });

    test('light and dark return fixed modes regardless of the clock', () {
      final night = DateTime(2026, 10, 24, 23);
      final day = DateTime(2026, 10, 24, 12);
      expect(resolveAt(AppearanceMode.light, night), ThemeMode.light);
      expect(resolveAt(AppearanceMode.dark, day), ThemeMode.dark);
    });
  });

  group('dawn-dusk auto night', () {
    test('dark before sunrise, light between, dark after sunset', () {
      expect(resolveAt(AppearanceMode.dawnDusk,
              DateTime(2026, 10, 24, 5, 30)), ThemeMode.dark);
      expect(resolveAt(AppearanceMode.dawnDusk,
              DateTime(2026, 10, 24, 12)), ThemeMode.light);
      expect(resolveAt(AppearanceMode.dawnDusk,
              DateTime(2026, 10, 24, 21)), ThemeMode.dark);
    });

    test('boundaries: sunrise is light, sunset is dark', () {
      expect(resolveAt(AppearanceMode.dawnDusk, sunrise), ThemeMode.light);
      expect(resolveAt(AppearanceMode.dawnDusk, sunset), ThemeMode.dark);
    });

    test('invalid sun times degrade to the system brightness', () {
      final invalid = resolveAppearance(
        mode: AppearanceMode.dawnDusk,
        now: DateTime(2026, 10, 24, 12),
        sunrise: sunset,
        sunset: sunrise,
        systemBrightness: Brightness.light,
      );
      expect(invalid, ThemeMode.light);
    });
  });

  group('persisted appearance parsing', () {
    test('known names parse, unknown/missing values fall back to system', () {
      expect(parseAppearanceMode('system'), AppearanceMode.system);
      expect(parseAppearanceMode('light'), AppearanceMode.light);
      expect(parseAppearanceMode('dark'), AppearanceMode.dark);
      expect(parseAppearanceMode('dawnDusk'), AppearanceMode.dawnDusk);
      expect(parseAppearanceMode('hologram'), AppearanceMode.system);
      expect(parseAppearanceMode(null), AppearanceMode.system);
      expect(parseAppearanceMode(''), AppearanceMode.system);
    });
  });

  group('approximateSunTimes (local sun math, no API)', () {
    test('Pune in October is a plausible sunrise/sunset pair', () {
      final sun = approximateSunTimes(
        date: DateTime(2026, 10, 24),
        latitude: 18.6545,
        longitude: 73.9412,
        utcOffset: const Duration(hours: 5, minutes: 30),
      );
      expect(sun.sunrise.isBefore(sun.sunset), isTrue);
      expect(sun.sunrise.hour, inInclusiveRange(5, 7));
      expect(sun.sunset.hour, inInclusiveRange(17, 20));
      // Same local day as the requested date.
      expect(sun.sunrise.day, 24);
      expect(sun.sunset.day, 24);
    });

    test('polar winter degrades to the documented 06:00/18:00 fallback', () {
      final sun = approximateSunTimes(
        date: DateTime(2026, 12, 21),
        latitude: 80,
        longitude: 20,
        utcOffset: Duration.zero,
      );
      expect(sun.sunrise, DateTime(2026, 12, 21, 6));
      expect(sun.sunset, DateTime(2026, 12, 21, 18));
    });

    test('is deterministic and never throws for odd inputs', () {
      for (final latitude in [-89.9, -18.5, 0.0, 18.65, 51.5, 89.9]) {
        final sun = approximateSunTimes(
          date: DateTime(2026, 6, 21),
          latitude: latitude,
          longitude: 0,
          utcOffset: Duration.zero,
        );
        expect(sun.sunrise.isBefore(sun.sunset), isTrue);
      }
    });
  });

  group('map style follows auto-night only', () {
    test('dawn-dusk dark resolves the dark map style, light restores preference',
        () {
      expect(
        styleForAppearance(
          preferred: MapStyle.positron,
          mode: AppearanceMode.dawnDusk,
          resolved: ThemeMode.dark,
        ),
        MapStyle.dark,
      );
      expect(
        styleForAppearance(
          preferred: MapStyle.positron,
          mode: AppearanceMode.dawnDusk,
          resolved: ThemeMode.light,
        ),
        MapStyle.positron,
      );
    });

    test('explicit light/dark themes never override the preferred map style',
        () {
      for (final mode in [AppearanceMode.system, AppearanceMode.light, AppearanceMode.dark]) {
        expect(
          styleForAppearance(
            preferred: MapStyle.bright,
            mode: mode,
            resolved: ThemeMode.dark,
          ),
          MapStyle.bright,
        );
      }
    });
  });

  group('appearanceThemeModeProvider', () {
    ProviderContainer containerFor(DateTime now) {
      final container = ProviderContainer(overrides: [
        settingsClockProvider.overrideWithValue(() => now),
        myPositionProvider.overrideWith(
          (ref) => const LatLngFixture().position,
        ),
      ]);
      addTearDown(container.dispose);
      return container;
    }

    test('default appearance is dark (preserves the dark-first app)', () {
      final container = containerFor(DateTime(2026, 10, 24, 12));
      expect(container.read(settingsProvider).appearanceMode,
          AppearanceMode.dark);
      expect(container.read(appearanceThemeModeProvider), ThemeMode.dark);
    });

    test('dawn-dusk switches with the injected clock', () {
      final night = containerFor(DateTime(2026, 10, 24, 23));
      night.read(settingsProvider.notifier).setAppearance(AppearanceMode.dawnDusk);
      expect(night.read(appearanceThemeModeProvider), ThemeMode.dark);

      final day = containerFor(DateTime(2026, 10, 24, 12));
      day.read(settingsProvider.notifier).setAppearance(AppearanceMode.dawnDusk);
      expect(day.read(appearanceThemeModeProvider), ThemeMode.light);
    });
  });
}

/// Pune coordinates without importing latlong2 into the test twice.
class LatLngFixture {
  const LatLngFixture();
  LatLng get position => const LatLng(18.6545, 73.9412);
}
