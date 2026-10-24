import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:navora/features/home/places/wiki_repository.dart';

/// Canned Wikipedia REST summary payload (the subset the teaser needs).
const Map<String, Object?> _summaryPayload = {
  'type': 'standard',
  'title': 'Pune',
  'displaytitle': 'Pune',
  'description': 'City in Maharashtra, India',
  'extract': 'Pune is a sprawling city in the western Indian state of '
      'Maharashtra. It is known for its history and IT industry.',
  'thumbnail': {
    'source': 'https://upload.wikimedia.org/wikipedia/commons/pune.jpg',
    'width': 320,
    'height': 240,
  },
  'content_urls': {
    'desktop': {'page': 'https://en.wikipedia.org/wiki/Pune'},
    'mobile': {'page': 'https://en.m.wikipedia.org/wiki/Pune'},
  },
};

/// Canned Wikidata entity payload: one English sitelink title.
const Map<String, Object?> _entityPayload = {
  'entities': {
    'Q1538': {
      'sitelinks': {
        'enwiki': {'site': 'enwiki', 'title': 'Pune'},
        'dewiki': {'site': 'dewiki', 'title': 'Pune'},
      },
    },
  },
};

http.Response _json(Map<String, Object?> body) => http.Response(
      jsonEncode(body),
      200,
      headers: const {'content-type': 'application/json; charset=utf-8'},
    );

bool _hasUserAgent(http.Request request) => request.headers.keys
    .any((key) => key.toLowerCase() == 'user-agent');

