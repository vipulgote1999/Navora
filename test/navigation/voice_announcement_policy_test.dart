import 'package:flutter_test/flutter_test.dart';
import 'package:navora/features/navigation/voice/announcement_policy.dart';

/// Controllable clock so the policy's 4-second repeat guard is deterministic.
class _Clock {
  DateTime now = DateTime(2026, 1, 1, 9);

  DateTime call() => now;

  void advance([Duration by = const Duration(seconds: 5)]) {
    now = now.add(by);
  }
}

const String _instruction = 'Turn right onto MG Road';

Announcement? _ask(
  AnnouncementPolicy policy, {
  int previousStepIndex = 1,
  int currentStepIndex = 1,
  double distanceToTurnM = 500,
  double speedMps = 12,
  bool muted = false,
  DateTime? lastSpokenAt,
  String instruction = _instruction,
  bool isFinalStep = false,
  bool arrived = false,
}) {
  return policy.nextAnnouncement(
    previousStepIndex: previousStepIndex,
    currentStepIndex: currentStepIndex,
    distanceToTurnM: distanceToTurnM,
    speedMps: speedMps,
    muted: muted,
    lastSpokenAt: lastSpokenAt,
    instruction: instruction,
    isFinalStep: isFinalStep,
    arrived: arrived,
  );
}

