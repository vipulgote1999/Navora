import 'dart:ui' show Tristate;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:navora/features/home/places/category_taxonomy.dart';
import 'package:navora/features/home/providers/map_ui_providers.dart';
import 'package:navora/features/home/widgets/assist_chips.dart';

void main() {
  // Load the authored asset once (real async) and inject it: in a widget test
  // the asset bundle load is real I/O that pumpAndSettle's fake clock does not
  // await, so the provider override keeps the chip assertions deterministic.
  late CategoryTaxonomy taxonomy;
  setUpAll(() async {
    taxonomy = await CategoryTaxonomy.load();
  });

  Future<ProviderContainer> pump(
    WidgetTester t, {
    List<Override> overrides = const [],
    CategoryTaxonomy? taxonomyOverride,
  }) async {
    final container = ProviderContainer(
      overrides: [
        categoryTaxonomyProvider.overrideWith(
          (ref) async => taxonomyOverride ?? taxonomy,
        ),
        ...overrides,
      ],
    );
    addTearDown(container.dispose);
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: AssistChips())),
      ),
    );
    await t.pumpAndSettle();
    return container;
  }

  Finder chipKey(String id) =>
      find.byKey(ValueKey<String>('category-chip-$id'));

  /// Scrolls the chip strip to [finder] before tapping: the row is wider than
  /// the 800px test surface under the test font, so off-screen chips need a
  /// scroll (same as a real user on a narrow phone).
  Future<void> tapChip(WidgetTester t, Finder finder) async {
    await t.ensureVisible(finder);
    await t.pump();
    await t.tap(finder);
    await t.pump();
  }

  testWidgets('category chips cover the core groups (Food/Fuel/Parking)',
      (t) async {
    await pump(t);
    // Ask Navora + mock ETA chips are preserved from the old row.
    expect(find.textContaining('Ask Navora'), findsOneWidget);
    expect(find.textContaining('straight-line'), findsOneWidget);
    // Category rows: an All reset plus the authored core groups.
    expect(chipKey('all'), findsOneWidget);
    expect(find.text('Food'), findsOneWidget);
    expect(find.text('Fuel'), findsOneWidget);
    expect(find.text('Parking'), findsOneWidget);
    expect(find.text('Groceries'), findsOneWidget);
    expect(find.text('Shopping'), findsOneWidget);
    expect(find.text('Hotels'), findsOneWidget);
  });

  testWidgets('category chips are >= 48dp with selected semantics',
      (t) async {
    final semantics = t.ensureSemantics();
    final container = await pump(t);

    for (final id in ['all', 'fuel', 'parking']) {
      final size = t.getSize(chipKey(id));
      expect(size.height, greaterThanOrEqualTo(48),
          reason: 'category chip $id must be >= 48dp tall');
    }

    expect(
      t.getSemantics(chipKey('fuel')).flagsCollection.isSelected,
      Tristate.isFalse,
    );
    await tapChip(t, chipKey('fuel'));
    expect(container.read(poiCategoryFilterProvider)!.id, 'fuel');
    expect(
      t.getSemantics(chipKey('fuel')).flagsCollection.isSelected,
      Tristate.isTrue,
    );
    // Colour is never the only cue: the label is explicit too.
    expect(t.getSemantics(chipKey('fuel')).label, contains('Fuel'));
    semantics.dispose();
  });

  testWidgets(
      'selecting Food/Fuel/Parking writes the filter provider; All clears',
      (t) async {
    final container = await pump(t);

    await tapChip(t, chipKey('parking'));
    expect(container.read(poiCategoryFilterProvider)!.id, 'parking');

    await tapChip(t, chipKey('fuel'));
    expect(container.read(poiCategoryFilterProvider)!.id, 'fuel');

    // Tapping the active chip toggles the filter off.
    await tapChip(t, chipKey('fuel'));
    expect(container.read(poiCategoryFilterProvider), isNull);

    // Food (the "where to eat" group) is selectable too.
    await tapChip(t, chipKey('eat'));
    expect(container.read(poiCategoryFilterProvider)!.id, 'eat');

    // All resets from a filtered state.
    await tapChip(t, chipKey('all'));
    expect(container.read(poiCategoryFilterProvider), isNull);
  });

  testWidgets('taxonomy failure degrades to the base chips, never throws',
      (t) async {
    await pump(t, taxonomyOverride: CategoryTaxonomy.empty);
    expect(find.textContaining('Ask Navora'), findsOneWidget);
    expect(find.textContaining('straight-line'), findsOneWidget);
    expect(chipKey('all'), findsOneWidget);
    expect(chipKey('fuel'), findsNothing);
    expect(t.takeException(), isNull);
  });
}
