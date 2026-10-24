import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

/// Keyless place enrichment from Wikipedia's public REST API.
///
/// Fair use by construction (parity guard 6.11): requests happen only on an
/// explicit place-details tap (never per pin), carry an identifying
/// User-Agent, time out after [wikiTimeout], are cached per target and resolve
/// a wikidata tag with at most one sitelink hop. Every failure returns null so
/// the UI simply hides the section - no fabricated teaser, no throw.

/// Visible attribution for a Wikipedia teaser (CC BY-SA).
const String wikiAttribution = 'Wikipedia';

/// Link target for the attribution label (opens the source site).
const String wikiAttributionUrl = 'https://www.wikipedia.org/';

/// Bounded request timeout (8 s, same policy as the other free services).
const Duration wikiTimeout = Duration(seconds: 8);

/// Identifying User-Agent required by Wikimedia API etiquette.
const String wikiUserAgent =
    'Navora/1.0 (free group-trip navigation; on-demand place enrichment)';

/// Language used when a POI carries only a wikidata tag (UI language).
const String wikiDefaultLanguage = 'en';

/// A resolved Wikipedia teaser for one tagged place.
class WikiSummary {
  const WikiSummary({
    required this.title,
    required this.extract,
    required this.language,
    required this.url,
    this.thumbnailUrl,
    this.description,
  });

  /// Article title exactly as the API returned it.
  final String title;

  /// Plain-text teaser extract (never empty; empty payloads are rejected).
  final String extract;

  /// Article language code (en), used for the attribution link.
  final String language;

  /// Canonical article URL (content_urls.desktop.page, else constructed).
  final String url;

  /// Lead image URL when the article has a thumbnail.
  final String? thumbnailUrl;

  /// Short Wikidata description (City in Maharashtra, India), when present.
  final String? description;

  /// Attribution line the sheet must render next to the teaser.
  String get attribution => wikiAttribution;

  /// Parses one REST summary payload. Pure (no I/O).
  ///
  /// Null when the payload is malformed or has no extract: an empty teaser is
  /// never shown, so the caller hides the section (no fabricated content).
  static WikiSummary? parse(
    dynamic json, {
    required String language,
    required String fallbackTitle,
  }) {
    if (json is! Map<String, dynamic>) return null;
    final title = _nonEmpty(json['title']) ?? fallbackTitle;
    final extract = _nonEmpty(json['extract']);
    if (title.isEmpty || extract == null) return null;
    return WikiSummary(
      title: title,
      extract: extract,
      language: language,
      url: _articleUrl(json, language, title),
      thumbnailUrl: _thumbnailUrl(json),
      description: _nonEmpty(json['description']),
    );
  }

  static String _articleUrl(
    Map<String, dynamic> json,
    String language,
    String title,
  ) {
    final urls = json['content_urls'];
    if (urls is Map) {
      final desktop = urls['desktop'];
      if (desktop is Map) {
        final page = _nonEmpty(desktop['page']);
        if (page != null) return page;
      }
    }
    // Deterministic canonical article URL for the resolved title.
    return Uri.https('$language.wikipedia.org', '/wiki/${_titlePath(title)}')
        .toString();
  }

  static String? _thumbnailUrl(Map<String, dynamic> json) {
    final thumbnail = json['thumbnail'];
    if (thumbnail is! Map) return null;
    return _nonEmpty(thumbnail['source']);
  }
}

/// A POI's resolved wiki fetch target (from OSM/Nominatim tags).
class WikiTarget {
  const WikiTarget({required this.language, this.title, this.wikidataId});

  /// Article language from the wikipedia tag prefix (defaults to en).
  final String language;

  /// Direct article title from the wikipedia tag, when present.
  final String? title;

  /// Wikidata id from the wikidata tag, resolved through one sitelink hop.
  final String? wikidataId;

  /// Cache identity: a wikipedia tag and a wikidata tag for the same article
  /// are distinct entries (the direct title skips the hop).
  String get cacheKey =>
      title != null ? '$language:$title' : 'wikidata:$wikidataId';

  /// Parses wikipedia=lang:Title / wikidata=Q123 OSM tags.
  ///
  /// Strict: a wikipedia tag without a language prefix (or an empty title) is
  /// malformed and yields null rather than guessing a language; the sheet
  /// then shows nothing for that POI.
  static WikiTarget? fromTags(Map<String, String>? tags) {
    if (tags == null || tags.isEmpty) return null;
    String? language;
    String? title;
    final wikipedia = tags['wikipedia']?.trim();
    if (wikipedia != null && wikipedia.isNotEmpty) {
      final separator = wikipedia.indexOf(':');
      if (separator <= 0) return null;
      final rawLanguage =
          wikipedia.substring(0, separator).trim().toLowerCase();
      final rawTitle = wikipedia.substring(separator + 1).trim();
      if (rawLanguage.isEmpty || rawTitle.isEmpty) return null;
      if (!_languagePattern.hasMatch(rawLanguage)) return null;
      language = rawLanguage;
      title = rawTitle;
    }
    final rawWikidata = tags['wikidata']?.trim();
    final wikidataId =
        (rawWikidata != null && _wikidataPattern.hasMatch(rawWikidata))
            ? rawWikidata
            : null;
    if (language == null && wikidataId == null) return null;
    return WikiTarget(
      language: language ?? wikiDefaultLanguage,
      title: title,
      wikidataId: wikidataId,
    );
  }
}