void main() {
  group('announcement policy', () {
    test('a step change announces the maneuver immediately', () {
      final clock = _Clock();
      final policy = AnnouncementPolicy(clock: clock.call);

      final announcement = _ask(
        policy,
        previousStepIndex: 0,
        currentStepIndex: 1,
        distanceToTurnM: 500,
      );

      expect(announcement, isNotNull);
      expect(announcement!.kind, AnnouncementKind.maneuver);
      expect(announcement.threshold, AnnouncementThreshold.stepChange);
      expect(announcement.stepIndex, 1);
      expect(announcement.text, _instruction);
      expect(announcement.spokenAt, clock.now);
    });

    test('approaching a turn announces at the 300 m and 30 m thresholds once each',
        () {
      final clock = _Clock();
      final policy = AnnouncementPolicy(clock: clock.call);
      DateTime? lastSpokenAt;

      final stepChange = _ask(
        policy,
        previousStepIndex: 0,
        currentStepIndex: 1,
        distanceToTurnM: 500,
        lastSpokenAt: lastSpokenAt,
      );
      expect(stepChange?.threshold, AnnouncementThreshold.stepChange);
      lastSpokenAt = stepChange!.spokenAt;

      final announcements = <Announcement>[];
      // A steady approach: the guard is satisfied by a fix every 5 s.
      for (final distance in <double>[290, 280, 120, 95, 90, 25, 20]) {
        clock.advance();
        final announcement = _ask(
          policy,
          previousStepIndex: 1,
          currentStepIndex: 1,
          distanceToTurnM: distance,
          lastSpokenAt: lastSpokenAt,
        );
        if (announcement != null) {
          announcements.add(announcement);
          lastSpokenAt = announcement.spokenAt;
        }
      }

      expect(
        announcements.map((a) => a.threshold),
        [
          AnnouncementThreshold.far,
          AnnouncementThreshold.near,
          AnnouncementThreshold.imminent,
        ],
      );
      expect(announcements.map((a) => a.stepIndex).toSet(), {1});
      // Spoken distances are the measured ones (never invented), and the
      // immediate prompt keeps the maneuver wording verbatim.
      expect(
        announcements.first.text,
        'In 290 meters, turn right onto MG Road',
      );
      expect(
        announcements[1].text,
        'In 95 meters, turn right onto MG Road',
      );
      expect(announcements.last.text, _instruction);
      // The 300 m (far) and 30 m (imminent) thresholds each fired once.
      expect(
        announcements
            .where((a) => a.threshold == AnnouncementThreshold.far)
            .length,
        1,
      );
      expect(
        announcements
            .where((a) => a.threshold == AnnouncementThreshold.imminent)
            .length,
        1,
      );
    });

    test('thresholds scale with speed (300/100/30 in town, wider at speed)',
        () {
      expect(
        AnnouncementThresholds.forSpeed(0).far,
        announcementFarBaseM,
      );
      expect(
        AnnouncementThresholds.forSpeed(12).far,
        announcementFarBaseM,
      );
      expect(
        AnnouncementThresholds.forSpeed(12).near,
        announcementNearBaseM,
      );
      expect(
        AnnouncementThresholds.forSpeed(12).imminent,
        announcementImminentBaseM,
      );

      final fast = AnnouncementThresholds.forSpeed(30);
      expect(fast.far, 450);
      expect(fast.near, 150);
      expect(fast.imminent, 45);
      expect(fast.far, greaterThan(fast.near));
      expect(fast.near, greaterThan(fast.imminent));
    });

    test('a fast approach announces the wider far threshold town speed skips',
        () {
      final fastClock = _Clock();
      final fastPolicy = AnnouncementPolicy(clock: fastClock.call);
      final fastStep = _ask(
        fastPolicy,
        previousStepIndex: 0,
        currentStepIndex: 1,
        distanceToTurnM: 600,
        speedMps: 30,
      );
      expect(fastStep, isNotNull);
      fastClock.advance();
      final fast = _ask(
        fastPolicy,
        previousStepIndex: 1,
        currentStepIndex: 1,
        distanceToTurnM: 440,
        speedMps: 30,
        lastSpokenAt: fastStep!.spokenAt,
      );
      expect(fast?.threshold, AnnouncementThreshold.far);
      expect(fast!.text, contains('440 meters'));

      final townClock = _Clock();
      final townPolicy = AnnouncementPolicy(clock: townClock.call);
      final townStep = _ask(
        townPolicy,
        previousStepIndex: 0,
        currentStepIndex: 1,
        distanceToTurnM: 600,
        speedMps: 12,
      );
      expect(townStep, isNotNull);
      townClock.advance();
      expect(
        _ask(
          townPolicy,
          previousStepIndex: 1,
          currentStepIndex: 1,
          distanceToTurnM: 440,
          speedMps: 12,
          lastSpokenAt: townStep!.spokenAt,
        ),
        isNull,
      );
    });

    test('announcements do not repeat within 4 seconds', () {
      final clock = _Clock();
      final policy = AnnouncementPolicy(clock: clock.call);

      final stepChange = _ask(
        policy,
        previousStepIndex: 0,
        currentStepIndex: 1,
        distanceToTurnM: 500,
      );
      expect(stepChange, isNotNull);

      // 2 s later the far threshold is already crossed, but the guard holds.
      clock.advance(const Duration(seconds: 2));
      expect(
        _ask(
          policy,
          previousStepIndex: 1,
          currentStepIndex: 1,
          distanceToTurnM: 290,
          lastSpokenAt: stepChange!.spokenAt,
        ),
        isNull,
      );

      // Past the guard the same approach speaks once.
      clock.advance(const Duration(seconds: 2, milliseconds: 100));
      final far = _ask(
        policy,
        previousStepIndex: 1,
        currentStepIndex: 1,
        distanceToTurnM: 290,
        lastSpokenAt: stepChange.spokenAt,
      );
      expect(far?.threshold, AnnouncementThreshold.far);
    });

    test('muted mode returns null for every input and records nothing', () {
      final clock = _Clock();
      final policy = AnnouncementPolicy(clock: clock.call);

      final mutedInputs = <Announcement?>[
        _ask(
          policy,
          previousStepIndex: 0,
          currentStepIndex: 1,
          distanceToTurnM: 500,
          muted: true,
        ),
        _ask(
          policy,
          previousStepIndex: 1,
          currentStepIndex: 1,
          distanceToTurnM: 290,
          muted: true,
        ),
        _ask(
          policy,
          previousStepIndex: 1,
          currentStepIndex: 1,
          distanceToTurnM: 95,
          muted: true,
        ),
        _ask(
          policy,
          previousStepIndex: 1,
          currentStepIndex: 1,
          distanceToTurnM: 25,
          muted: true,
        ),
        _ask(
          policy,
          previousStepIndex: 1,
          currentStepIndex: 2,
          distanceToTurnM: 0,
          isFinalStep: true,
          arrived: true,
          muted: true,
        ),
      ];
      for (final input in mutedInputs) {
        expect(input, isNull);
        clock.advance();
      }

      // Nothing was consumed while muted: the first prompt fires on unmute.
      final announcement = _ask(
        policy,
        previousStepIndex: 0,
        currentStepIndex: 1,
        distanceToTurnM: 500,
      );
      expect(announcement?.threshold, AnnouncementThreshold.stepChange);
    });

    test('final step never loops prompt announcements', () {
      final clock = _Clock();
      final policy = AnnouncementPolicy(clock: clock.call);

      expect(
        _ask(
          policy,
          previousStepIndex: 1,
          currentStepIndex: 2,
          distanceToTurnM: 1000,
          isFinalStep: true,
        ),
        isNull,
      );
      clock.advance();
      expect(
        _ask(
          policy,
          previousStepIndex: 2,
          currentStepIndex: 2,
          distanceToTurnM: 250,
          isFinalStep: true,
        ),
        isNull,
      );
      clock.advance();
      expect(
        _ask(
          policy,
          previousStepIndex: 2,
          currentStepIndex: 2,
          distanceToTurnM: 15,
          isFinalStep: true,
        ),
        isNull,
      );
    });

    test('arrival announces exactly once', () {
      final clock = _Clock();
      final policy = AnnouncementPolicy(clock: clock.call);

      final arrival = _ask(
        policy,
        previousStepIndex: 2,
        currentStepIndex: 2,
        distanceToTurnM: 0,
        isFinalStep: true,
        arrived: true,
      );
      expect(arrival, isNotNull);
      expect(arrival!.kind, AnnouncementKind.arrival);
      expect(arrival.threshold, AnnouncementThreshold.arrival);
      expect(arrival.text, arrivalAnnouncement);

      // Even much later (the user chose to keep going), no second arrival.
      clock.advance(const Duration(seconds: 30));
      expect(
        _ask(
          policy,
          previousStepIndex: 2,
          currentStepIndex: 2,
          distanceToTurnM: 0,
          isFinalStep: true,
          arrived: true,
          lastSpokenAt: arrival.spokenAt,
        ),
        isNull,
      );
    });

    test('arrival is terminal: it is not swallowed by the repeat guard', () {
      final clock = _Clock();
      final policy = AnnouncementPolicy(clock: clock.call);

      final stepChange = _ask(
        policy,
        previousStepIndex: 0,
        currentStepIndex: 1,
        distanceToTurnM: 500,
      );
      expect(stepChange, isNotNull);

      // One second after a prompt the terminal arrival still speaks once.
      clock.advance(const Duration(seconds: 1));
      final arrival = _ask(
        policy,
        previousStepIndex: 1,
        currentStepIndex: 2,
        distanceToTurnM: 0,
        isFinalStep: true,
        arrived: true,
        lastSpokenAt: stepChange!.spokenAt,
      );
      expect(arrival?.kind, AnnouncementKind.arrival);
      expect(arrival?.text, arrivalAnnouncement);
    });

    test('reset re-arms step and arrival announcements for a new route', () {
      final clock = _Clock();
      final policy = AnnouncementPolicy(clock: clock.call);

      final first = _ask(
        policy,
        previousStepIndex: 0,
        currentStepIndex: 1,
        distanceToTurnM: 500,
      );
      expect(first, isNotNull);
      clock.advance();
      final arrival = _ask(
        policy,
        previousStepIndex: 1,
        currentStepIndex: 2,
        distanceToTurnM: 0,
        isFinalStep: true,
        arrived: true,
        lastSpokenAt: first!.spokenAt,
      );
      expect(arrival, isNotNull);

      policy.reset();
      final again = _ask(
        policy,
        previousStepIndex: -1,
        currentStepIndex: 1,
        distanceToTurnM: 500,
      );
      expect(again?.threshold, AnnouncementThreshold.stepChange);
    });

    test('no step / no instruction means no announcement', () {
      final policy = AnnouncementPolicy(clock: _Clock().call);
      expect(
        _ask(
          policy,
          previousStepIndex: 0,
          currentStepIndex: -1,
          instruction: '',
        ),
        isNull,
      );
      expect(
        _ask(
          policy,
          previousStepIndex: 0,
          currentStepIndex: 1,
          instruction: '   ',
        ),
        isNull,
      );
    });
  });
}
