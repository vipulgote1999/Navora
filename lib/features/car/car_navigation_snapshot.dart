/// Car-safe navigation snapshot shared with Android Auto.
///
/// Mirrors the native contract in
/// android/app/src/main/kotlin/com/navora/navora/car/CarBridge.kt.
/// Keep the channel name, method names, keys and limits in sync.
class CarNavigationSnapshot {
  /// Must match CarBridge.METHOD_CHANNEL.
  static const channelName = 'navora/car';

  /// Must match CarBridge keys.
  static const keyDestination = 'destination';
  static const keyManeuverText = 'maneuverText';
  static const keyRoad = 'road';
  static const keyDistanceM = 'distanceM';
  static const keyDurationS = 'durationS';
  static const keyStepM = 'stepM';
  static const keyTitles = 'titles';

  /// W2-4: integer trip progress mirrored from the phone guidance bar.
  static const keyCompletionPercent = 'completionPercent';

  /// Must match CarNavState limits.
  static const maxTrips = 6;
  static const maxTitleChars = 40;
  static const maxTextChars = 120;
  static const maxCompletionPercent = 100;

  /// Must match CarBridge search-result keys (car search command results).
  static const keySearchQuery = 'query';
  static const keySearchResults = 'results';
  static const keySearchFailed = 'failed';
  static const keySearchTitle = 'title';
  static const keySearchSubtitle = 'subtitle';
  static const keySearchLat = 'lat';
  static const keySearchLng = 'lng';

  final String destination;
  final String maneuverText;
  final String road;
  final double distanceM;
  final int durationS;
  final double stepM;

  /// Trip progress 0..100 (W2-4), mirrored by the car guidance screen.
  /// Defaults to 0 so existing call sites stay valid.
  final int completionPercent;

  const CarNavigationSnapshot({
    required this.destination,
    this.maneuverText = '',
    this.road = '',
    required this.distanceM,
    required this.durationS,
    this.stepM = 0,
    this.completionPercent = 0,
  });

  /// Car distraction + template constraints. Mirrors CarBridge validation.
  bool get isValid {
    final String dest = destination.trim();
    if (dest.isEmpty) return false;
    if (distanceM < 0 || durationS < 0 || stepM < 0) return false;
    if (completionPercent < 0 ||
        completionPercent > maxCompletionPercent) {
      return false;
    }
    return true;
  }

  Map<String, Object?> toMap() => {
        keyDestination: destination.trim().takeChars(maxTitleChars),
        keyManeuverText: maneuverText.trim().takeChars(maxTextChars),
        keyRoad: road.trim().takeChars(maxTitleChars),
        keyDistanceM: distanceM.clamp(0, 9999999),
        keyDurationS: durationS.clamp(0, 99999),
        keyStepM: stepM.clamp(0, 9999999),
        keyCompletionPercent: completionPercent.clamp(0, maxCompletionPercent),
      };

  /// Sanitizes trip titles exactly like native (trim, drop empty, dedupe, cap 6).
  static List<String> sanitizeTitles(Iterable<String?>? raw) {
    if (raw == null) return const [];
    final seen = <String>{};
    final out = <String>[];
    for (final item in raw) {
      final t = (item ?? '').trim().takeChars(maxTitleChars);
      if (t.isEmpty || !seen.add(t)) continue;
      out.add(t);
      if (out.length >= maxTrips) break;
    }
    return out;
  }
}

/// One car-safe destination search row.
///
/// Mirrors a Photon/Nominatim result for the native car SearchTemplate
/// (CarNavState.CarSearchResult in Kotlin). The car may only show short
/// rows: 40-char title, 120-char subtitle, max 5 rows, valid coordinates.
class CarSearchResult {
  /// Must match CarBridge.MAX_SEARCH_RESULTS.
  static const maxResults = 5;

  /// Must match CarNavState.MAX_TEXT_CHARS (subtitle uses the text cap).
  static const maxSubtitleChars = CarNavigationSnapshot.maxTextChars;

  final String title;
  final String subtitle;
  final double lat;
  final double lng;

  const CarSearchResult({
    required this.title,
    this.subtitle = '',
    required this.lat,
    required this.lng,
  });

  /// Car template constraints: non-empty title + finite in-range coordinates.
  bool get isValid {
    if (title.trim().isEmpty) return false;
    if (!lat.isFinite || !lng.isFinite) return false;
    if (lat < -90 || lat > 90) return false;
    if (lng < -180 || lng > 180) return false;
    return true;
  }

  Map<String, Object?> toMap() => {
        CarNavigationSnapshot.keySearchTitle:
            title.trim().takeChars(CarNavigationSnapshot.maxTitleChars),
        CarNavigationSnapshot.keySearchSubtitle:
            subtitle.trim().takeChars(maxSubtitleChars),
        CarNavigationSnapshot.keySearchLat: lat,
        CarNavigationSnapshot.keySearchLng: lng,
      };

  /// Sanitized wire rows (invalid dropped, cap [maxResults]) exactly like
  /// the native CarBridge.sanitizeSearchResults keeps them.
  static List<Map<String, Object?>> sanitizeList(
    Iterable<CarSearchResult>? results,
  ) {
    if (results == null) return const [];
    final out = <Map<String, Object?>>[];
    for (final result in results) {
      if (!result.isValid) continue;
      out.add(result.toMap());
      if (out.length >= maxResults) break;
    }
    return out;
  }
}

extension StringTakeChars on String {
  String takeChars(int max) => length <= max ? this : substring(0, max);
}