/// Extracts a [WikiTarget] from OSM tags; null when the place is untagged.
WikiTarget? wikiTargetFromTags(Map<String, String> tags) =>
    WikiTarget.fromTags(tags);

/// In-memory teaser cache (bounded; app-lifetime via [wikiRepositoryProvider]).
class WikiCache {
  WikiCache({this.maxEntries = 64});

  final int maxEntries;
  final _entries = <String, WikiSummary>{};

  WikiSummary? get(String key) => _entries[key];

  void put(String key, WikiSummary value) {
    if (_entries.length >= maxEntries) {
      _entries.remove(_entries.keys.first);
    }
    _entries[key] = value;
  }

  int get length => _entries.length;
}

/// Fetches Wikipedia teasers for tagged POIs.
///
/// [client] is injectable for tests; when omitted a per-request client is
/// created and closed. Never throws: every failure (offline, timeout,
/// non-200, malformed payload, unresolvable tag) returns null.
class WikiRepository {
  factory WikiRepository({
    http.Client? client,
    Duration timeout = wikiTimeout,
    WikiCache? cache,
  }) =>
      WikiRepository._(client, timeout, cache ?? WikiCache());

  WikiRepository._(this._client, this.timeout, this._cache);

  final http.Client? _client;
  final Duration timeout;
  final WikiCache _cache;

  /// Teaser for the place carrying [tags], or null when untagged/unavailable.
  Future<WikiSummary?> fetchWikiSummary(Map<String, String> tags) async {
    final target = wikiTargetFromTags(tags);
    if (target == null) return null;
    final cached = _cache.get(target.cacheKey);
    if (cached != null) return cached;
    final summary = await _fetch(target);
    if (summary != null) _cache.put(target.cacheKey, summary);
    return summary;
  }

  Future<WikiSummary?> _fetch(WikiTarget target) async {
    try {
      final language = target.language;
      var title = target.title;
      if (title == null) {
        final wikidataId = target.wikidataId;
        if (wikidataId == null) return null;
        // One bounded hop: wikidata sitelinks -> article title.
        title = await _resolveSitelink(wikidataId, language);
        if (title == null) return null;
      }
      final payload = await _getJson(_summaryUri(language, title));
      return WikiSummary.parse(
        payload,
        language: language,
        fallbackTitle: title,
      );
    } catch (_) {
      // Offline / timeout / malformed payload: hide the section.
      return null;
    }
  }

  /// Resolves a wikidata id to its article title via one sitelink lookup.
  Future<String?> _resolveSitelink(String wikidataId, String language) async {
    final payload = await _getJson(
      Uri.https(
        'www.wikidata.org',
        '/wiki/Special:EntityData/$wikidataId.json',
      ),
    );
    if (payload is! Map<String, dynamic>) return null;
    final entities = payload['entities'];
    if (entities is! Map) return null;
    final entity = entities[wikidataId];
    if (entity is! Map) return null;
    final sitelinks = entity['sitelinks'];
    if (sitelinks is! Map) return null;
    final link = sitelinks['${language}wiki'];
    if (link is! Map) return null;
    return _nonEmpty(link['title']);
  }

  Uri _summaryUri(String language, String title) => Uri.https(
        '$language.wikipedia.org',
        '/api/rest_v1/page/summary/${_titlePath(title)}',
      );

  /// GETs [uri] and decodes JSON; null on any HTTP/transport failure.
  Future<dynamic> _getJson(Uri uri) async {
    final owned = _client == null;
    final client = _client ?? http.Client();
    try {
      final response = await client.get(
        uri,
        headers: const {
          'User-Agent': wikiUserAgent,
          'Accept': 'application/json',
        },
      ).timeout(timeout);
      if (response.statusCode != 200) return null;
      return jsonDecode(response.body);
    } catch (_) {
      return null;
    } finally {
      if (owned) client.close();
    }
  }

}

/// Wikipedia REST titles use underscores for spaces.
String _titlePath(String title) => title.replaceAll(' ', '_');

/// Trimmed non-empty string, else null (empty payload fields are absent).
String? _nonEmpty(Object? value) {
  final text = value is String ? value.trim() : null;
  return (text == null || text.isEmpty) ? null : text;
}

final RegExp _wikidataPattern = RegExp(r'^Q[0-9]+$');
final RegExp _languagePattern = RegExp(r'^[a-z]{2,3}(-[a-z0-9]{2,8})?$');

/// App-lifetime wiki repository (teaser cache shared across place taps).
final wikiRepositoryProvider = Provider<WikiRepository>((ref) {
  return WikiRepository();
});
