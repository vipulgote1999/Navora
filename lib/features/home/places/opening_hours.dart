/// Opening-hours subset parser (Organic Maps `pp.opening_hours` parity).
///
/// Parses the documented OSM subset only — day specifications (`Mo-Fr`,
/// `Mo,We`), time ranges (`09:00-18:00`, multiple comma-separated ranges),
/// `24/7` and `off`/`closed`. Anything outside the subset returns an
/// UNKNOWN status: the app never guesses open/closed (charter §3.2).
library;

/// One weekday row of the weekly schedule (Monday-first ordering).
class OpeningDayRow {
  final String day;
  final String text;
  final bool closed;

  const OpeningDayRow({
    required this.day,
    required this.text,
    required this.closed,
  });
}

/// Result of parsing an `opening_hours` tag.
class OpeningStatus {
  /// True/false when known; null = parser does not understand the tag.
  final bool? openNow;

  /// Next open→closed (or closed→open) boundary; null when unknown or
  /// 24/7 (no change).
  final DateTime? nextChange;

  /// Monday-first weekly rows; empty when the syntax is unknown.
  final List<OpeningDayRow> week;

  /// The original tag text (kept for honest display, never rewritten).
  final String? raw;

  const OpeningStatus._({
    this.openNow,
    this.nextChange,
    this.week = const [],
    this.raw,
  });

  /// Unknown syntax: no open/closed claim at all.
  const OpeningStatus.unknown({String? raw}) : this._(raw: raw);

  bool get isUnknown => openNow == null;

  /// TalkBack-friendly status text (icon + text, never colour only).
  String get statusLabel =>
      isUnknown ? 'Hours unknown' : (openNow! ? 'Open' : 'Closed');

  /// e.g. `Closes 18:00`, `Opens Thu 09:00`, `Open 24 hours`.
  String? describeChange(DateTime now) {
    if (isUnknown) return null;
    final change = nextChange;
    if (change == null) {
      return openNow! ? 'Open 24 hours' : null;
    }
    final hm = '${_two(change.hour)}:${_two(change.minute)}';
    final sameDay = change.year == now.year &&
        change.month == now.month &&
        change.day == now.day;
    final day = _dayNames[change.weekday - 1];
    if (openNow!) return sameDay ? 'Closes $hm' : 'Closes $day $hm';
    return sameDay ? 'Opens $hm' : 'Opens $day $hm';
  }
}

const _dayNames = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

const _dayIndex = {
  'mo': 1,
  'tu': 2,
  'we': 3,
  'th': 4,
  'fr': 5,
  'sa': 6,
  'su': 7,
};

final _timeRange = RegExp(r'^([01]\d|2[0-3]):([0-5]\d)-([01]\d|2[0-3]):([0-5]\d)$');

String _two(int value) => value.toString().padLeft(2, '0');

String _hm(int minutes) => '${_two(minutes ~/ 60)}:${_two(minutes % 60)}';

class _Window {
  final int start;
  final int end;

  const _Window(this.start, this.end);
}

class _Rule {
  final Set<int> days;
  final bool closed;
  final List<_Window> windows;

  const _Rule({required this.days, required this.closed, this.windows = const []});
}

Set<int>? _parseDaySpec(String token) {
  final days = <int>{};
  for (final part in token.split(',')) {
    final piece = part.trim();
    if (piece.isEmpty) return null;
    final range = piece.split('-');
    if (range.length == 1) {
      final day = _dayIndex[range.single.toLowerCase()];
      if (day == null) return null;
      days.add(day);
    } else if (range.length == 2) {
      final start = _dayIndex[range[0].toLowerCase()];
      final end = _dayIndex[range[1].toLowerCase()];
      if (start == null || end == null) return null;
      if (start <= end) {
        for (var day = start; day <= end; day++) {
          days.add(day);
        }
      } else {
        // Wrapping range (e.g. Fr-Mo).
        for (var day = start; day <= 7; day++) {
          days.add(day);
        }
        for (var day = 1; day <= end; day++) {
          days.add(day);
        }
      }
    } else {
      return null;
    }
  }
  return days.isEmpty ? null : days;
}

