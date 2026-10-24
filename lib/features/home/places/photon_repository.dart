import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
import 'package:navora/features/home/places/category_taxonomy.dart';
import 'package:navora/features/home/places/place_poi.dart';
import 'package:navora/features/home/places/viewport.dart';
import 'package:navora/shared/services/telemetry.dart';

import 'geocode_repository.dart';

/// Keyless autocomplete over the Photon API (OpenStreetMap data).
///
/// Policy-safe by construction: min-length gated by the caller path,
/// valid User-Agent, 8s timeout, every failure returns `[]`.
class PhotonRepository {
  static const photonUrl = 'https://photon.komoot.io/api';
  static const autocompleteTimeout = Duration(seconds: 8);

  /// Category-query timeout: the same bounded 8 s as autocomplete.
  static const categorySearchTimeout = Duration(seconds: 8);

  /// PROBED 2026-10-24: `q=<category>` + `osm_tag=key:value` returns HTTP
  /// 200 in ~0.8 s. Results are NOT distance-sorted, so the client filters
  /// to the viewport box and sorts by distance.
  static const categoryResultLimit = 50;

  /// Photon location bias strength from the probe (`location_bias_scale=0.8`).
  static const categoryBiasScale = 0.8;

  /// Autocompletes [query] via Photon, biased to ([lat], [lng]) when given.
  ///
  /// Returns at most 5 results; every failure returns `[]`.
  /// [client] is injectable for tests.
  Future<List<PlaceSearchResult>> autocomplete({
    required String query,
    double? lat,
    double? lng,
    http.Client? client,
  }) async {
    final q = query.trim();
    if (q.length < 3) return const [];
    final params = <String, String>{
      'q': q,
      'limit': '5',
    };
    if (lat != null && lng != null) {
      params['lat'] = '$lat';
      params['lon'] = '$lng';
    }
    final owned = client == null;
    final httpClient = client ?? http.Client();
    try {
      final res = await httpClient
          .get(
            Uri.parse(photonUrl).replace(queryParameters: params),
            headers: {'User-Agent': 'Navora/1.0 (photon autocomplete)'},
          )
          .timeout(autocompleteTimeout);
      if (res.statusCode != 200) return const [];
      return parsePhotonResults(jsonDecode(res.body));
    } catch (_) {
      return const [];
    } finally {
      if (owned) httpClient.close();
    }
  }

  /// Category browse over Photon's tag filter (W1-2).
  ///
  /// Sends a non-empty `q` (the category label — PROBED: empty q is a 400)
  /// plus the category's primary `osm_tag`, the camera bias and
  /// `location_bias_scale=0.8`. Secondary tags are tried (sequentially,
  /// bounded to 2 extra requests) only when the primary tag found nothing.
  /// Results are filtered to [viewport] and distance-sorted; failures yield
  /// `[]` so the caller keeps the pins already on screen.
  Future<List<PlacePoi>> searchCategory({
    required Category category,
    required LatLng bias,
    required double zoom,
    ViewportBox? viewport,
    CategorySearchCache? cache,
    http.Client? client,
    bool trySecondaryTags = true,
  }) async {
    final label = category.label.trim();
    if (label.isEmpty || category.marks.isEmpty) return const [];
    final box = viewport ?? viewportBoxFor(center: bias, zoom: zoom);
    final cacheKey = CategorySearchCache.keyFor(category.id, bias, zoom);
    final cached = cache?.get(cacheKey);
    if (cached != null) return cached;

    final owned = client == null;
    final httpClient = client ?? http.Client();
    final stopwatch = Stopwatch()..start();
    try {
      var results = await _searchMark(
        httpClient,
        category: category,
        mark: category.primaryMark,
        bias: bias,
        viewport: box,
      );
      if (results.isEmpty && trySecondaryTags) {
        // Bounded fan-out: at most the authored secondary tags (<= 2).
        for (final mark in category.secondaryMarks) {
          results = await _searchMark(
            httpClient,
            category: category,
            mark: mark,
            bias: bias,
            viewport: box,
          );
          if (results.isNotEmpty) break;
        }
      }
      // Empty results are never cached: a transient failure must not poison
      // the viewport for the whole TTL.
      if (results.isNotEmpty) cache?.put(cacheKey, results);
      return results;
    } catch (_) {
      return const [];
    } finally {
      Telemetry.event('category_search', {
        'source': 'photon',
        'category': category.id,
        'ms': stopwatch.elapsedMilliseconds,
      });
      if (owned) httpClient.close();
    }
  }

