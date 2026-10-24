import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
import 'package:navora/features/home/places/category_taxonomy.dart';
import 'package:navora/features/home/places/place_poi.dart';
import 'package:navora/features/home/places/viewport.dart';
import 'package:navora/shared/services/telemetry.dart';

import 'geocode_repository.dart';
import 'photon_repository.dart';

/// Keyless POI fetch over the public Overpass API (OpenStreetMap data).
///
/// Usage-gated by the caller (zoom + debounce + distance); every failure —
/// timeout, rate-limit, offline — returns `[]` so the map degrades to
/// tiles-only instead of erroring.
class PlacesRepository {
  PlacesRepository({DateTime Function()? now}) : _now = now ?? DateTime.now;

  static const overpassUrl = 'https://overpass-api.de/api/interpreter';
  static const nominatimUrl = 'https://nominatim.openstreetmap.org/search';
  static const fetchTimeout = Duration(seconds: 10);
  static const searchTimeout = Duration(seconds: 8);

  /// Clock seam for the Nominatim throttle (injectable in tests).
  final DateTime Function() _now;

  /// Last Nominatim category request (absolute policy: 1 req/s).
  DateTime? _lastNominatimCategoryAt;

  /// Nominatim usage policy: at most 1 request/second, so category taps that
  /// land closer together skip the fallback instead of queueing.
  static const nominatimCategoryMinInterval = Duration(milliseconds: 1100);
  static const nominatimCategoryTimeout = Duration(seconds: 8);
  static const nominatimCategoryLimit = 50;

  /// Structured Nominatim queries are the reliable category source: PROBED
  /// 2026-10-24 — `amenity=fuel&viewbox=…&bounded=1` returned 50 local fuels
  /// (HTTP 200), while Photon's text query only recalls places whose NAME
  /// contains the category word. Always on, but on-demand + throttled +
  /// cached, never per pan.
  static const categoryNominatimFallbackEnabled = true;

  /// Category fan-out bounds (audit §6.7 + fair use): at most 4 categories
  /// per group selection and at most 60 pins on the map.
  static const maxCategoriesPerGroup = 4;
  static const maxCategoryPins = 60;

  /// Overpass is the OPTIONAL category fallback only; PROBED 2026-10-24:
  /// every tested mirror times out from this host, so it never runs unless a
  /// build explicitly opts in with this compile-time flag.
  static const categoryFallbackTimeout = Duration(seconds: 6);
  static const overpassCategoryFallbackEnabled =
      bool.fromEnvironment('NAVORA_OVERPASS_CATEGORY_FALLBACK');

  /// Fetches up to 60 named POIs around ([lat], [lng]).
  ///
  /// [client] is injectable for tests; a fresh client is used per call
  /// otherwise and always closed.
  Future<List<PlacePoi>> fetchNearby({
    required double lat,
    required double lng,
    http.Client? client,
  }) async {
    // ~1.1km box — a walkable neighbourhood at z14+.
    const halfBox = 0.01;
    final south = lat - halfBox;
    final west = lng - halfBox;
    final north = lat + halfBox;
    final east = lng + halfBox;
    const query = '''
[out:json][timeout:10];
(
  node["amenity"~"^(restaurant|cafe|fast_food|fuel|hospital|pharmacy|atm|bank|school|place_of_worship)\$"](__S__,__W__,__N__,__E__);
  node["shop"](__S__,__W__,__N__,__E__);
  node["tourism"~"^(hotel|guest_house|attraction|museum)\$"](__S__,__W__,__N__,__E__);
);
out 60;
''';
    final body = query
        .replaceAll('__S__', '$south')
        .replaceAll('__W__', '$west')
        .replaceAll('__N__', '$north')
        .replaceAll('__E__', '$east');
    final owned = client == null;
    final httpClient = client ?? http.Client();
    try {
      final res = await httpClient
          .post(
            Uri.parse(overpassUrl),
            headers: {'User-Agent': 'Navora/1.0 (POI layer)'},
            body: {'data': body},
          )
          .timeout(fetchTimeout);
      if (res.statusCode != 200) return const [];
      final json = jsonDecode(res.body);
      if (json is! Map<String, dynamic>) return const [];
      return parsePois(json);
    } catch (_) {
      return const [];
    } finally {
      if (owned) httpClient.close();
    }
  }

