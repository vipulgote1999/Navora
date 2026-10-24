import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:navora/features/car/car_channel.dart';
import 'package:navora/features/car/car_command_dispatcher.dart';
import 'package:navora/core/links/deep_link_router.dart';
import 'package:navora/features/car/car_sync_controller.dart';
import 'package:navora/features/home/home_screen.dart';
import 'package:navora/features/settings/settings_host.dart';
import 'package:navora/features/settings/settings_providers.dart';
import 'package:navora/l10n/app_localizations.dart';

/// Navora root widget. Material3; the theme mode follows the persisted
/// appearance setting (dark-first by default, optional follow-system and
/// dawn-dusk auto-night). MaterialApp also mounts the i18n delegates.
class NavoraApp extends ConsumerWidget {
  const NavoraApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return MaterialApp(
      title: 'Navora',
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      // One navigator for the whole app: deep links push the join preview
      // through this key (never a second Navigator). See deep_link_router.
      navigatorKey: appNavigatorKey,
      themeMode: ref.watch(appearanceThemeModeProvider),
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.teal),
        useMaterial3: true,
      ),
      darkTheme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: Colors.teal,
          brightness: Brightness.dark,
        ),
        useMaterial3: true,
      ),
      // Deep links (navora://join, geo:, https navora.app place/route) are
      // routed by DeepLinkHost; the car bridge mounts exactly once around the
      // home shell, unchanged by link handling.
      // SettingsHost hydrates user settings + applies appearance/wake-lock
      // side effects; DeepLinkHost and the car bridge sit unchanged inside.
      home: const SettingsHost(
        child: DeepLinkHost(
          child: CarBridgeHost(child: HomeScreen()),
        ),
      ),
    );
  }
}

/// Hosts the single production Android Auto bridge instance.
///
/// The car face (Kotlin Car App Library) and the phone share one process:
/// this widget creates exactly one [CarChannel], hands it to the
/// [CarSyncController] (phone -> car snapshots + foreground service) and the
/// [CarCommandDispatcher] (car -> phone commands), and tears both down with
/// the widget. No ProviderScope override is needed: the channel degrades to
/// `false` on every call when no native host exists (iOS/desktop/tests).
class CarBridgeHost extends ConsumerStatefulWidget {
  const CarBridgeHost({
    super.key,
    required this.child,
    this.channel,
    this.commands,
  });

  final Widget child;

  /// Injectable for tests; production leaves it null (one real [CarChannel]).
  final CarChannel? channel;

  /// Injectable car-command stream for tests; production uses the channel's
  /// EventChannel stream.
  final Stream<CarCommand>? commands;

  @override
  ConsumerState<CarBridgeHost> createState() => _CarBridgeHostState();
}

class _CarBridgeHostState extends ConsumerState<CarBridgeHost> {
  late final CarChannel _channel;
  late final CarSyncController _sync;
  late final CarCommandDispatcher _dispatcher;

  @override
  void initState() {
    super.initState();
    final container = ProviderScope.containerOf(context, listen: false);
    _channel = widget.channel ?? CarChannel();
    _sync = CarSyncController(channel: _channel);
    _dispatcher = CarCommandDispatcher(
      channel: _channel,
      commands: widget.commands,
    );
    _sync.attach(container);
    _dispatcher.attach(container);
  }

  @override
  void dispose() {
    _sync.detach();
    unawaited(_dispatcher.detach());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