  /// One Photon request for [mark]; filters to [viewport] and sorts.
  Future<List<PlacePoi>> _searchMark(
    http.Client client, {
    required Category category,
    required OsmTag mark,
    required LatLng bias,
    required ViewportBox viewport,
  }) async {
    final res = await client
        .get(
          Uri.parse(photonUrl).replace(
            queryParameters: categoryParams(
              category: category,
              mark: mark,
              bias: bias,
              viewport: viewport,
            ),
          ),
          headers: {'User-Agent': 'Navora/1.0 (photon category)'},
        )
        .timeout(categorySearchTimeout);
    if (res.statusCode != 200) return const [];
    final json = jsonDecode(res.body);
    final parsed = parsePhotonPois(json, category: category);
    final inside = [
      for (final poi in parsed)
        if (viewport.contains(poi.lat, poi.lng)) poi,
    ];
    return sortPoisByDistance(inside, bias);
  }

  /// Request params for one category tag mark (pure, testable).
  ///
  /// `q` is always non-empty (PROBED: empty q => 400) and `bbox` narrows the
  /// candidate set server-side (PROBED: q + bbox returned only in-box
  /// features). The client still applies [ViewportBox] filtering + distance
  /// sorting because Photon results are not distance-sorted.
  static Map<String, String> categoryParams({
    required Category category,
    required OsmTag mark,
    required LatLng bias,
    required ViewportBox viewport,
  }) =>
      {
        'q': category.label.trim(),
        'osm_tag': mark.photonFilter,
        'lat': bias.latitude.toString(),
        'lon': bias.longitude.toString(),
        'location_bias_scale': '$categoryBiasScale',
        'limit': '$categoryResultLimit',
        'bbox': '${viewport.west},${viewport.south},'
            '${viewport.east},${viewport.north}',
      };
}

/// Composes an address line from Photon properties; null when absent.
///
/// Photon exposes street/city/country (no full postal string); a missing
/// combination renders nothing rather than inventing an address.
String? photonAddressFromProps(Map<String, dynamic> props) {
  String? part(String key) {
    final value = props[key]?.toString().trim();
    return (value == null || value.isEmpty) ? null : value;
  }

  final street = part('street');
  final number = part('housenumber');
  final city = part('city');
  final country = part('country');
  final line = <String>[];
  if (street != null && number != null) {
    line.add('$number $street');
  } else if (street != null) {
    line.add(street);
  }
  if (city != null) line.add(city);
  if (country != null) line.add(country);
  return line.isEmpty ? null : line.join(', ');
}

/// Parses a Photon category GeoJSON payload into POI pins. Pure (no I/O).
///
/// Unnamed features are dropped (unnamed pins are noise); taxonomy icon and
/// tint are attached so pin rendering needs no taxonomy lookup.
List<PlacePoi> parsePhotonPois(
  dynamic json, {
  required Category category,
  int maxResults = 60,
}) {
  if (json is! Map<String, dynamic>) return const [];
  final features = json['features'];
  if (features is! List) return const [];
  final out = <PlacePoi>[];
  for (final f in features) {
    if (out.length >= maxResults) break;
    if (f is! Map<String, dynamic>) continue;
    final geometry = f['geometry'];
    if (geometry is! Map<String, dynamic>) continue;
    final coords = geometry['coordinates'];
    if (coords is! List || coords.length < 2) continue;
    final lng = double.tryParse('${coords[0]}');
    final lat = double.tryParse('${coords[1]}');
    if (lat == null || lng == null) continue;
    final props = f['properties'];
    final propsMap =
        props is Map<String, dynamic> ? props : const <String, dynamic>{};
    final name = (propsMap['name'] as String?)?.trim();
    if (name == null || name.isEmpty) continue;
    final wikipedia = (propsMap['wikipedia'] as String?)?.trim();
    final wikidata = (propsMap['wikidata'] as String?)?.trim();
    out.add(PlacePoi(
      name: name,
      lat: lat,
      lng: lng,
      kind: category.label,
      categoryId: category.id,
      icon: category.icon,
      color: category.color,
      osmType: normalizeOsmType(propsMap['osm_type']),
      osmId: (propsMap['osm_id'] as num?)?.toInt(),
      tags: poiDetailTagsFrom(propsMap),
      address: photonAddressFromProps(propsMap),
      wikipedia: (wikipedia == null || wikipedia.isEmpty) ? null : wikipedia,
      wikidata: (wikidata == null || wikidata.isEmpty) ? null : wikidata,
    ));
  }
  return out;
}

