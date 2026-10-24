/// Appearance mode + dawn-dusk auto-night resolution.
///
/// Pure (no I/O, no API): the sun times are an approximation computed from
/// the date + device latitude/longitude/UTC offset, so the night switch works
/// offline and keyless. The approximation ignores the equation of time and
/// atmospheric refraction (documented ±~30 min at mid latitudes); near the
/// poles it falls back to 06:00/18:00 local. Tests pin the boundaries.
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:navora/features/home/map/map_tiles.dart';

/// User-selectable appearance (Organic Maps `set.general` parity).
enum AppearanceMode { system, light, dark, dawnDusk }

/// Parses a persisted [AppearanceMode] name; unknown/missing -> system
/// (never throws, so a corrupt preference cannot crash startup).
AppearanceMode parseAppearanceMode(String? name) {
  if (name == null) return AppearanceMode.system;
  return AppearanceMode.values.asNameMap()[name.trim()] ??
      AppearanceMode.system;
}

/// Wall-clock [DateTime] on [date] at [hours] after local midnight.
DateTime _atHour(DateTime date, double hours) {
  final midnight = DateTime(date.year, date.month, date.day);
  return midnight.add(Duration(minutes: (hours * 60).round()));
}

/// Approximate local sunrise/sunset for [date] at a location.
///
/// Standard declination/hour-angle math (NOAA simplified) with the local
/// clock noon corrected for longitude and [utcOffset]. No network call, no
/// API key; accurate enough for an auto-night switch.
({DateTime sunrise, DateTime sunset}) approximateSunTimes({
  required DateTime date,
  required double latitude,
  required double longitude,
  Duration utcOffset = Duration.zero,
}) {
  const double fallbackSunriseHour = 6;
  const double fallbackSunsetHour = 18;

  final dayOfYear = date.difference(DateTime(date.year, 1, 1)).inDays + 1;
  // Solar declination in radians (approximate seasonal sine).
  final declination = 23.44 *
      math.pi /
      180 *
      math.sin(2 * math.pi * (dayOfYear - 81) / 365.0);
  final latitudeRad = latitude.clamp(-89.9, 89.9) * math.pi / 180;
  final cosHourAngle = -math.tan(latitudeRad) * math.tan(declination);
  if (!cosHourAngle.isFinite ||
      cosHourAngle <= -1 ||
      cosHourAngle >= 1) {
    // Polar day/night: degrade to the documented fixed hours.
    return (
      sunrise: _atHour(date, fallbackSunriseHour),
      sunset: _atHour(date, fallbackSunsetHour),
    );
  }
  final halfDayHours = math.acos(cosHourAngle) * 180 / math.pi / 15;
  final solarNoonHour =
      12 - longitude / 15 + utcOffset.inMinutes / 60.0;
  return (
    sunrise: _atHour(date, solarNoonHour - halfDayHours),
    sunset: _atHour(date, solarNoonHour + halfDayHours),
  );
}

/// Resolves the MaterialApp [ThemeMode] for [mode] at [now].
///
/// `system` defers to the platform; `light`/`dark` are fixed; `dawnDusk`
/// (auto-night) is dark before sunrise / from sunset, light in between.
/// Degenerate sun times (sunset <= sunrise) fall back to the system
/// brightness instead of guessing.
ThemeMode resolveAppearance({
  required AppearanceMode mode,
  required DateTime now,
  required DateTime sunrise,
  required DateTime sunset,
  Brightness systemBrightness = Brightness.dark,
}) {
  switch (mode) {
    case AppearanceMode.system:
      return ThemeMode.system;
    case AppearanceMode.light:
      return ThemeMode.light;
    case AppearanceMode.dark:
      return ThemeMode.dark;
    case AppearanceMode.dawnDusk:
      if (!sunset.isAfter(sunrise)) {
        return systemBrightness == Brightness.light
            ? ThemeMode.light
            : ThemeMode.dark;
      }
      final isDark = now.isBefore(sunrise) || !now.isBefore(sunset);
      return isDark ? ThemeMode.dark : ThemeMode.light;
  }
}

/// Map style for the resolved theme.
///
/// Only auto-night overrides the user's preferred base map (`map.day_night`):
/// dark hours use the dark style, daylight restores [preferred]. Explicit
/// light/dark themes keep whatever style the user chose.
MapStyle styleForAppearance({
  required MapStyle preferred,
  required AppearanceMode mode,
  required ThemeMode resolved,
}) {
  if (mode != AppearanceMode.dawnDusk) return preferred;
  return resolved == ThemeMode.dark ? MapStyle.dark : preferred;
}
