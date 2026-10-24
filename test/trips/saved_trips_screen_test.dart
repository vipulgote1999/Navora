import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:navora/features/home/providers/map_ui_providers.dart';
import 'package:navora/features/trips/data/mock_trip_datasource.dart';
import 'package:navora/features/trips/providers/trip_providers.dart';
import 'package:navora/features/trips/ui/saved_trips_screen.dart';
import 'package:navora/features/trips/ui/trip_share_card.dart';
import 'package:navora/shared/models/trip.dart';

/// Deterministic join-code generator: cycles through [codes].
String Function() _codeGen(List<String> codes) {
  var i = 0;
  return () => codes[i++ % codes.length];
}

Trip _shareTrip() => Trip(
      id: 't1',
      name: 'Pune Getaway',
      origin: 'Pune',
      destination: 'Lonavala',
      status: TripStatus.planning,
      hostUid: 'host-uid',
      joinCode: 'TRIP-7K2Q',
      maxParticipants: 4,
    );

/// Mounts a [Consumer] on [container] and captures its [WidgetRef] so the
/// WidgetRef-typed persistence helpers can be exercised in tests.
Future<WidgetRef> _widgetRef(WidgetTester t, ProviderContainer c) async {
  WidgetRef? captured;
  await t.pumpWidget(
    UncontrolledProviderScope(
      container: c,
      child: Consumer(
        builder: (context, ref, _) {
          captured = ref;
          return const SizedBox();
        },
      ),
    ),
  );
  return captured!;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<ProviderContainer> pumpSaved(
    WidgetTester t, {
    required MockTripDataSource repo,
    required List<String> savedIds,
  }) async {
    final container = ProviderContainer(
      overrides: [tripRepositoryProvider.overrideWithValue(repo)],
    );
    addTearDown(container.dispose);
    container.read(savedTripIdsProvider.notifier).state = savedIds;
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: SavedTripsScreen()),
      ),
    );
    await t.pump();
    return container;
  }

  testWidgets('saved trips render ordered by save time with 48dp '
      'open/remove targets and semantics labels', (t) async {
    final repo = MockTripDataSource(
      joinCodeGenerator: _codeGen(['TRIP-AA11', 'TRIP-BB22', 'TRIP-CC33']),
    );
    final alpha = await repo.createTrip(
      name: 'Alpha Ride',
      origin: 'Pune',
      destination: 'A',
      hostUid: 'mock-uid',
    );
    final bravo = await repo.createTrip(
      name: 'Bravo Ride',
      origin: 'Pune',
      destination: 'B',
      hostUid: 'mock-uid',
    );
    final charlie = await repo.createTrip(
      name: 'Charlie Ride',
      origin: 'Pune',
      destination: 'C',
      hostUid: 'mock-uid',
    );

    // Saved oldest -> newest: ordering must show the latest save on top.
    await pumpSaved(
      t,
      repo: repo,
      savedIds: [alpha.id, bravo.id, charlie.id],
    );

    expect(find.text('Alpha Ride'), findsOneWidget);
    expect(find.text('Bravo Ride'), findsOneWidget);
    expect(find.text('Charlie Ride'), findsOneWidget);
    expect(
      t.getTopLeft(find.text('Charlie Ride')).dy,
      lessThan(t.getTopLeft(find.text('Alpha Ride')).dy),
    );

    for (final label in [
      'Open saved trip Charlie Ride',
      'Remove saved trip Charlie Ride',
    ]) {
      final finder = find.bySemanticsLabel(label);
      expect(finder, findsOneWidget);
      final size = t.getSize(finder);
      expect(size.width, greaterThanOrEqualTo(48));
      expect(size.height, greaterThanOrEqualTo(48));
    }
  });

  testWidgets('removing a saved trip updates the list and persists', (t) async {
    final repo = MockTripDataSource(
      joinCodeGenerator: _codeGen(['TRIP-AA11', 'TRIP-BB22']),
    );
    final alpha = await repo.createTrip(
      name: 'Alpha Ride',
      origin: 'Pune',
      destination: 'A',
      hostUid: 'mock-uid',
    );
    final bravo = await repo.createTrip(
      name: 'Bravo Ride',
      origin: 'Pune',
      destination: 'B',
      hostUid: 'mock-uid',
    );
    final c = await pumpSaved(
      t,
      repo: repo,
      savedIds: [alpha.id, bravo.id],
    );

    await t.tap(find.bySemanticsLabel('Remove saved trip Bravo Ride'));
    await t.pumpAndSettle();

    expect(find.text('Bravo Ride'), findsNothing);
    expect(find.text('Alpha Ride'), findsOneWidget);
    expect(c.read(savedTripIdsProvider), [alpha.id]);

    // Fresh container reload proves the removal persisted.
    final c2 = ProviderContainer();
    addTearDown(c2.dispose);
    final ref = await _widgetRef(t, c2);
    await loadSavedTripIds(ref);
    expect(c2.read(savedTripIdsProvider), [alpha.id]);
  });

  testWidgets('open action selects the saved trip', (t) async {
    final repo = MockTripDataSource(joinCodeGenerator: () => 'TRIP-AA11');
    final alpha = await repo.createTrip(
      name: 'Alpha Ride',
      origin: 'Pune',
      destination: 'A',
      hostUid: 'mock-uid',
    );
    final c = await pumpSaved(t, repo: repo, savedIds: [alpha.id]);

    await t.tap(find.bySemanticsLabel('Open saved trip Alpha Ride'));
    await t.pumpAndSettle();

    expect(c.read(selectedTripIdProvider), alpha.id);
  });

  testWidgets('empty saved list shows an empty state', (t) async {
    await pumpSaved(t, repo: MockTripDataSource(), savedIds: const []);
    expect(find.textContaining('No saved trips yet'), findsOneWidget);
  });

  testWidgets('saved id without a loaded trip still allows remove', (t) async {
    await pumpSaved(t, repo: MockTripDataSource(), savedIds: const ['ghost']);
    expect(find.text('Unavailable trip'), findsOneWidget);
    await t.tap(find.bySemanticsLabel('Remove saved trip ghost'));
    await t.pumpAndSettle();
    expect(find.text('Unavailable trip'), findsNothing);
  });

  testWidgets('share card renders the code, navora://join deep link and a QR '
      'payload equal to the code', (t) async {
    final trip = _shareTrip();
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(child: TripShareCard(trip: trip)),
        ),
      ),
    );
    await t.pump();

    expect(find.text('TRIP-7K2Q'), findsWidgets);
    expect(find.text('navora://join/TRIP-7K2Q'), findsOneWidget);
    expect(
      t.widget<TripShareCard>(find.byType(TripShareCard)).qrPayload,
      'TRIP-7K2Q',
    );
    expect(find.byType(QrImageView), findsOneWidget);
    expect(
      find.bySemanticsLabel('QR code for join code TRIP-7K2Q'),
      findsOneWidget,
    );
    expect(find.bySemanticsLabel('Share trip invite'), findsOneWidget);
    expect(shareTextFor(trip), contains('navora://join/TRIP-7K2Q'));
  });
}