  /// Category browse for one group (Organic Maps-style category chips).
  ///
  /// Fans out to at most [maxCategoriesPerGroup] Photon category queries with
  /// a bounded per-category tag fallback, then merges (dedupe + distance sort)
  /// and caps at [maxCategoryPins]. Empty/failed results are returned as `[]`
  /// and never throw. Overpass is tried ONLY when
  /// [allowOverpassFallback] is true (off by default — unreliable here) and is
  /// bounded by [categoryFallbackTimeout].
  Future<List<PlacePoi>> searchCategoryGroup({
    required CategoryGroup group,
    required List<Category> categories,
    required LatLng bias,
    required double zoom,
    ViewportBox? viewport,
    CategorySearchCache? cache,
    http.Client? client,
    bool allowOverpassFallback = overpassCategoryFallbackEnabled,
  }) async {
    final selected = categories.take(maxCategoriesPerGroup).toList();
    if (selected.isEmpty) return const [];
    final photon = PhotonRepository();
    // Multi-category groups send one request per category (no tag fallback)
    // so a single chip tap stays <= 4 Photon requests; a single-category
    // group may use its authored secondary tags (<= 3 requests).
    final multi = selected.length > 1;
    try {
      final perCategory = await Future.wait([
        for (final category in selected)
          photon.searchCategory(
            category: category,
            bias: bias,
            zoom: zoom,
            viewport: viewport,
            cache: cache,
            client: client,
            trySecondaryTags: !multi,
          ),
      ]);
      final merged = mergePoiPins(
        [for (final list in perCategory) ...list],
        from: bias,
        maxResults: maxCategoryPins,
      );
      if (merged.isNotEmpty) return merged;
      // Photon's text query misses categories whose label is not part of
      // POI names (fuel, parking, ATMs...). Structured Nominatim bbox search
      // is the free/keyless fallback, throttled to its 1 req/s policy.
      if (categoryNominatimFallbackEnabled) {
        final structured = await _nominatimCategoryPins(
          category: selected.first,
          bias: bias,
          zoom: zoom,
          viewport: viewport,
          cache: cache,
          client: client,
        );
        if (structured.isNotEmpty) return structured;
      }
      if (!allowOverpassFallback) return merged;
      return _fetchCategoryOverpass(
        category: selected.first,
        bias: bias,
        zoom: zoom,
        viewport: viewport,
        client: client,
      );
    } catch (_) {
      return const [];
    }
  }

  /// Structured Nominatim category search inside the viewport.
  ///
  /// Nominatim is free/keyless but capped at 1 request/second absolutely;
  /// this runs on demand only (after Photon found nothing in view), is
  /// skipped when another Nominatim category call happened less than
  /// [nominatimCategoryMinInterval] ago, and caches non-empty results by
  /// category + viewport. Every failure returns `[]`.
  Future<List<PlacePoi>> _nominatimCategoryPins({
    required Category category,
    required LatLng bias,
    required double zoom,
    ViewportBox? viewport,
    CategorySearchCache? cache,
    http.Client? client,
  }) async {
    final box = viewport ?? viewportBoxFor(center: bias, zoom: zoom);
    final cacheKey =
        CategorySearchCache.keyFor('nominatim-${category.id}', bias, zoom);
    final cached = cache?.get(cacheKey);
    if (cached != null) return cached;

    final now = _now();
    final last = _lastNominatimCategoryAt;
    if (last != null &&
        now.difference(last) < nominatimCategoryMinInterval) {
      return const [];
    }
    _lastNominatimCategoryAt = now;

    final tag = category.primaryMark;
    final params = <String, String>{
      tag.key: tag.value,
      // Nominatim viewbox order: minLon,maxLat,maxLon,minLat.
      'viewbox': '${box.west},${box.north},${box.east},${box.south}',
      'bounded': '1',
      'format': 'jsonv2',
      'limit': '$nominatimCategoryLimit',
      'accept-language': 'en',
    };
    final owned = client == null;
    final httpClient = client ?? http.Client();
    final stopwatch = Stopwatch()..start();
    try {
      final res = await httpClient
          .get(
            Uri.parse(nominatimUrl).replace(queryParameters: params),
            headers: {'User-Agent': 'Navora/1.0 (category browse)'},
          )
          .timeout(nominatimCategoryTimeout);
      if (res.statusCode != 200) return const [];
      final parsed = parseNominatimCategoryPois(
        jsonDecode(res.body),
        category: category,
        maxResults: maxCategoryPins,
      );
      final inside = sortPoisByDistance(
        [
          for (final poi in parsed)
            if (box.contains(poi.lat, poi.lng)) poi,
        ],
        bias,
      );
      if (inside.isNotEmpty) cache?.put(cacheKey, inside);
      return inside;
    } catch (_) {
      return const [];
    } finally {
      Telemetry.event('category_search', {
        'source': 'nominatim',
        'category': category.id,
        'ms': stopwatch.elapsedMilliseconds,
      });
      if (owned) httpClient.close();
    }
  }

  /// Builds the optional Overpass fallback query for [category]'s primary
  /// tag inside [box]. Pure (testable without network).
  static String categoryOverpassQuery(Category category, ViewportBox box) {
    final tag = category.primaryMark;
    return '[out:json][timeout:5];\n'
        '(\n'
        '  node["${tag.key}"="${tag.value}"]'
        '(${box.south},${box.west},${box.north},${box.east});\n'
        ');\n'
        'out 60;';
  }

