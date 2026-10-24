import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:navora/features/home/places/category_taxonomy.dart';
import 'package:navora/features/home/places/poi_icons.dart';

/// Contract for the authored OSM category taxonomy that backs Organic
/// Maps-style category browse (W1-2). The asset is authored from OSM wiki
/// tag conventions; these tests pin its shape and the Dart lookups.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('authored asset', () {
    late CategoryTaxonomy taxonomy;

    setUpAll(() async {
      taxonomy = await CategoryTaxonomy.load();
    });

    test('loads from the registered flutter asset', () async {
      // The production loader uses [rootBundle]; prove the asset is
      // registered in pubspec so a release build can load it too.
      final raw = await rootBundle.loadString(CategoryTaxonomy.assetPath);
      expect(raw, isNotEmpty);
      expect(taxonomy.isEmpty, isFalse);
    });

    test('has at least ~40 categories', () {
      expect(taxonomy.categories.length, greaterThanOrEqualTo(40));
    });

    test('has at least the 12 core groups', () {
      const core = [
        'eat',
        'food',
        'transport',
        'fuel',
        'parking',
        'shopping',
        'hotel',
        'tourism',
        'atm',
        'bank',
        'health',
        'pharmacy',
        'charging',
      ];
      final ids = taxonomy.groups.map((g) => g.id).toSet();
      for (final id in core) {
        expect(ids, contains(id), reason: 'missing core group $id');
        expect(taxonomy.groupById(id), isNotNull);
      }
      expect(taxonomy.groups.length, greaterThanOrEqualTo(12));
    });

    test('every core group is featured on the chip row', () {
      final featured = taxonomy.groups
          .where((g) => g.featured)
          .map((g) => g.id)
          .toSet();
      for (final id in ['eat', 'transport', 'fuel', 'parking', 'shopping']) {
        expect(featured, contains(id));
      }
    });

    test('every category has non-empty id/label/icon/tags', () {
      for (final c in taxonomy.categories) {
        expect(c.id.trim(), isNotEmpty);
        expect(c.label.trim(), isNotEmpty, reason: '${c.id} label');
        expect(c.icon.trim(), isNotEmpty, reason: '${c.id} icon');
        expect(c.group.trim(), isNotEmpty, reason: '${c.id} group');
        expect(c.marks, isNotEmpty, reason: '${c.id} needs an OSM tag');
        expect(c.marks.length, lessThanOrEqualTo(3),
            reason: '${c.id}: primary + at most 2 secondary tags');
        for (final mark in c.marks) {
          expect(mark.key.trim(), isNotEmpty);
          expect(mark.value.trim(), isNotEmpty);
          expect(mark.photonFilter, '${mark.key}:${mark.value}');
        }
        // Every category belongs to a declared group.
        expect(taxonomy.groupById(c.group), isNotNull,
            reason: '${c.id} references unknown group ${c.group}');
      }
    });

    test('ids and group ids are unique', () {
      final catIds = taxonomy.categories.map((c) => c.id).toList();
      expect(catIds.toSet().length, catIds.length);
      final groupIds = taxonomy.groups.map((g) => g.id).toList();
      expect(groupIds.toSet().length, groupIds.length);
    });

    test('lookup by id is stable; unknown id returns null', () {
      final fuel = taxonomy.byId('fuel');
      expect(fuel, isNotNull);
      expect(fuel!.id, 'fuel');
      expect(fuel.label, isNotEmpty);
      expect(identical(taxonomy.byId('fuel'), fuel), isTrue);
      expect(taxonomy.byId('not-a-category'), isNull);
      expect(taxonomy.byId(''), isNull);
      expect(taxonomy.groupById('nope'), isNull);
    });

    test('categoriesInGroup returns only that group', () {
      final eat = taxonomy.categoriesInGroup('eat');
      expect(eat, isNotEmpty);
      expect(eat.every((c) => c.group == 'eat'), isTrue);
      expect(taxonomy.categoriesInGroup('nope'), isEmpty);
    });

    test('every authored icon resolves to a Material icon', () {
      // A typo would silently fall back to the neutral pin; pin the map.
      for (final c in taxonomy.categories) {
        expect(poiCategoryIcons.containsKey(c.icon), isTrue,
            reason: '${c.id} icon "${c.icon}" is not a known Material icon');
      }
      for (final g in taxonomy.groups) {
        expect(poiCategoryIcons.containsKey(g.icon), isTrue,
            reason: 'group ${g.id} icon "${g.icon}" is not a known icon');
      }
    });

    test('every authored colour is a #RRGGBB tint', () {
      final hex = RegExp(r'^#[0-9A-Fa-f]{6}$');
      for (final g in taxonomy.groups) {
        expect(hex.hasMatch(g.color), isTrue,
            reason: 'group ${g.id} colour ${g.color}');
      }
      for (final c in taxonomy.categories) {
        expect(hex.hasMatch(c.color), isTrue,
            reason: 'category ${c.id} colour ${c.color}');
      }
    });

    test('primary mark is the first tag; secondary marks are bounded', () {
      final bank = taxonomy.byId('bank');
      expect(bank, isNotNull);
      expect(bank!.primaryMark.photonFilter, isNotEmpty);
      expect(bank.secondaryMarks.length, lessThanOrEqualTo(2));
      if (bank.marks.length > 1) {
        expect(bank.secondaryMarks.first, bank.marks[1]);
      }
    });
  });

  group('fromJson tolerance (corrupt / partial assets)', () {
    test('non-map payload degrades to empty, never throws', () {
      expect(CategoryTaxonomy.fromJson(null).isEmpty, isTrue);
      expect(CategoryTaxonomy.fromJson('nope').isEmpty, isTrue);
      expect(CategoryTaxonomy.fromJson([]).isEmpty, isTrue);
      expect(CategoryTaxonomy.fromJson({'categories': 'bad'}).isEmpty, isTrue);
      expect(CategoryTaxonomy.fromJson(<String, dynamic>{}).isEmpty, isTrue);
    });

    test('skips malformed categories and unknown groups', () {
      final taxonomy = CategoryTaxonomy.fromJson({
        'groups': [
          {'id': 'eat', 'label': 'Food', 'icon': 'restaurant', 'color': '#E53935'},
          {'id': '', 'label': 'Bad', 'icon': 'x'},
        ],
        'categories': [
          {
            'id': 'restaurant',
            'label': 'Restaurants',
            'group': 'eat',
            'icon': 'restaurant',
            'tags': [
              {'key': 'amenity', 'value': 'restaurant'}
            ],
          },
          {
            // Empty tags: dropped.
            'id': 'no_tags',
            'label': 'No tags',
            'group': 'eat',
            'icon': 'place',
            'tags': [],
          },
          {
            // Unknown group: dropped.
            'id': 'orphan',
            'label': 'Orphan',
            'group': 'missing',
            'icon': 'place',
            'tags': [
              {'key': 'amenity', 'value': 'cafe'}
            ],
          },
          {
            // Duplicate id: dropped (first wins).
            'id': 'restaurant',
            'label': 'Dup',
            'group': 'eat',
            'icon': 'place',
            'tags': [
              {'key': 'amenity', 'value': 'fast_food'}
            ],
          },
        ],
      });
      expect(taxonomy.categories, hasLength(1));
      expect(taxonomy.categories.first.id, 'restaurant');
      expect(taxonomy.categories.first.color, '#E53935');
      expect(taxonomy.groups, hasLength(1));
    });

    test('extra tags beyond primary + 2 secondaries are dropped', () {
      final taxonomy = CategoryTaxonomy.fromJson({
        'groups': [
          {'id': 'eat', 'label': 'Food', 'icon': 'restaurant', 'color': '#E53935'},
        ],
        'categories': [
          {
            'id': 'restaurant',
            'label': 'Restaurants',
            'group': 'eat',
            'icon': 'restaurant',
            'tags': [
              {'key': 'amenity', 'value': 'restaurant'},
              {'key': 'amenity', 'value': 'fast_food'},
              {'key': 'amenity', 'value': 'food_court'},
              {'key': 'amenity', 'value': 'bar'},
            ],
          },
        ],
      });
      expect(taxonomy.categories.single.marks, hasLength(3));
    });
  });
}