/// Parses a Photon GeoJSON payload into results. Pure (no I/O).
List<PlaceSearchResult> parsePhotonResults(dynamic json,
    {int maxResults = 5}) {
  if (json is! Map<String, dynamic>) return const [];
  final features = json['features'];
  if (features is! List) return const [];
  final out = <PlaceSearchResult>[];
  for (final f in features) {
    if (out.length >= maxResults) break;
    if (f is! Map<String, dynamic>) continue;
    final geometry = f['geometry'];
    if (geometry is! Map<String, dynamic>) continue;
    final coords = geometry['coordinates'];
    if (coords is! List || coords.length < 2) continue;
    final lng = double.tryParse('${coords[0]}');
    final lat = double.tryParse('${coords[1]}');
    if (lat == null || lng == null) continue;
    final props = f['properties'];
    final propsMap = props is Map<String, dynamic> ? props : const {};
    String? nonEmpty(String key) {
      final v = (propsMap[key] as String?)?.trim();
      return (v == null || v.isEmpty) ? null : v;
    }

    final name = nonEmpty('name');
    final street = nonEmpty('street');
    final city = nonEmpty('city');
    final country = nonEmpty('country');
    final title = name ?? street ?? city ?? 'Unknown place';
    final subtitle = [name, city, country]
        .where((s) => s != null && s.isNotEmpty)
        .join(', ');
    out.add(PlaceSearchResult(
      title: title,
      subtitle: subtitle,
      lat: lat,
      lng: lng,
    ));
  }
  return out;
}

/// In-memory search-result cache with TTL expiry.
class SearchCache {
  final Duration ttl;
  final _entries = <String, ({List<PlaceSearchResult> value, DateTime at})>{};

  SearchCache({this.ttl = const Duration(minutes: 10)});

  /// Normalizes a cache key: lowercase trimmed query + rounded coords.
  static String keyFor(String query, double? lat, double? lng) {
    final q = query.trim().toLowerCase();
    final loc = (lat != null && lng != null)
        ? '${lat.toStringAsFixed(3)},${lng.toStringAsFixed(3)}'
        : 'noloc';
    return '$q|$loc';
  }

  List<PlaceSearchResult>? get(String key) {
    final entry = _entries[key];
    if (entry == null) return null;
    if (DateTime.now().difference(entry.at) > ttl) {
      _entries.remove(key);
      return null;
    }
    return entry.value;
  }

  void put(String key, List<PlaceSearchResult> v) {
    _entries[key] = (value: v, at: DateTime.now());
  }
}

/// Category-search cache: keyed by category + 3dp camera coordinates
/// (identical viewport reuses the network result; a visible camera move
/// misses it).
class CategorySearchCache {
  static const defaultTtl = Duration(minutes: 10);

  final Duration ttl;
  final _entries = <String, ({List<PlacePoi> value, DateTime at})>{};

  CategorySearchCache({this.ttl = defaultTtl});

  static String keyFor(String categoryId, LatLng center, double zoom) {
    final loc = '${center.latitude.toStringAsFixed(3)},'
        '${center.longitude.toStringAsFixed(3)}';
    return '$categoryId|$loc|${zoom.toStringAsFixed(1)}';
  }

  List<PlacePoi>? get(String key) {
    final entry = _entries[key];
    if (entry == null) return null;
    if (DateTime.now().difference(entry.at) > ttl) {
      _entries.remove(key);
      return null;
    }
    return entry.value;
  }

  void put(String key, List<PlacePoi> v) {
    _entries[key] = (value: v, at: DateTime.now());
  }
}
