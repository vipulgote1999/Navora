import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:navora/features/home/map/map_tiles.dart';
import 'package:navora/features/home/providers/map_ui_providers.dart';
import 'package:navora/features/home/providers/search_history_provider.dart';
import 'package:navora/features/navigation/route_providers.dart';
import 'package:navora/features/navigation/voice/voice_guidance_controller.dart';
import 'package:navora/l10n/app_localizations.dart';

import 'appearance.dart';
import 'settings_providers.dart';
import 'units.dart';

/// App version shown in Help & about. Keep in step with `pubspec.yaml`
/// (`version: 1.0.0+1`); no package_info plugin is added just for a label.
const String appVersionLabel = '1.0.0';

/// Honest, Organic Maps-class settings surface (`set.general` parity).
///
/// Every row is a real control over real state (units, appearance, map style,
/// keep-screen-on, compass, voice, privacy) or an honest information row
/// (voice availability/language). Nothing here pretends a missing engine or
/// a not-yet-shipped downloader exists (charter §3.2).
class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  /// Pushes the settings screen on the app navigator.
  static Future<void> open(BuildContext context) {
    return Navigator.of(context).push<void>(
      MaterialPageRoute<void>(builder: (_) => const SettingsScreen()),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final settings = ref.watch(settingsProvider);
    final style = ref.watch(mapStyleProvider);
    final availability = ref.watch(voiceGuidanceAvailabilityProvider);
    final voiceLanguage = ref.watch(voiceGuidanceControllerProvider).language;

    return Scaffold(
      appBar: AppBar(title: Text(l10n.settingsTitle)),
      body: ListView(
        padding: const EdgeInsets.symmetric(vertical: 8),
        children: [
          _SectionHeader(l10n.settingsUnits),
          _ValueRow(
            key: const Key('settings-units'),
            label: l10n.settingsUnits,
            value: _unitsLabel(l10n, settings.units),
            onTap: () {
              final next = settings.units == UnitSystem.metric
                  ? UnitSystem.imperial
                  : UnitSystem.metric;
              unawaited(ref.read(settingsProvider.notifier).setUnits(next));
            },
          ),
          const Divider(),
          _SectionHeader(l10n.settingsAppearance),
          _ValueRow(
            key: const Key('settings-appearance'),
            label: l10n.settingsAppearance,
            value: _appearanceLabel(l10n, settings.appearanceMode),
            onTap: () {
              final next = _nextAppearance(settings.appearanceMode);
              unawaited(
                ref.read(settingsProvider.notifier).setAppearance(next),
              );
            },
          ),
          _ValueRow(
            key: const Key('settings-map-style'),
            label: l10n.settingsMapStyle,
            value: mapStyleDisplayName(style),
            onTap: () async {
              final next = MapStyle
                  .values[(style.index + 1) % MapStyle.values.length];
              // Persists the legacy style key too so the map survives a
              // restart with the same style (SettingsStore mirrors it).
              await saveMapStyle(ref, next);
              await ref.read(settingsProvider.notifier).setMapStyleId(next);
            },
          ),
          const Divider(),
          _SectionHeader(l10n.settingsNavigationSection),
          _SwitchRow(
            key: const Key('settings-keep-screen-on'),
            label: l10n.settingsKeepScreenOn,
            value: settings.keepScreenOn,
            onChanged: (value) => unawaited(
              ref.read(settingsProvider.notifier).setKeepScreenOn(value),
            ),
          ),
          _SwitchRow(
            key: const Key('settings-compass'),
            label: l10n.settingsCompass,
            value: settings.compassEnabled,
            onChanged: (value) => unawaited(
              ref.read(settingsProvider.notifier).setCompassEnabled(value),
            ),
          ),
          const Divider(),
          _SectionHeader(l10n.settingsRoutingSection),
          _SwitchRow(
            key: const Key('settings-avoid-tolls'),
            label: l10n.settingsAvoidTolls,
            value: ref.watch(avoidTollsProvider),
            onChanged: (value) =>
                ref.read(avoidTollsProvider.notifier).state = value,
          ),
          _SwitchRow(
            key: const Key('settings-avoid-highways'),
            label: l10n.settingsAvoidHighways,
            value: ref.watch(avoidHighwaysProvider),
            onChanged: (value) =>
                ref.read(avoidHighwaysProvider.notifier).state = value,
          ),
          _SwitchRow(
            key: const Key('settings-avoid-ferries'),
            label: l10n.settingsAvoidFerries,
            value: ref.watch(avoidFerriesProvider),
            onChanged: (value) =>
                ref.read(avoidFerriesProvider.notifier).state = value,
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: Text(
              l10n.settingsAvoidNote,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
          const Divider(),
          _SectionHeader(l10n.settingsVoiceSection),
          _InfoRow(
            key: const Key('settings-voice-availability'),
            label: l10n.settingsVoiceSection,
            value: availability.when(
              data: (ok) => ok
                  ? l10n.settingsVoiceAvailable
                  : l10n.settingsVoiceUnavailable,
              loading: () => l10n.settingsVoiceChecking,
              error: (_, _) => l10n.settingsVoiceUnavailable,
            ),
          ),
          _SwitchRow(
            key: const Key('settings-voice-enabled'),
            label: l10n.settingsVoiceEnabled,
            value: settings.voiceEnabled,
            onChanged: (value) {
              unawaited(
                ref.read(settingsProvider.notifier).setVoiceEnabled(value),
              );
              // The voice host honours the shared mute flag immediately.
              ref.read(mapMutedProvider.notifier).state = !value;
            },
          ),
          _InfoRow(
            key: const Key('settings-voice-language'),
            label: l10n.settingsVoiceLanguage,
            value: 'English · $voiceLanguage',
          ),
          _ActionRow(
            key: const Key('settings-voice-test'),
            label: l10n.settingsVoiceTest,
            icon: Icons.volume_up_outlined,
            onTap: () => _testVoice(context, ref, l10n),
          ),
          const Divider(),
          _SectionHeader(l10n.settingsPrivacy),
          _ActionRow(
            key: const Key('settings-clear-search-history'),
            label: l10n.settingsClearSearchHistory,
            icon: Icons.search_off,
            onTap: () => _clearSearchHistory(context, ref, l10n),
          ),
          _ActionRow(
            key: const Key('settings-clear-saved-trips'),
            label: l10n.settingsClearSavedTrips,
            icon: Icons.bookmark_remove_outlined,
            onTap: () => _clearSavedTrips(context, ref, l10n),
          ),
          const Divider(),
          _SectionHeader(l10n.settingsHelp),
          Padding(
            key: const Key('settings-attribution'),
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l10n.settingsHelpAttribution,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 4),
                Text(
                  l10n.settingsVersion(appVersionLabel),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 4),
                Text(
                  l10n.settingsHelpNote,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
        ],
      ),
    );
  }

  static const _appearanceCycle = [
    AppearanceMode.system,
    AppearanceMode.light,
    AppearanceMode.dark,
    AppearanceMode.dawnDusk,
  ];

  static AppearanceMode _nextAppearance(AppearanceMode mode) {
    final index = _appearanceCycle.indexOf(mode);
    return _appearanceCycle[(index + 1) % _appearanceCycle.length];
  }

  static String _appearanceLabel(
    AppLocalizations l10n,
    AppearanceMode mode,
  ) {
    return switch (mode) {
      AppearanceMode.system => l10n.settingsAppearanceSystem,
      AppearanceMode.light => l10n.settingsAppearanceLight,
      AppearanceMode.dark => l10n.settingsAppearanceDark,
      AppearanceMode.dawnDusk => l10n.settingsAppearanceDawnDusk,
    };
  }

  static String _unitsLabel(AppLocalizations l10n, UnitSystem units) {
    return units == UnitSystem.metric
        ? l10n.settingsUnitsMetric
        : l10n.settingsUnitsImperial;
  }

  static void _snack(BuildContext context, String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  /// Plays one real utterance through the same [TtsAdapter] the guidance
  /// controller uses. Unavailable engines get an honest SnackBar, never a
  /// fake success (charter §3.2/§3.3).
  static Future<void> _testVoice(
    BuildContext context,
    WidgetRef ref,
    AppLocalizations l10n,
  ) async {
    final available =
        ref.read(voiceGuidanceAvailabilityProvider).value ?? false;
    if (!available) {
      _snack(context, l10n.settingsVoiceTestUnavailable);
      return;
    }
    try {
      await ref.read(ttsAdapterProvider).speak('Navora voice guidance test');
      if (context.mounted) _snack(context, l10n.settingsVoiceTestSpoken);
    } catch (_) {
      if (context.mounted) {
        _snack(context, l10n.settingsVoiceTestUnavailable);
      }
    }
  }

  static Future<bool> _confirm(
    BuildContext context,
    AppLocalizations l10n,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(l10n.settingsClearConfirmTitle),
        content: Text(l10n.settingsClearConfirmBody),
        actions: [
          TextButton(
            style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(l10n.settingsCancel),
          ),
          FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(l10n.settingsClear),
          ),
        ],
      ),
    );
    return confirmed ?? false;
  }

  static Future<void> _clearSearchHistory(
    BuildContext context,
    WidgetRef ref,
    AppLocalizations l10n,
  ) async {
    if (!await _confirm(context, l10n)) return;
    await clearSearchHistory(ref);
    if (context.mounted) _snack(context, l10n.settingsCleared);
  }

  static Future<void> _clearSavedTrips(
    BuildContext context,
    WidgetRef ref,
    AppLocalizations l10n,
  ) async {
    if (!await _confirm(context, l10n)) return;
    await clearSavedTrips(ref);
    if (context.mounted) _snack(context, l10n.settingsCleared);
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      header: true,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
        child: Text(
          text,
          style: Theme.of(context).textTheme.titleSmall?.copyWith(
                color: Theme.of(context).colorScheme.primary,
              ),
        ),
      ),
    );
  }
}

