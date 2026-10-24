// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get settingsTitle => 'Settings';

  @override
  String get settingsUnits => 'Units';

  @override
  String get settingsUnitsMetric => 'Metric (km, km/h)';

  @override
  String get settingsUnitsImperial => 'Imperial (mi, mph)';

  @override
  String get settingsAppearance => 'Appearance';

  @override
  String get settingsAppearanceSystem => 'Follow system';

  @override
  String get settingsAppearanceLight => 'Light';

  @override
  String get settingsAppearanceDark => 'Dark';

  @override
  String get settingsAppearanceDawnDusk => 'Dawn to dusk';

  @override
  String get settingsMapStyle => 'Map style';

  @override
  String get settingsKeepScreenOn => 'Keep screen on while navigating';

  @override
  String get settingsCompass => 'Compass';

  @override
  String get settingsVoiceSection => 'Voice guidance';

  @override
  String get settingsVoiceAvailable => 'Voice guidance available';

  @override
  String get settingsVoiceUnavailable =>
      'Voice guidance unavailable on this device';

  @override
  String get settingsVoiceChecking => 'Checking voice engine…';

  @override
  String get settingsVoiceLanguage => 'Voice language';

  @override
  String get settingsVoiceTest => 'Play a test prompt';

  @override
  String get settingsVoiceTestSpoken => 'Test prompt sent to the voice engine';

  @override
  String get settingsVoiceTestUnavailable =>
      'Voice engine unavailable on this device';

  @override
  String get settingsPrivacy => 'Privacy';

  @override
  String get settingsClearSearchHistory => 'Clear search history';

  @override
  String get settingsClearSavedTrips => 'Clear saved trips';

  @override
  String get settingsClearConfirmTitle => 'Clear?';

  @override
  String get settingsClearConfirmBody => 'This cannot be undone.';

  @override
  String get settingsCancel => 'Cancel';

  @override
  String get settingsClear => 'Clear';

  @override
  String get settingsHelp => 'Help and about';

  @override
  String get settingsHelpNote =>
      'Navora stores trips and settings on this device. No ads, no tracking, no account required.';

  @override
  String settingsVersion(String version) {
    return 'Version $version';
  }

  @override
  String settingsCurrentValue(String value) {
    return '$value';
  }

  @override
  String get settingsVoiceEnabled => 'Voice guidance';

  @override
  String get settingsCleared => 'Cleared';

  @override
  String get settingsHelpAttribution =>
      'Map data © OpenStreetMap contributors · Tiles by OpenFreeMap · Rendered with MapLibre';

  @override
  String get settingsNavigationSection => 'Navigation';

  @override
  String get settingsRoutingSection => 'Routing options';

  @override
  String get settingsAvoidTolls => 'Avoid tolls';

  @override
  String get settingsAvoidHighways => 'Avoid highways';

  @override
  String get settingsAvoidFerries => 'Avoid ferries';

  @override
  String get settingsAvoidNote =>
      'Avoid options switch drive routes to Valhalla (free, keyless). Bike and walk routes keep their OSRM defaults.';
}