  /// Optional Overpass fallback, bounded by [categoryFallbackTimeout].
  Future<List<PlacePoi>> _fetchCategoryOverpass({
    required Category category,
    required LatLng bias,
    required double zoom,
    ViewportBox? viewport,
    http.Client? client,
  }) async {
    final body = categoryOverpassQuery(
      category,
      viewport ?? viewportBoxFor(center: bias, zoom: zoom),
    );
    final owned = client == null;
    final httpClient = client ?? http.Client();
    try {
      final res = await httpClient
          .post(
            Uri.parse(overpassUrl),
            headers: {'User-Agent': 'Navora/1.0 (category fallback)'},
            body: {'data': body},
          )
          .timeout(categoryFallbackTimeout);
      if (res.statusCode != 200) return const [];
      final json = jsonDecode(res.body);
      if (json is! Map<String, dynamic>) return const [];
      return [
        for (final poi in parsePois(json))
          PlacePoi(
            name: poi.name,
            lat: poi.lat,
            lng: poi.lng,
            kind: category.label,
            categoryId: category.id,
            icon: category.icon,
            color: category.color,
          ),
      ];
    } catch (_) {
      return const [];
    } finally {
      if (owned) httpClient.close();
    }
  }

  /// Geocodes [query] via Nominatim, viewport-biased to ([lat], [lng]).
  ///
  /// Returns at most 5 results; every failure returns `[]`.
  /// [client] is injectable for tests.
  Future<List<PlaceSearchResult>> searchPlaces({
    required String query,
    double? lat,
    double? lng,
    http.Client? client,
  }) async {
    final q = query.trim();
    if (q.length < 3) return const [];
    final params = <String, String>{
      'q': q,
      'format': 'jsonv2',
      'limit': '5',
      'accept-language': 'en',
    };
    if (lat != null && lng != null) {
      params['viewbox'] = '${lng - 0.3},${lat + 0.3},${lng + 0.3},${lat - 0.3}';
      params['bounded'] = '0';
    }
    final owned = client == null;
    final httpClient = client ?? http.Client();
    final stopwatch = Stopwatch()..start();
    void log(bool ok, int count) => Telemetry.event('place_search', {
          'source': 'nominatim',
          'ms': stopwatch.elapsedMilliseconds,
          'ok': ok,
          'count': count,
        });
    try {
      final res = await httpClient
          .get(
            Uri.parse(nominatimUrl).replace(queryParameters: params),
            headers: {'User-Agent': 'Navora/1.0 (place search)'},
          )
          .timeout(searchTimeout);
      if (res.statusCode != 200) {
        log(false, 0);
        return const [];
      }
      final results = parseSearchResults(jsonDecode(res.body));
      log(true, results.length);
      return results;
    } catch (_) {
      log(false, 0);
      return const [];
    } finally {
      if (owned) httpClient.close();
    }
  }

  /// Autocompletes [query] via Photon (single call site for `MapsSearchBar`
  /// via [fetchSuggestions]).
  ///
  /// Logs `place_search` with the result count but no `ok` flag:
  /// [PhotonRepository.autocomplete] degrades every transport failure to
  /// `[]`, so success and throttling are indistinguishable downstream and
  /// `ok:true` would mask a ban.
  Future<List<PlaceSearchResult>> searchPhoton({
    required String query,
    double? lat,
    double? lng,
    http.Client? client,
  }) async {
    final stopwatch = Stopwatch()..start();
    final results = await PhotonRepository().autocomplete(
      query: query,
      lat: lat,
      lng: lng,
      client: client,
    );
    Telemetry.event('place_search', {
      'source': 'photon',
      'ms': stopwatch.elapsedMilliseconds,
      'count': results.length,
    });
    return results;
  }
}

/// Parses a Nominatim structured-search JSON array into category POIs.
///
/// Pure (no I/O). Names come from the `name` field (jsonv2) with the first
/// `display_name` segment as fallback; unnamed rows are dropped. Taxonomy
/// icon/tint are attached so pin rendering needs no taxonomy lookup.
List<PlacePoi> parseNominatimCategoryPois(
  dynamic json, {
  required Category category,
  int maxResults = 60,
}) {
  if (json is! List) return const [];
  final out = <PlacePoi>[];
  for (final e in json) {
    if (out.length >= maxResults) break;
    if (e is! Map<String, dynamic>) continue;
    final lat = double.tryParse('${e['lat']}');
    final lng = double.tryParse('${e['lon']}');
    if (lat == null || lng == null) continue;
    final rawName = (e['name'] as String?)?.trim();
    final display = (e['display_name'] as String?)?.trim();
    final name = (rawName != null && rawName.isNotEmpty)
        ? rawName
        : (display == null || display.isEmpty
            ? null
            : display.split(',').first.trim());
    if (name == null || name.isEmpty) continue;
    out.add(PlacePoi(
      name: name,
      lat: lat,
      lng: lng,
      kind: category.label,
      categoryId: category.id,
      icon: category.icon,
      color: category.color,
      osmType: normalizeOsmType(e['osm_type']),
      osmId: (e['osm_id'] as num?)?.toInt(),
      address: (display == null || display.isEmpty) ? null : display,
    ));
  }
  return out;
}