/// Tappable row that announces `label, current value` to screen readers.
class _ValueRow extends StatelessWidget {
  const _ValueRow({
    super.key,
    required this.label,
    required this.value,
    required this.onTap,
  });

  final String label;
  final String value;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: '$label, $value',
      button: true,
      container: true,
      excludeSemantics: true,
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: ListTile(
          title: Text(label),
          subtitle: Text(value),
          trailing: const Icon(Icons.chevron_right),
          onTap: onTap,
        ),
      ),
    );
  }
}

/// Disclosure row with a trailing switch; announces `label, on/off`.
class _SwitchRow extends StatelessWidget {
  const _SwitchRow({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: '$label, ${value ? 'on' : 'off'}',
      toggled: value,
      container: true,
      excludeSemantics: true,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: SwitchListTile(
          title: Text(label),
          value: value,
          onChanged: onChanged,
        ),
      ),
    );
  }
}

/// Read-only row (honest information, never a fake control).
class _InfoRow extends StatelessWidget {
  const _InfoRow({super.key, required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: '$label, $value',
      container: true,
      excludeSemantics: true,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: ListTile(
          title: Text(label),
          subtitle: Text(value),
        ),
      ),
    );
  }
}

/// Tappable action row (>= 48dp, explicit Semantics label).
class _ActionRow extends StatelessWidget {
  const _ActionRow({
    super.key,
    required this.label,
    required this.icon,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: label,
      button: true,
      container: true,
      excludeSemantics: true,
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: ListTile(
          leading: Icon(icon),
          title: Text(label),
          onTap: onTap,
        ),
      ),
    );
  }
}