_Rule? _parseRule(String text) {
  final tokens = text.split(RegExp(r'\s+'));
  var index = 0;
  final days = <int>{};
  while (index < tokens.length) {
    final parsed = _parseDaySpec(tokens[index]);
    if (parsed == null) break;
    days.addAll(parsed);
    index++;
  }
  final rest = tokens.sublist(index).join(' ').trim();
  if (rest.isEmpty) return null;
  final lowered = rest.toLowerCase();
  if (lowered == 'off' || lowered == 'closed') {
    if (days.isEmpty) return null;
    return _Rule(days: days, closed: true);
  }
  final windows = <_Window>[];
  for (final part in rest.split(',')) {
    final compact = part.trim().replaceAll(' ', '');
    final match = _timeRange.firstMatch(compact);
    if (match == null) return null;
    final start = int.parse(match.group(1)!) * 60 + int.parse(match.group(2)!);
    final end = int.parse(match.group(3)!) * 60 + int.parse(match.group(4)!);
    if (start == end) return null; // Zero-length window: outside the subset.
    windows.add(_Window(start, end));
  }
  if (windows.isEmpty) return null;
  return _Rule(days: days, closed: false, windows: windows);
}

/// Parses an OSM `opening_hours` value against [now] (injectable clock).
///
/// Returns an [OpeningStatus]; unsupported syntax yields
/// [OpeningStatus.isUnknown] — never a fabricated open/closed claim.
OpeningStatus parseOpeningHours(String? raw, {required DateTime now}) {
  final text = raw?.trim();
  if (text == null || text.isEmpty) return const OpeningStatus.unknown();

  if (text == '24/7') {
    return OpeningStatus._(
      openNow: true,
      week: [
        for (final day in _dayNames)
          OpeningDayRow(day: day, text: '24 hours', closed: false),
      ],
      raw: text,
    );
  }

  final rules = <_Rule>[];
  for (final part in text.split(';')) {
    final ruleText = part.trim();
    if (ruleText.isEmpty) return OpeningStatus.unknown(raw: text);
    final rule = _parseRule(ruleText);
    if (rule == null) return OpeningStatus.unknown(raw: text);
    rules.add(rule);
  }
  if (rules.isEmpty) return OpeningStatus.unknown(raw: text);

  final windowsByDay = <int, List<_Window>>{};
  for (final rule in rules) {
    if (rule.closed) continue;
    final appliesTo = rule.days.isEmpty
        ? const [1, 2, 3, 4, 5, 6, 7]
        : rule.days;
    for (final day in appliesTo) {
      windowsByDay.putIfAbsent(day, () => []).addAll(rule.windows);
    }
  }
  for (final windows in windowsByDay.values) {
    windows.sort((a, b) => a.start.compareTo(b.start));
  }

  final week = <OpeningDayRow>[];
  for (var day = 1; day <= 7; day++) {
    final windows = windowsByDay[day];
    if (windows == null || windows.isEmpty) {
      week.add(OpeningDayRow(day: _dayNames[day - 1], text: 'Closed', closed: true));
    } else {
      week.add(OpeningDayRow(
        day: _dayNames[day - 1],
        text: windows.map((w) => '${_hm(w.start)}-${_hm(w.end)}').join(', '),
        closed: false,
      ));
    }
  }

  final nowMin = now.hour * 60 + now.minute;
  var openNow = false;
  for (final window in windowsByDay[now.weekday] ?? const <_Window>[]) {
    if (window.start <= window.end) {
      if (nowMin >= window.start && nowMin < window.end) openNow = true;
    } else if (nowMin >= window.start) {
      openNow = true;
    }
  }
  if (!openNow) {
    final yesterday = now.weekday == 1 ? 7 : now.weekday - 1;
    for (final window in windowsByDay[yesterday] ?? const <_Window>[]) {
      if (window.start > window.end && nowMin < window.end) openNow = true;
    }
  }

  final midnight = DateTime(now.year, now.month, now.day);
  final candidates = <DateTime>[];
  // Start at yesterday so an overnight window (e.g. Fr 18:00-02:00) that is
  // still open after midnight reports TODAY's closing time.
  for (var offset = -1; offset <= 8; offset++) {
    final dayStart = midnight.add(Duration(days: offset));
    final day = dayStart.weekday;
    for (final window in windowsByDay[day] ?? const <_Window>[]) {
      final startAt = dayStart.add(Duration(minutes: window.start));
      final endAt = window.start <= window.end
          ? dayStart.add(Duration(minutes: window.end))
          : dayStart.add(Duration(days: 1, minutes: window.end));
      if (openNow) {
        if (endAt.isAfter(now)) candidates.add(endAt);
      } else if (startAt.isAfter(now)) {
        candidates.add(startAt);
      }
    }
  }
  DateTime? nextChange;
  for (final candidate in candidates) {
    if (nextChange == null || candidate.isBefore(nextChange)) {
      nextChange = candidate;
    }
  }

  return OpeningStatus._(
    openNow: openNow,
    nextChange: nextChange,
    week: List.unmodifiable(week),
    raw: text,
  );
}
