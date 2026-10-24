import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:navora/features/home/map/map_tiles.dart';
import 'package:navora/features/home/providers/map_ui_providers.dart';
import 'package:navora/features/navigation/route_providers.dart';

import 'appearance.dart';
import 'keep_screen_on.dart';
import 'settings_providers.dart';

/// Mounts the settings side effects exactly once (see `app.dart`):
///
/// - hydrates [settingsProvider] from shared_preferences;
/// - reflects the persisted voice on/off flag into the shared mute provider
///   the voice host honours;
/// - applies auto-night to the base map style (`map.day_night`);
/// - holds the wake lock only while guiding with keep-screen-on enabled
///   (audit §6.3 - no navigation-only behaviour leaks into explore);
/// - ticks a minute clock so dawn-dusk flips while the app stays open.
///
/// It renders its child unchanged: no layout, no rebuild of the map on every
/// settings write (audit §6.7).
class SettingsHost extends ConsumerStatefulWidget {
  const SettingsHost({
    super.key,
    required this.child,
    this.tickInterval = const Duration(minutes: 1),
  });

  final Widget child;
  final Duration tickInterval;

  @override
  ConsumerState<SettingsHost> createState() => _SettingsHostState();
}

class _SettingsHostState extends ConsumerState<SettingsHost> {
  late final KeepScreenOnController _keepScreenOn;
  final _subscriptions = <ProviderSubscription<dynamic>>[];
  Timer? _ticker;
  bool _applyingAutoNightStyle = false;

  @override
  void initState() {
    super.initState();
    final container = ProviderScope.containerOf(context, listen: false);
    _keepScreenOn = KeepScreenOnController(
      adapter: ref.read(screenWakeAdapterProvider),
    );
    _subscriptions.addAll([
      container.listen<bool>(navigatingProvider, (_, _) => _syncWakeLock()),
      container.listen<SettingsState>(settingsProvider, (previous, next) {
        if (previous?.voiceEnabled != next.voiceEnabled) {
          _applyVoiceEnabled(next.voiceEnabled);
        }
        _applyAutoNightStyle();
        _syncWakeLock();
      }),
      container.listen<ThemeMode>(
        appearanceThemeModeProvider,
        (_, _) => _applyAutoNightStyle(),
      ),
      container.listen<MapStyle>(mapStyleProvider, (previous, next) {
        if (previous == next) return;
        if (_applyingAutoNightStyle) return;
        // The in-map style cycler is also a setting: mirror it back so the
        // preferred day style survives a restart.
        if (ref.read(settingsProvider).autoNight) return;
        unawaited(ref.read(settingsProvider.notifier).setMapStyleId(next));
      }),
    ]);
    unawaited(_hydrate(container));
    _ticker = Timer.periodic(widget.tickInterval, (_) {
      if (!mounted) return;
      ref.read(settingsTickProvider.notifier).state++;
    });
  }

  Future<void> _hydrate(ProviderContainer container) async {
    await container.read(settingsProvider.notifier).load();
    if (!mounted) return;
    final settings = container.read(settingsProvider);
    _applyVoiceEnabled(settings.voiceEnabled);
    _applyAutoNightStyle();
    _syncWakeLock();
  }

  /// The voice host reads [mapMutedProvider]; settings persist the inverse.
  void _applyVoiceEnabled(bool enabled) {
    final muted = !enabled;
    if (ref.read(mapMutedProvider) != muted) {
      ref.read(mapMutedProvider.notifier).state = muted;
    }
  }

  /// Auto-night only: dark hours switch the base map to the dark style and
  /// daylight restores the user's preferred style.
  void _applyAutoNightStyle() {
    final settings = ref.read(settingsProvider);
    if (!settings.autoNight) return;
    final resolved = ref.read(appearanceThemeModeProvider);
    final style = styleForAppearance(
      preferred: settings.mapStyleId,
      mode: settings.appearanceMode,
      resolved: resolved,
    );
    if (ref.read(mapStyleProvider) == style) return;
    _applyingAutoNightStyle = true;
    try {
      ref.read(mapStyleProvider.notifier).state = style;
    } finally {
      _applyingAutoNightStyle = false;
    }
  }

  void _syncWakeLock() {
    final shouldHold =
        ref.read(settingsProvider).keepScreenOn && ref.read(navigatingProvider);
    unawaited(_keepScreenOn.setActive(shouldHold));
  }

  @override
  void dispose() {
    _ticker?.cancel();
    for (final subscription in _subscriptions) {
      subscription.close();
    }
    unawaited(_keepScreenOn.setActive(false));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
