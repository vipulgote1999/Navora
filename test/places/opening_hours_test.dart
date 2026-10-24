import 'package:flutter_test/flutter_test.dart';
import 'package:navora/features/home/places/opening_hours.dart';

/// The opening-hours subset parser is pure and clock-injectable: it must
/// answer open/closed from OSM `opening_hours` tags WITHOUT ever guessing
/// (charter §3.2 — no fabricated data).
DateTime _at(int m, int d, int h, [int min = 0]) => DateTime(2026, m, d, h, min);

void main() {
  group('parseOpeningHours — parseable subset', () {
    test('Mo-Fr 09:00-18:00 computes open/closed and nextChange', () {
      // Wednesday 10:00 — inside the window.
      final open = parseOpeningHours('Mo-Fr 09:00-18:00', now: _at(10, 21, 10));
      expect(open.isUnknown, isFalse);
      expect(open.openNow, isTrue);
      expect(open.nextChange, _at(10, 21, 18));
      expect(open.statusLabel, 'Open');
      expect(open.describeChange(_at(10, 21, 10)), 'Closes 18:00');

      // Wednesday 19:00 — closed until Thursday 09:00.
      final closed =
          parseOpeningHours('Mo-Fr 09:00-18:00', now: _at(10, 21, 19));
      expect(closed.openNow, isFalse);
      expect(closed.nextChange, _at(10, 22, 9));
      expect(closed.statusLabel, 'Closed');
      expect(closed.describeChange(_at(10, 21, 19)), 'Opens Thu 09:00');
    });

    test('24/7 is always open with no next change', () {
      final status = parseOpeningHours('24/7', now: _at(10, 21, 3));
      expect(status.isUnknown, isFalse);
      expect(status.openNow, isTrue);
      expect(status.nextChange, isNull);
      expect(status.week, hasLength(7));
      expect(status.week.every((r) => r.text == '24 hours' && !r.closed), isTrue);
      expect(status.describeChange(_at(10, 21, 3)), 'Open 24 hours');
    });

    test('Sa off is honoured (and unlisted days are closed)', () {
      const raw = 'Mo-Fr 09:00-18:00; Sa off';
      final sat = parseOpeningHours(raw, now: _at(10, 24, 10)); // Saturday
      expect(sat.openNow, isFalse);
      // Sunday is not listed: closed, so the next opening is Monday 09:00.
      expect(sat.nextChange, _at(10, 26, 9));

      final fri = parseOpeningHours(raw, now: _at(10, 23, 10)); // Friday
      expect(fri.openNow, isTrue);

      expect(sat.week, hasLength(7));
      expect(sat.week[5].day, 'Sat');
      expect(sat.week[5].closed, isTrue);
      expect(sat.week[5].text, 'Closed');
      expect(sat.week[6].day, 'Sun');
      expect(sat.week[6].closed, isTrue);
    });

    test('multiple time ranges and comma day lists', () {
      const raw = 'Mo,We 09:00-12:00,14:00-18:00';
      final midday = parseOpeningHours(raw, now: _at(10, 21, 13)); // Wed 13
      expect(midday.openNow, isFalse);
      expect(midday.nextChange, _at(10, 21, 14));

      final morning = parseOpeningHours(raw, now: _at(10, 21, 10));
      expect(morning.openNow, isTrue);
      expect(morning.nextChange, _at(10, 21, 12));
      expect(morning.week[0].text, contains('09:00-12:00'));
      expect(morning.week[0].text, contains('14:00-18:00'));
      expect(morning.week[0].closed, isFalse);
      expect(morning.week[1].closed, isTrue); // Tuesday not listed
      expect(morning.week[2].closed, isFalse); // Wednesday listed
    });

    test('time-only rule applies every day', () {
      final status = parseOpeningHours('09:00-17:00', now: _at(10, 21, 12));
      expect(status.openNow, isTrue);
      expect(status.week, hasLength(7));
      expect(status.week.every((r) => !r.closed), isTrue);
    });

    test('overnight range stays open after midnight', () {
      // Friday 18:00-02:00 → Saturday 01:00 is still open.
      final status =
          parseOpeningHours('Fr 18:00-02:00', now: _at(10, 24, 1));
      expect(status.openNow, isTrue);
      expect(status.nextChange, _at(10, 24, 2));
    });

    test('week rows are Monday-first and stable across clocks', () {
      final a = parseOpeningHours('Mo-Fr 09:00-18:00', now: _at(10, 21, 10));
      expect(
        a.week.map((r) => r.day).toList(),
        ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'],
      );
      final b = parseOpeningHours('Mo-Fr 09:00-18:00', now: _at(10, 25, 20));
      expect(
        b.week.map((r) => r.text).toList(),
        a.week.map((r) => r.text).toList(),
      );
      expect(a.week.first.text, '09:00-18:00');
      expect(a.week[5].text, 'Closed');
    });
  });

  group('parseOpeningHours — honest unknown (never a guess)', () {
    test('unparseable values return unknown status', () {
      const raws = [
        '',
        '   ',
        'by appointment',
        'Sunrise-sunset',
        'Mo-Fr 9-18', // not the documented HH:MM form
        'Mo-Fr 25:00-26:00', // invalid clock values
        'Mo-Fr 09:00-18:00; PH off', // public holidays unsupported
        'garbage',
        'Mo-Fr 09:00-18:00 off?',
      ];
      for (final raw in raws) {
        final status = parseOpeningHours(raw, now: _at(10, 21, 10));
        expect(status.isUnknown, isTrue, reason: raw);
        expect(status.openNow, isNull, reason: raw);
        expect(status.nextChange, isNull, reason: raw);
        expect(status.week, isEmpty, reason: raw);
        expect(status.statusLabel, 'Hours unknown', reason: raw);
        expect(status.describeChange(_at(10, 21, 10)), isNull, reason: raw);
      }
    });

    test('null raw is unknown without throwing', () {
      final status = parseOpeningHours(null, now: _at(10, 21, 10));
      expect(status.isUnknown, isTrue);
      expect(status.raw, isNull);
    });

    test('raw string is preserved for honest display', () {
      final parsed = parseOpeningHours('Mo-Fr 09:00-18:00', now: _at(10, 21, 10));
      expect(parsed.raw, 'Mo-Fr 09:00-18:00');
    });
  });
}
