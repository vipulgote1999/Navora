import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/intl.dart' as intl;

import 'app_localizations_en.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of AppLocalizations
/// returned by `AppLocalizations.of(context)`.
///
/// Applications need to include `AppLocalizations.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'l10n/app_localizations.dart';
///
/// return MaterialApp(
///   localizationsDelegates: AppLocalizations.localizationsDelegates,
///   supportedLocales: AppLocalizations.supportedLocales,
///   home: MyApplicationHome(),
/// );
/// ```
///
/// ## Update pubspec.yaml
///
/// Please make sure to update your pubspec.yaml to include the following
/// packages:
///
/// ```yaml
/// dependencies:
///   # Internationalization support.
///   flutter_localizations:
///     sdk: flutter
///   intl: any # Use the pinned version from flutter_localizations
///
///   # Rest of dependencies
/// ```
///
/// ## iOS Applications
///
/// iOS applications define key application metadata, including supported
/// locales, in an Info.plist file that is built into the application bundle.
/// To configure the locales supported by your app, you’ll need to edit this
/// file.
///
/// First, open your project’s ios/Runner.xcworkspace Xcode workspace file.
/// Then, in the Project Navigator, open the Info.plist file under the Runner
/// project’s Runner folder.
///
/// Next, select the Information Property List item, select Add Item from the
/// Editor menu, then select Localizations from the pop-up menu.
///
/// Select and expand the newly-created Localizations item then, for each
/// locale your application supports, add a new item and select the locale
/// you wish to add from the pop-up menu in the Value field. This list should
/// be consistent with the languages listed in the AppLocalizations.supportedLocales
/// property.
abstract class AppLocalizations {
  AppLocalizations(String locale)
    : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static AppLocalizations of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations)!;
  }

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  /// A list of this localizations delegate along with the default localizations
  /// delegates.
  ///
  /// Returns a list of localizations delegates containing this delegate along with
  /// GlobalMaterialLocalizations.delegate, GlobalCupertinoLocalizations.delegate,
  /// and GlobalWidgetsLocalizations.delegate.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates =
      <LocalizationsDelegate<dynamic>>[
        delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[Locale('en')];

  /// No description provided for @settingsTitle.
  ///
  /// In en, this message translates to:
  /// **'Settings'**
  String get settingsTitle;

  /// No description provided for @settingsUnits.
  ///
  /// In en, this message translates to:
  /// **'Units'**
  String get settingsUnits;

  /// No description provided for @settingsUnitsMetric.
  ///
  /// In en, this message translates to:
  /// **'Metric (km, km/h)'**
  String get settingsUnitsMetric;

  /// No description provided for @settingsUnitsImperial.
  ///
  /// In en, this message translates to:
  /// **'Imperial (mi, mph)'**
  String get settingsUnitsImperial;

  /// No description provided for @settingsAppearance.
  ///
  /// In en, this message translates to:
  /// **'Appearance'**
  String get settingsAppearance;

  /// No description provided for @settingsAppearanceSystem.
  ///
  /// In en, this message translates to:
  /// **'Follow system'**
  String get settingsAppearanceSystem;

  /// No description provided for @settingsAppearanceLight.
  ///
  /// In en, this message translates to:
  /// **'Light'**
  String get settingsAppearanceLight;

  /// No description provided for @settingsAppearanceDark.
  ///
  /// In en, this message translates to:
  /// **'Dark'**
  String get settingsAppearanceDark;

  /// No description provided for @settingsAppearanceDawnDusk.
  ///
  /// In en, this message translates to:
  /// **'Dawn to dusk'**
  String get settingsAppearanceDawnDusk;

  /// No description provided for @settingsMapStyle.
  ///
  /// In en, this message translates to:
  /// **'Map style'**
  String get settingsMapStyle;

  /// No description provided for @settingsKeepScreenOn.
  ///
  /// In en, this message translates to:
  /// **'Keep screen on while navigating'**
  String get settingsKeepScreenOn;

  /// No description provided for @settingsCompass.
  ///
  /// In en, this message translates to:
  /// **'Compass'**
  String get settingsCompass;

  /// No description provided for @settingsVoiceSection.
  ///
  /// In en, this message translates to:
  /// **'Voice guidance'**
  String get settingsVoiceSection;

  /// No description provided for @settingsVoiceAvailable.
  ///
  /// In en, this message translates to:
  /// **'Voice guidance available'**
  String get settingsVoiceAvailable;

  /// No description provided for @settingsVoiceUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Voice guidance unavailable on this device'**
  String get settingsVoiceUnavailable;

  /// No description provided for @settingsVoiceChecking.
  ///
  /// In en, this message translates to:
  /// **'Checking voice engine…'**
  String get settingsVoiceChecking;

  /// No description provided for @settingsVoiceLanguage.
  ///
  /// In en, this message translates to:
  /// **'Voice language'**
  String get settingsVoiceLanguage;

  /// No description provided for @settingsVoiceTest.
  ///
  /// In en, this message translates to:
  /// **'Play a test prompt'**
  String get settingsVoiceTest;

  /// No description provided for @settingsVoiceTestSpoken.
  ///
  /// In en, this message translates to:
  /// **'Test prompt sent to the voice engine'**
  String get settingsVoiceTestSpoken;

  /// No description provided for @settingsVoiceTestUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Voice engine unavailable on this device'**
  String get settingsVoiceTestUnavailable;

  /// No description provided for @settingsPrivacy.
  ///
  /// In en, this message translates to:
  /// **'Privacy'**
  String get settingsPrivacy;

  /// No description provided for @settingsClearSearchHistory.
  ///
  /// In en, this message translates to:
  /// **'Clear search history'**
  String get settingsClearSearchHistory;

  /// No description provided for @settingsClearSavedTrips.
  ///
  /// In en, this message translates to:
  /// **'Clear saved trips'**
  String get settingsClearSavedTrips;

  /// No description provided for @settingsClearConfirmTitle.
  ///
  /// In en, this message translates to:
  /// **'Clear?'**
  String get settingsClearConfirmTitle;

  /// No description provided for @settingsClearConfirmBody.
  ///
  /// In en, this message translates to:
  /// **'This cannot be undone.'**
  String get settingsClearConfirmBody;

  /// No description provided for @settingsCancel.
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get settingsCancel;

  /// No description provided for @settingsClear.
  ///
  /// In en, this message translates to:
  /// **'Clear'**
  String get settingsClear;

  /// No description provided for @settingsHelp.
  ///
  /// In en, this message translates to:
  /// **'Help and about'**
  String get settingsHelp;

  /// No description provided for @settingsHelpNote.
  ///
  /// In en, this message translates to:
  /// **'Navora stores trips and settings on this device. No ads, no tracking, no account required.'**
  String get settingsHelpNote;

  /// No description provided for @settingsVersion.
  ///
  /// In en, this message translates to:
  /// **'Version {version}'**
  String settingsVersion(String version);

  /// No description provided for @settingsCurrentValue.
  ///
  /// In en, this message translates to:
  /// **'{value}'**
  String settingsCurrentValue(String value);

  /// No description provided for @settingsVoiceEnabled.
  ///
  /// In en, this message translates to:
  /// **'Voice guidance'**
  String get settingsVoiceEnabled;

  /// No description provided for @settingsCleared.
  ///
  /// In en, this message translates to:
  /// **'Cleared'**
  String get settingsCleared;

  /// No description provided for @settingsHelpAttribution.
  ///
  /// In en, this message translates to:
  /// **'Map data © OpenStreetMap contributors · Tiles by OpenFreeMap · Rendered with MapLibre'**
  String get settingsHelpAttribution;

  /// No description provided for @settingsNavigationSection.
  ///
  /// In en, this message translates to:
  /// **'Navigation'**
  String get settingsNavigationSection;

  /// No description provided for @settingsRoutingSection.
  ///
  /// In en, this message translates to:
  /// **'Routing options'**
  String get settingsRoutingSection;

  /// No description provided for @settingsAvoidTolls.
  ///
  /// In en, this message translates to:
  /// **'Avoid tolls'**
  String get settingsAvoidTolls;

  /// No description provided for @settingsAvoidHighways.
  ///
  /// In en, this message translates to:
  /// **'Avoid highways'**
  String get settingsAvoidHighways;

  /// No description provided for @settingsAvoidFerries.
  ///
  /// In en, this message translates to:
  /// **'Avoid ferries'**
  String get settingsAvoidFerries;

  /// No description provided for @settingsAvoidNote.
  ///
  /// In en, this message translates to:
  /// **'Avoid options switch drive routes to Valhalla (free, keyless). Bike and walk routes keep their OSRM defaults.'**
  String get settingsAvoidNote;
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  Future<AppLocalizations> load(Locale locale) {
    return SynchronousFuture<AppLocalizations>(lookupAppLocalizations(locale));
  }

  @override
  bool isSupported(Locale locale) =>
      <String>['en'].contains(locale.languageCode);

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

AppLocalizations lookupAppLocalizations(Locale locale) {
  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'en':
      return AppLocalizationsEn();
  }

  throw FlutterError(
    'AppLocalizations.delegate failed to load unsupported locale "$locale". This is likely '
    'an issue with the localizations generation tool. Please file an issue '
    'on GitHub with a reproducible sample app and the gen-l10n configuration '
    'that was used.',
  );
}