void main() {
  group('wiki target from OSM tags', () {
    test('parses wikipedia=lang:Title and wikidata=Q id', () {
      final target = wikiTargetFromTags(const {
        'wikipedia': 'en:Pune',
        'wikidata': 'Q1538',
      });
      expect(target, isNotNull);
      expect(target!.language, 'en');
      expect(target.title, 'Pune');
      expect(target.wikidataId, 'Q1538');

      final other = wikiTargetFromTags(const {'wikipedia': 'de:Berlin'});
      expect(other?.language, 'de');
      expect(other?.title, 'Berlin');

      final wikidataOnly = wikiTargetFromTags(const {'wikidata': 'Q64'});
      expect(wikidataOnly?.language, 'en');
      expect(wikidataOnly?.title, isNull);
      expect(wikidataOnly?.wikidataId, 'Q64');
    });

    test('missing or malformed tags return null (section hides)', () {
      expect(wikiTargetFromTags(const {}), isNull);
      expect(wikiTargetFromTags(const {'name': 'Pune'}), isNull);
      expect(wikiTargetFromTags(const {'wikipedia': ''}), isNull);
      expect(wikiTargetFromTags(const {'wikipedia': 'Pune'}), isNull);
      expect(wikiTargetFromTags(const {'wikipedia': ':Pune'}), isNull);
      expect(wikiTargetFromTags(const {'wikipedia': 'en:'}), isNull);
      expect(wikiTargetFromTags(const {'wikidata': 'not-a-qid'}), isNull);
    });
  });

  group('wiki repository', () {
    test('wikipedia tag resolves to the summary endpoint and returns a teaser',
        () async {
      final requests = <http.Request>[];
      final client = MockClient((request) async {
        requests.add(request);
        return _json(_summaryPayload);
      });
      final repo = WikiRepository(client: client);

      final summary = await repo.fetchWikiSummary(const {'wikipedia': 'en:Pune'});

      expect(summary, isNotNull);
      expect(summary!.title, 'Pune');
      expect(summary.extract, startsWith('Pune is a sprawling city'));
      expect(summary.thumbnailUrl,
          'https://upload.wikimedia.org/wikipedia/commons/pune.jpg');
      expect(summary.url, 'https://en.wikipedia.org/wiki/Pune');
      expect(summary.language, 'en');
      expect(summary.description, 'City in Maharashtra, India');
      // Attribution is part of the contract (CC BY-SA).
      expect(summary.attribution, 'Wikipedia');
      expect(wikiAttribution, 'Wikipedia');

      expect(requests, hasLength(1));
      expect(requests.single.url.host, 'en.wikipedia.org');
      expect(requests.single.url.path, '/api/rest_v1/page/summary/Pune');
      expect(_hasUserAgent(requests.single), isTrue);
    });

    test('wikidata tag resolves through one bounded sitelink hop', () async {
      final requests = <http.Request>[];
      final client = MockClient((request) async {
        requests.add(request);
        if (request.url.host == 'www.wikidata.org') {
          return _json(_entityPayload);
        }
        return _json(_summaryPayload);
      });
      final repo = WikiRepository(client: client);

      final summary = await repo.fetchWikiSummary(const {'wikidata': 'Q1538'});

      expect(summary?.title, 'Pune');
      expect(summary?.url, 'https://en.wikipedia.org/wiki/Pune');
      // Exactly two requests: wikidata sitelink hop, then one summary.
      expect(requests, hasLength(2));
      expect(requests.first.url.host, 'www.wikidata.org');
      expect(
        requests.first.url.path,
        '/wiki/Special:EntityData/Q1538.json',
      );
      expect(requests.last.url.host, 'en.wikipedia.org');
      expect(_hasUserAgent(requests.first), isTrue);
    });

    test('wikipedia tag wins: no wikidata hop when both tags exist', () async {
      final requests = <http.Request>[];
      final client = MockClient((request) async {
        requests.add(request);
        return _json(_summaryPayload);
      });
      final repo = WikiRepository(client: client);

      final summary = await repo.fetchWikiSummary(const {
        'wikipedia': 'en:Pune',
        'wikidata': 'Q1538',
      });

      expect(summary?.title, 'Pune');
      expect(requests, hasLength(1));
      expect(requests.single.url.host, 'en.wikipedia.org');
    });

    test('missing wikidata sitelink hides the section (no summary fetch)',
        () async {
      final requests = <http.Request>[];
      final client = MockClient((request) async {
        requests.add(request);
        return _json(const {
          'entities': {
            'Q999999': {
              'sitelinks': {
                'frwiki': {'title': 'Ailleurs'},
              },
            },
          },
        });
      });
      final repo = WikiRepository(client: client);

      expect(await repo.fetchWikiSummary(const {'wikidata': 'Q999999'}), isNull);
      expect(requests, hasLength(1));
    });

    test('network failure returns null and never throws', () async {
      final failing = WikiRepository(
        client: MockClient((request) async {
          throw http.ClientException('offline', request.url);
        }),
      );
      expect(
        await failing.fetchWikiSummary(const {'wikipedia': 'en:Pune'}),
        isNull,
      );

      final notFound = WikiRepository(
        client: MockClient((request) async => http.Response('nope', 404)),
      );
      expect(
        await notFound.fetchWikiSummary(const {'wikipedia': 'en:Pune'}),
        isNull,
      );

      final garbage = WikiRepository(
        client: MockClient((request) async => http.Response('not json', 200)),
      );
      expect(
        await garbage.fetchWikiSummary(const {'wikipedia': 'en:Pune'}),
        isNull,
      );
    });

    test('a hanging request times out to null (8 s bounded, injectable)',
        () async {
      final repo = WikiRepository(
        client: MockClient((request) => Completer<http.Response>().future),
        timeout: const Duration(milliseconds: 20),
      );
      expect(
        await repo.fetchWikiSummary(const {'wikipedia': 'en:Pune'}),
        isNull,
      );
    });

    test('cache avoids a second request for the same tag target', () async {
      var calls = 0;
      final client = MockClient((request) async {
        calls++;
        return _json(_summaryPayload);
      });
      final repo = WikiRepository(client: client);

      final first = await repo.fetchWikiSummary(const {'wikipedia': 'en:Pune'});
      final second = await repo.fetchWikiSummary(const {'wikipedia': 'en:Pune'});

      expect(calls, 1);
      expect(second?.title, first?.title);

      // A different language target is a different cache entry.
      await repo.fetchWikiSummary(const {'wikipedia': 'de:Pune'});
      expect(calls, 2);
    });

    test('summary without an extract is rejected (no empty teaser)', () async {
      final repo = WikiRepository(
        client: MockClient((request) async => _json(const {
              'title': 'Pune',
              'extract': '',
            })),
      );
      expect(
        await repo.fetchWikiSummary(const {'wikipedia': 'en:Pune'}),
        isNull,
      );
    });

    test('attribution link is the canonical article URL when present',
        () async {
      final client = MockClient((request) async => _json(const {
            'title': 'Pune',
            'extract': 'Pune is a city.',
          }));
      final repo = WikiRepository(client: client);
      final summary =
          await repo.fetchWikiSummary(const {'wikipedia': 'en:Pune'});
      expect(summary, isNotNull);
      // No content_urls in the payload: fall back to the deterministic
      // canonical article URL for the resolved title.
      expect(summary!.url, 'https://en.wikipedia.org/wiki/Pune');
    });
  });
}
