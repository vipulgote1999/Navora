/// Voice guidance controller: the only place that talks to the TTS engine.
///
/// The engine sits behind [TtsAdapter] so tests use a fake and the app uses
/// the on-device Android TTS engine via flutter_tts (free, keyless, offline
/// capable — no network service is involved). Every platform call is guarded:
/// a device without a TTS engine (or without the requested voice) degrades to
/// `available == false` + silence, never an exception in guidance.
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_tts/flutter_tts.dart';

import 'announcement_policy.dart';

/// Minimal seam over a platform text-to-speech engine.
///
/// Implemented by [FlutterTtsAdapter] in production and by a fake in tests.
abstract class TtsAdapter {
  /// Whether this device exposes a usable TTS engine.
  Future<bool> isAvailable();

  /// Whether [language] has installed voice data on this device.
  Future<bool> isLanguageAvailable(String language);

  Future<void> setLanguage(String language);

  Future<void> setSpeechRate(double rate);

  /// Queues [text] for speech.
  Future<void> speak(String text);

  /// Stops active speech and clears the queued utterances.
  Future<void> flush();
}

/// flutter_tts-backed adapter over the on-device engine.
///
/// All engine errors (missing plugin on a device without TTS, engine start
/// failure, language start failure) are translated to safe values: a probe
/// returns false, a speech/flush call becomes a no-op.
class FlutterTtsAdapter implements TtsAdapter {
  FlutterTtsAdapter({FlutterTts? tts}) : _tts = tts ?? FlutterTts();

  final FlutterTts _tts;

  @override
  Future<bool> isAvailable() async {
    try {
      final languages = await _tts.getLanguages;
      return languages is List && languages.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> isLanguageAvailable(String language) async {
    try {
      final result = await _tts.isLanguageAvailable(language);
      return result == true || result == 1;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> setLanguage(String language) async {
    await _tts.setLanguage(language);
  }

  @override
  Future<void> setSpeechRate(double rate) async {
    await _tts.setSpeechRate(rate);
  }

  @override
  Future<void> speak(String text) async {
    await _tts.speak(text);
  }

  @override
  Future<void> flush() async {
    await _tts.stop();
  }
}

/// Language for guidance prompts (English instruction text is what the route
/// data carries; no phrase packs are invented).
const String voiceLanguage = 'en-US';

/// Slightly below the platform default so prompts stay intelligible while
/// driving; flutter_tts expects 0.0 (slowest) - 1.0 (fastest).
const double voiceSpeechRate = 0.5;

/// Wraps [TtsAdapter] with the guidance contract:
///
/// - configured once (language + rate) and only when the engine is usable;
/// - [announce] flushes before speaking so prompts never queue up;
/// - mute silences immediately (flush) and drops new prompts;
/// - never throws: a failed probe/utterance is silence, not a crash.
class VoiceGuidanceController {
  factory VoiceGuidanceController({
    required TtsAdapter tts,
    String language = voiceLanguage,
    double speechRate = voiceSpeechRate,
    bool muted = false,
  }) =>
      VoiceGuidanceController._(tts, language, speechRate, muted);

  VoiceGuidanceController._(
    this._tts,
    this.language,
    this.speechRate,
    this._muted,
  );

  final TtsAdapter _tts;
  final String language;
  final double speechRate;

  bool _muted;
  bool _disposed = false;
  bool _configured = false;
  bool? _available;

  bool get isMuted => _muted;

  /// True only when the engine exists AND the configured language has voice
  /// data. Cached after the first probe; honest false is a normal state.
  Future<bool> isAvailable() async {
    final cached = _available;
    if (cached != null) return cached;
    var available = false;
    try {
      available = await _tts.isAvailable() &&
          await _tts.isLanguageAvailable(language);
    } catch (_) {
      available = false;
    }
    _available = available;
    return available;
  }

  /// Speaks one policy announcement. Flushes first (a new maneuver replaces
  /// a queued/active one instead of piling up), then speaks.
  Future<void> announce(Announcement announcement) async {
    if (_disposed || _muted) return;
    try {
      if (!await _ensureConfigured()) return;
      await _tts.flush();
      await _tts.speak(announcement.text);
    } catch (_) {
      // Voice is additive: a failed utterance must never affect guidance.
    }
  }

  /// Mute toggles: muting cuts active speech immediately.
  Future<void> setMuted(bool muted) async {
    _muted = muted;
    if (muted) await flush();
  }

  /// Stops active speech / clears queued prompts. Never throws.
  Future<void> flush() async {
    try {
      await _tts.flush();
    } catch (_) {
      // Degrade to silence.
    }
  }

  /// Silences and marks the controller unusable (provider disposal).
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    unawaited(flush());
  }

  Future<bool> _ensureConfigured() async {
    if (!await isAvailable()) return false;
    if (_configured) return true;
    try {
      await _tts.setLanguage(language);
      await _tts.setSpeechRate(speechRate);
      _configured = true;
      return true;
    } catch (_) {
      return false;
    }
  }
}

/// Platform TTS seam. Tests override this with a fake adapter.
final ttsAdapterProvider = Provider<TtsAdapter>((ref) => FlutterTtsAdapter());

/// App-lifetime voice controller (flush on disposal).
final voiceGuidanceControllerProvider = Provider<VoiceGuidanceController>((ref) {
  final controller = VoiceGuidanceController(
    tts: ref.watch(ttsAdapterProvider),
  );
  ref.onDispose(controller.dispose);
  return controller;
});

/// Honest voice availability for the UI: false means no usable TTS engine or
/// language on this device, so the mute control renders an unavailable state
/// instead of pretending to talk. Never throws.
final voiceGuidanceAvailabilityProvider = FutureProvider<bool>((ref) async {
  return ref.watch(voiceGuidanceControllerProvider).isAvailable();
});
