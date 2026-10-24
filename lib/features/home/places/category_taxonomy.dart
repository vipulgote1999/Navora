import 'dart:convert';

import 'package:flutter/services.dart' show AssetBundle, rootBundle;

/// One OSM tag filter ("key=value") that identifies a POI category.
///
/// The first tag of a category is its primary Photon `osm_tag` filter; the
/// remaining (at most two) are secondary fallbacks for double-tagged POIs.
class OsmTag {
  final String key;
  final String value;

  const OsmTag(this.key, this.value);

  /// Photon filter syntax: `key:value`.
  String get photonFilter => '$key:$value';

  @override
  String toString() => photonFilter;
}

/// A displayed group of categories (Organic Maps-style category browse).
///
/// [icon] is a Material icon name resolved by `poi_icons.dart`;
/// [color] is the group tint (`#RRGGBB`) used for POI pins;
/// [featured] marks the core groups shown on the map assist-chip row.
class CategoryGroup {
  final String id;
  final String label;
  final String icon;
  final String color;
  final bool featured;

  const CategoryGroup({
    required this.id,
    required this.label,
    required this.icon,
    required this.color,
    this.featured = false,
  });
}

/// A searchable POI category with its authored OSM tag filters.
class Category {
  final String id;
  final String label;
  final String group;
  final String icon;

  /// Group tint (`#RRGGBB`) carried on the category so pin rendering never
  /// needs the whole taxonomy.
  final String color;

  /// Ordered OSM tags: primary first, up to two secondary fallbacks.
  final List<OsmTag> marks;

  const Category({
    required this.id,
    required this.label,
    required this.group,
    required this.icon,
    required this.color,
    required this.marks,
  });

  OsmTag get primaryMark => marks.first;

  List<OsmTag> get secondaryMarks =>
      marks.length <= 1 ? const <OsmTag>[] : marks.sublist(1);
}

/// The authored OSM category taxonomy (W1-2).
///
/// Loaded from `assets/categories/categories.json`; every lookup degrades to
/// `null`/`[]` rather than throwing so a corrupt asset can never break the
/// map (charter §3.3).
class CategoryTaxonomy {
  /// Registered flutter asset path.
  static const assetPath = 'assets/categories/categories.json';

  /// The maximum authored tag filters per category (primary + 2 secondary).
  static const maxMarksPerCategory = 3;

  final List<CategoryGroup> groups;
  final List<Category> categories;

  const CategoryTaxonomy._({
    required this.groups,
    required this.categories,
  });

  /// Empty taxonomy used when the asset cannot be read.
  static const empty = CategoryTaxonomy._(
    groups: <CategoryGroup>[],
    categories: <Category>[],
  );

  bool get isEmpty => categories.isEmpty;

  Category? byId(String id) {
    for (final c in categories) {
      if (c.id == id) return c;
    }
    return null;
  }

  CategoryGroup? groupById(String id) {
    for (final g in groups) {
      if (g.id == id) return g;
    }
    return null;
  }

  List<Category> categoriesInGroup(String groupId) => [
        for (final c in categories)
          if (c.group == groupId) c,
      ];

  /// Loads the taxonomy from the flutter asset bundle.
  ///
  /// Never throws: a missing/corrupt asset yields [empty] so category UI
  /// simply hides instead of breaking the map.
  static Future<CategoryTaxonomy> load({AssetBundle? bundle}) async {
    try {
      final raw = await (bundle ?? rootBundle).loadString(assetPath);
      return CategoryTaxonomy.fromJson(jsonDecode(raw));
    } catch (_) {
      return empty;
    }
  }

  /// Parses a decoded JSON payload. Pure and lenient: malformed groups and
  /// categories are skipped instead of failing the whole taxonomy.
  factory CategoryTaxonomy.fromJson(dynamic json) {
    if (json is! Map<String, dynamic>) return empty;

    final groups = <CategoryGroup>[];
    final seenGroups = <String>{};
    final rawGroups = json['groups'];
    if (rawGroups is List) {
      for (final raw in rawGroups) {
        if (raw is! Map<String, dynamic>) continue;
        final id = _nonEmpty(raw['id']);
        final label = _nonEmpty(raw['label']);
        final icon = _nonEmpty(raw['icon']);
        if (id == null || label == null || icon == null) continue;
        if (!seenGroups.add(id)) continue;
        groups.add(CategoryGroup(
          id: id,
          label: label,
          icon: icon,
          color: _hexOr(raw['color'], _fallbackColor),
          featured: raw['featured'] == true,
        ));
      }
    }
    final byGroupId = <String, CategoryGroup>{
      for (final g in groups) g.id: g
    };

    final categories = <Category>[];
    final seenCategories = <String>{};
    final rawCategories = json['categories'];
    if (rawCategories is List) {
      for (final raw in rawCategories) {
        if (raw is! Map<String, dynamic>) continue;
        final id = _nonEmpty(raw['id']);
        final label = _nonEmpty(raw['label']);
        final groupId = _nonEmpty(raw['group']);
        final icon = _nonEmpty(raw['icon']);
        if (id == null ||
            label == null ||
            groupId == null ||
            icon == null) {
          continue;
        }
        final group = byGroupId[groupId];
        if (group == null) continue; // Orphan categories are dropped.
        if (!seenCategories.add(id)) continue; // First definition wins.

        final marks = <OsmTag>[];
        final rawTags = raw['tags'];
        if (rawTags is List) {
          for (final tag in rawTags) {
            if (marks.length >= maxMarksPerCategory) break;
            if (tag is! Map<String, dynamic>) continue;
            final key = _nonEmpty(tag['key']);
            final value = _nonEmpty(tag['value']);
            if (key == null || value == null) continue;
            marks.add(OsmTag(key, value));
          }
        }
        if (marks.isEmpty) continue; // Untagged categories are unsearchable.
        categories.add(Category(
          id: id,
          label: label,
          group: groupId,
          icon: icon,
          color: group.color,
          marks: marks,
        ));
      }
    }
    return CategoryTaxonomy._(groups: groups, categories: categories);
  }

  static const _fallbackColor = '#5F6368';

  static String? _nonEmpty(dynamic v) {
    if (v is! String) return null;
    final trimmed = v.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  static String _hexOr(dynamic v, String fallback) {
    final s = _nonEmpty(v);
    if (s == null) return fallback;
    final normalized = s.startsWith('#') ? s : '#$s';
    return _hexPattern.hasMatch(normalized)
        ? normalized.toUpperCase()
        : fallback;
  }

  static final _hexPattern = RegExp(r'^#[0-9A-Fa-f]{6}$');
}
