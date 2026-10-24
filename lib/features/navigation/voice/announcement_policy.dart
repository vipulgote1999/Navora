/// Turn-by-turn voice announcement policy (W1-4).
///
/// Pure: no I/O, no Flutter/plugin imports. Time is injectable so the
/// 4-second repeat guard is deterministic in tests; the caller feeds back
/// [Announcement.spokenAt] as `lastSpokenAt` on the next fix.
library;

/// What kind of prompt is being spoken.
enum AnnouncementKind { maneuver, arrival }

/// Which prompt fired. Declaration order is the announcement rank used to
/// dedupe one approach: a prompt never follows a more specific one.
enum AnnouncementThreshold {
  /// Immediate prompt: a new step just became the current one.
  stepChange,

  /// Speed-scaled far approach prompt (base 300 m).
  far,

  /// Speed-scaled near approach prompt (base 100 m).
  near,

  /// Speed-scaled imminent prompt (base 30 m): the instruction itself.
  imminent,

  /// Terminal prompt at the destination.
  arrival,
}

/// One ready-to-speak instruction produced by [AnnouncementPolicy].
class Announcement {
  const Announcement({
    required this.kind,
    required this.threshold,
    required this.text,
    required this.stepIndex,
    required this.distanceM,
    required this.spokenAt,
  });

  final AnnouncementKind kind;
  final AnnouncementThreshold threshold;

  /// Phrasing is local Dart (no phrase packs): the route's own instruction
  /// text, prefixed with the measured distance for approach prompts.
  final String text;

  final int stepIndex;

  /// Distance to the maneuver (m) measured when this prompt was emitted.
  final double distanceM;

  /// Clock time of emission; feed back as `lastSpokenAt` to block repeats.
  final DateTime spokenAt;

  @override
  String toString() =>
      'Announcement($kind, $threshold, step $stepIndex, "$text")';
}

/// Base maneuver distances (m) before speed scaling — Organic Maps/Maps-like
/// city-speed prompts (roughly 300 m / 100 m / 30 m).
const double announcementFarBaseM = 300;
const double announcementNearBaseM = 100;
const double announcementImminentBaseM = 30;

/// Speed scaling of the thresholds: base distance at/below
/// [announcementBaseSpeedMps] (~54 km/h), growing linearly to
/// [announcementMaxScale] at [announcementMaxSpeedMps] (~108 km/h), where
/// braking distance needs an earlier prompt.
const double announcementBaseSpeedMps = 15;
const double announcementMaxSpeedMps = 30;
const double announcementMaxScale = 1.5;

/// No maneuver prompt repeats within this window (chatter guard).
const Duration announcementMinInterval = Duration(seconds: 4);

/// Speakable arrival copy. The visual banner stays the primary cue; voice is
/// additive only.
const String arrivalAnnouncement = 'You have arrived at your destination';

/// Speed-scaled distance thresholds for one GPS fix.
class AnnouncementThresholds {
  const AnnouncementThresholds({
    required this.far,
    required this.near,
    required this.imminent,
  });

  /// Thresholds for [speedMps]. Unknown/negative/non-finite speed falls back
  /// to the unscaled base thresholds (honest degradation: no invented data).
  factory AnnouncementThresholds.forSpeed(double speedMps) {
    final speed = speedMps.isFinite && speedMps > 0 ? speedMps : 0.0;
    final span = announcementMaxSpeedMps - announcementBaseSpeedMps;
    final t = ((speed - announcementBaseSpeedMps) / span).clamp(0.0, 1.0);
    final scale = 1.0 + (announcementMaxScale - 1.0) * t;
    return AnnouncementThresholds(
      far: _snap(announcementFarBaseM * scale),
      near: _snap(announcementNearBaseM * scale),
      imminent: _snap(announcementImminentBaseM * scale),
    );
  }

  final double far;
  final double near;
  final double imminent;

  /// Rounds scaled thresholds to speakable values (nearest 10 m, or 5 m
  /// below 100 m) so prompts never read like measurements of a ruler.
  static double _snap(double meters) => meters >= 100
      ? (meters / 10).roundToDouble() * 10
      : (meters / 5).roundToDouble() * 5;
}

/// Decides what (if anything) should be spoken on one position update.
///
/// Stateful only for deduplication: which step's prompts were spoken and
/// whether the arrival prompt was used. "When did we last speak" stays with
/// the caller ([lastSpokenAt]) so this class needs no async/plugin seam and
/// is unit-testable with a fake clock.
class AnnouncementPolicy {
  AnnouncementPolicy({DateTime Function()? clock})
      : _clock = clock ?? DateTime.now;

