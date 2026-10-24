import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Exact honest copy shown while offline. Never claims live data.
const String offlineBannerMessage = 'Offline - showing cached data';

/// Network availability as the UI cares about it.
enum NetworkStatus { online, offline }

/// Maps connectivity_plus results to [NetworkStatus].
///
/// Pure so the plugin-free widget tests can pin the honesty rules: an empty
/// list (no radio info) and `none`-only both mean offline; anything else
/// (wifi/mobile/ethernet/vpn/bluetooth) means online.
NetworkStatus networkStatusFromConnectivity(
  List<ConnectivityResult> results,
) {
  if (results.isEmpty) return NetworkStatus.offline;
  return results.any((result) => result != ConnectivityResult.none)
      ? NetworkStatus.online
      : NetworkStatus.offline;
}

/// Live connectivity status for the offline banner.
///
/// Default is the keyless connectivity_plus stream (radio status only — the
/// banner says "showing cached data", not "no internet", which is honest
/// because radio state cannot prove reachability). Tests override this with a
/// controlled stream, so no platform channel ever runs in widget tests.
///
/// Failures resolve "online": a broken plugin must never fake an offline
/// state (graceful degradation, charter §3).
final networkStatusProvider = StreamProvider<NetworkStatus>((ref) async* {
  final connectivity = Connectivity();
  try {
    yield networkStatusFromConnectivity(
      await connectivity.checkConnectivity(),
    );
    yield* connectivity.onConnectivityChanged
        .map(networkStatusFromConnectivity)
        .handleError((Object _) {
      // Plugin error: keep the last known state instead of crashing.
    });
  } catch (_) {
    yield NetworkStatus.online;
  }
});

/// Truthful offline banner over the map.
///
/// Visible only while [networkStatusProvider] reports offline; recovers
/// automatically on reconnect. It is a single overlay row — not a scrollable,
/// not a route — so it can never blank the map or trap gestures (audit §6.5),
/// and it writes no map/style state (audit §6.7).
class OfflineBanner extends ConsumerWidget {
  /// Extra retry action (e.g. refetch map data). Always paired with a
  /// connectivity re-check so a stale status cannot stick.
  final VoidCallback? onRetry;

  const OfflineBanner({super.key, this.onRetry});

  void _retry(WidgetRef ref) {
    // Re-subscribing re-runs checkConnectivity() in the provider.
    ref.invalidate(networkStatusProvider);
    onRetry?.call();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status =
        ref.watch(networkStatusProvider).value ?? NetworkStatus.online;
    if (status != NetworkStatus.offline) return const SizedBox.shrink();

    final theme = Theme.of(context);
    final foreground = theme.colorScheme.onErrorContainer;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Material(
        elevation: 3,
        borderRadius: BorderRadius.circular(12),
        color: theme.colorScheme.errorContainer,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
          child: Row(
            children: [
              Icon(Icons.cloud_off, size: 20, color: foreground),
              const SizedBox(width: 8),
              Expanded(
                child: Semantics(
                  liveRegion: true,
                  label: offlineBannerMessage,
                  child: ExcludeSemantics(
                    child: Text(
                      offlineBannerMessage,
                      style: TextStyle(color: foreground),
                    ),
                  ),
                ),
              ),
              Semantics(
                label: 'Retry',
                button: true,
                container: true,
                excludeSemantics: true,
                onTap: () => _retry(ref),
                child: TextButton(
                  key: const Key('offline-retry'),
                  style: TextButton.styleFrom(
                    minimumSize: const Size(48, 48),
                    foregroundColor: foreground,
                  ),
                  onPressed: () => _retry(ref),
                  child: const Text('Retry'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
