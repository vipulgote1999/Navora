import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:navora/features/home/places/place_details.dart';
import 'package:navora/features/home/places/place_poi.dart';

/// Details/reverse-geocode seam: Nominatim in production, fake in tests.
abstract class PlaceLookup {
  /// Fetches OSM details for [poi] (null when unknown/failure).
  Future<PlaceDetails?> fetchPlaceDetails(PlacePoi poi);

  /// Reverse-geocodes a dropped pin to a short human label (null on failure).
  Future<String?> reverseLabel(double lat, double lng);
}

/// Keyless Nominatim detail lookup (PROBED 2026-10-24: /lookup HTTP 200 ~1.3 s).
///
/// Usage policy: 1 request/second absolute. Calls are therefore on-demand
/// only (a place tap), cached for [cacheTtl], and serialised by
/// [minRequestInterval] so a rapid second tap waits instead of bursting.
/// Every failure returns null — never a throw to the UI.
class NominatimLookup implements PlaceLookup {
  NominatimLookup({
    this.client,
    DateTime Function()? now,
    Future<void> Function(Duration)? delay,
    this.minRequestInterval = defaultMinRequestInterval,
    this.cacheTtl = defaultCacheTtl,
  })  : _now = now ?? DateTime.now,
        _delay = delay ?? _defaultDelay;

  static const lookupUrl = 'https://nominatim.openstreetmap.org/lookup';
  static const reverseUrl = 'https://nominatim.openstreetmap.org/reverse';
  static const requestTimeout = Duration(seconds: 8);
  static const defaultCacheTtl = Duration(minutes: 10);
  static const defaultMinRequestInterval = Duration(milliseconds: 1100);

  /// Injected client for tests; production owns its own (see [dispose]).
  final http.Client? client;
  final DateTime Function() _now;
  final Future<void> Function(Duration) _delay;
  final Duration minRequestInterval;
  final Duration cacheTtl;

  final _detailsCache = <String, ({PlaceDetails value, DateTime at})>{};
  final _labelCache = <String, ({String value, DateTime at})>{};
  DateTime? _lastRequestAt;
  http.Client? _ownedClient;
  bool _disposed = false;

  http.Client get _httpClient {
    final injected = client;
    if (injected != null) return injected;
    return _ownedClient ??= http.Client();
  }

  static Future<void> _defaultDelay(Duration duration) =>
      Future<void>.delayed(duration);

  /// Closes the owned HTTP client (injected clients are the caller's).
  void dispose() {
    _disposed = true;
    _ownedClient?.close();
    _ownedClient = null;
  }

  Future<void> _respectRateLimit() async {
    final now = _now();
    final last = _lastRequestAt;
    if (last != null) {
      final wait = minRequestInterval - now.difference(last);
      if (wait > Duration.zero) {
        await _delay(wait);
      }
    }
    _lastRequestAt = _now();
  }

  @override
  Future<PlaceDetails?> fetchPlaceDetails(PlacePoi poi) async {
    if (_disposed || !poi.hasOsmElement) return null;
    final key = poi.osmRef;
    final cached = _detailsCache[key];
    if (cached != null && _now().difference(cached.at) <= cacheTtl) {
      return cached.value;
    }
    try {
      await _respectRateLimit();
      final res = await _httpClient
          .get(
            Uri.parse(lookupUrl).replace(
              queryParameters: {
                'osm_ids': key,
                'format': 'jsonv2',
                'extratags': '1',
                'addressdetails': '1',
                'namedetails': '1',
                'accept-language': 'en',
              },
            ),
            headers: {'User-Agent': 'Navora/1.0 (place details)'},
          )
          .timeout(requestTimeout);
      if (res.statusCode != 200) return null;
      final details = parsePlaceDetailsLookup(jsonDecode(res.body));
      if (details != null) {
        _detailsCache[key] = (value: details, at: _now());
      }
      return details;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<String?> reverseLabel(double lat, double lng) async {
    if (_disposed) return null;
    final key = 'rev|${lat.toStringAsFixed(3)}|${lng.toStringAsFixed(3)}';
    final cached = _labelCache[key];
    if (cached != null && _now().difference(cached.at) <= cacheTtl) {
      return cached.value;
    }
    try {
      await _respectRateLimit();
      final res = await _httpClient
          .get(
            Uri.parse(reverseUrl).replace(
              queryParameters: {
                'format': 'jsonv2',
                'lat': lat.toString(),
                'lon': lng.toString(),
                'zoom': '18',
                'addressdetails': '1',
                'accept-language': 'en',
              },
            ),
            headers: {'User-Agent': 'Navora/1.0 (dropped pin)'},
          )
          .timeout(requestTimeout);
      if (res.statusCode != 200) return null;
      final decoded = jsonDecode(res.body);
      if (decoded is! Map<String, dynamic>) return null;
      final label = shortReverseLabel(decoded);
      if (label != null) {
        _labelCache[key] = (value: label, at: _now());
      }
      return label;
    } catch (_) {
      return null;
    }
  }
}

/// Shortens a Nominatim `/reverse` payload to a human label (pure).
///
/// Prefers the feature name, else the first two display-name segments, so a
/// dropped pin reads "MG Road, Shivajinagar" instead of a full postal line.
String? shortReverseLabel(Map<String, dynamic> json) {
  final name = (json['name'] as String?)?.trim();
  if (name != null && name.isNotEmpty) return name;
  final display = (json['display_name'] as String?)?.trim();
  if (display == null || display.isEmpty) return null;
  final parts = display
      .split(',')
      .map((part) => part.trim())
      .where((part) => part.isNotEmpty)
      .take(2)
      .toList();
  return parts.isEmpty ? null : parts.join(', ');
}