  final DateTime Function() _clock;

  int? _announcedStepIndex;
  int _lastThresholdRank = -1;
  bool _arrivalAnnounced = false;

  /// Re-arms for a new route / new guidance session (host calls this when a
  /// fresh route resolves).
  void reset() {
    _announcedStepIndex = null;
    _lastThresholdRank = -1;
    _arrivalAnnounced = false;
  }

  /// The prompt for this update, or null when nothing should be spoken.
  ///
  /// - muted always wins: null, and nothing is recorded (unmuting re-arms).
  /// - the final step never emits maneuver prompts (no "continue" loops).
  /// - arrival is terminal: announced once; it bypasses the repeat guard
  ///   because it is not a repeat, it is the end of guidance.
  /// - a step change announces its instruction immediately.
  /// - approach prompts fire once per threshold per step, speed-scaled.
  Announcement? nextAnnouncement({
    required int previousStepIndex,
    required int currentStepIndex,
    required double distanceToTurnM,
    required double speedMps,
    required bool muted,
    required DateTime? lastSpokenAt,
    required String instruction,
    bool isFinalStep = false,
    bool arrived = false,
  }) {
    if (muted) return null;
    if (currentStepIndex < 0) return null;

    final prompt = instruction.trim();
    final now = _clock();

    if (arrived) {
      if (_arrivalAnnounced) return null;
      _arrivalAnnounced = true;
      return Announcement(
        kind: AnnouncementKind.arrival,
        threshold: AnnouncementThreshold.arrival,
        text: arrivalAnnouncement,
        stepIndex: currentStepIndex,
        distanceM: distanceToTurnM,
        spokenAt: now,
      );
    }

    if (prompt.isEmpty) return null;
    if (lastSpokenAt != null &&
        now.difference(lastSpokenAt) < announcementMinInterval) {
      return null;
    }

    // The last step is the destination, not a maneuver: never loop its
    // wording. Arrival above is the only voice cue for it.
    if (isFinalStep) return null;

    final thresholds = AnnouncementThresholds.forSpeed(speedMps);

    if (currentStepIndex != previousStepIndex) {
      _announcedStepIndex = currentStepIndex;
      // Immediate wording covers the maneuver; when already inside the
      // imminent radius, count that prompt as spent to avoid a duplicate.
      _lastThresholdRank = distanceToTurnM <= thresholds.imminent
          ? AnnouncementThreshold.imminent.index
          : AnnouncementThreshold.stepChange.index;
      return Announcement(
        kind: AnnouncementKind.maneuver,
        threshold: AnnouncementThreshold.stepChange,
        text: prompt,
        stepIndex: currentStepIndex,
        distanceM: distanceToTurnM,
        spokenAt: now,
      );
    }

    if (_announcedStepIndex != currentStepIndex) {
      _announcedStepIndex = currentStepIndex;
      _lastThresholdRank = -1;
    }

    final AnnouncementThreshold? selected =
        distanceToTurnM <= thresholds.imminent
            ? AnnouncementThreshold.imminent
            : distanceToTurnM <= thresholds.near
                ? AnnouncementThreshold.near
                : distanceToTurnM <= thresholds.far
                    ? AnnouncementThreshold.far
                    : null;
    if (selected == null || selected.index <= _lastThresholdRank) {
      return null;
    }
    _lastThresholdRank = selected.index;

    return Announcement(
      kind: AnnouncementKind.maneuver,
      threshold: selected,
      text: selected == AnnouncementThreshold.imminent
          ? prompt
          : 'In ${_formatDistance(distanceToTurnM)}, ${_lowerFirst(prompt)}',
      stepIndex: currentStepIndex,
      distanceM: distanceToTurnM,
      spokenAt: now,
    );
  }

  /// Spoken distance for approach prompts: rounded meters, 1-decimal km.
  /// Uses the measured distance (never a made-up number).
  static String _formatDistance(double meters) {
    if (meters >= 1000) {
      final km = meters / 1000;
      final text = km.toStringAsFixed(1);
      return text == '1.0' ? '1 kilometer' : '$text kilometers';
    }
    final rounded =
        meters < 100 ? (meters / 5).round() * 5 : (meters / 10).round() * 10;
    return '$rounded meters';
  }

  /// "Turn right onto MG Road" -> "turn right onto MG Road" after a
  /// distance prefix, keeping proper nouns (road names) intact.
  static String _lowerFirst(String text) {
    if (text.isEmpty) return text;
    final first = text[0];
    final lower = first.toLowerCase();
    return lower == first ? text : '$lower${text.substring(1)}';
  }
}
