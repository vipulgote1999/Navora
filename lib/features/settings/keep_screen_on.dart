import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

/// Platform seam for holding the screen awake (fake in tests).
///
/// wakelock_plus is free and keyless (a local OS flag, no service).
abstract class ScreenWakeAdapter {
  Future<void> enable();
  Future<void> disable();
}

/// wakelock_plus-backed adapter. Every platform failure is swallowed: a
/// device that cannot hold a wake lock must never break navigation.
class WakelockScreenWakeAdapter implements ScreenWakeAdapter {
  const WakelockScreenWakeAdapter();

  @override
  Future<void> enable() async {
    try {
      await WakelockPlus.enable();
    } catch (_) {
      // No wake-lock support: navigation continues without it.
    }
  }

  @override
  Future<void> disable() async {
    try {
      await WakelockPlus.disable();
    } catch (_) {
      // Nothing to release.
    }
  }
}

/// Wake-lock seam; tests override with a fake adapter.
final screenWakeAdapterProvider = Provider<ScreenWakeAdapter>((ref) {
  return const WakelockScreenWakeAdapter();
});

/// Keeps the platform wake lock in sync with one boolean decision.
///
/// The caller decides `keepScreenOn && navigating` (audit §6.3: never hold a
/// wake lock in explore mode); this class only deduplicates platform calls.
class KeepScreenOnController {
  KeepScreenOnController({required this.adapter});

  final ScreenWakeAdapter adapter;

  bool _active = false;
  bool get isActive => _active;

  /// Enables/disables the wake lock; idempotent and never throws.
  Future<void> setActive(bool active) async {
    if (active == _active) return;
    _active = active;
    try {
      if (active) {
        await adapter.enable();
      } else {
        await adapter.disable();
      }
    } catch (_) {
      // A failed wake-lock toggle is not a navigation failure.
    }
  }
}
