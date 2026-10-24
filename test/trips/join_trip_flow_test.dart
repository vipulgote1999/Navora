import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navora/features/home/providers/map_ui_providers.dart';
import 'package:navora/features/trips/data/mock_trip_datasource.dart';
import 'package:navora/features/trips/providers/trip_providers.dart';
import 'package:navora/features/trips/ui/join_trip_screen.dart';
import 'package:navora/shared/models/live_position.dart';
import 'package:navora/shared/models/trip.dart';
import 'package:navora/shared/repositories/trip_repository.dart';

/// Host page mirroring the drawer wiring: pushes [JoinTripScreen], then
/// selects the popped trip id. Also proves the joined trip reaches
/// [watchTripsProvider].
class _JoinFlowHost extends ConsumerWidget {
  const _JoinFlowHost();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selected = ref.watch(selectedTripIdProvider);
    final trips = ref.watch(watchTripsProvider).value;
    return Scaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextButton(
              onPressed: () async {
                final id = await Navigator.of(context).push<String>(
                  MaterialPageRoute<String>(
                    builder: (_) => const JoinTripScreen(),
                  ),
                );
                if (id == null || !context.mounted) return;
                ref.read(selectedTripIdProvider.notifier).state = id;
              },
              child: const Text('Open join trip'),
            ),
            Text(selected == null ? 'selected: none' : 'selected: $selected'),
            Text('trips:${trips?.length ?? -1}'),
          ],
        ),
      ),
    );
  }
}

/// Fake repository recording lookups/joins. [found] backs findTripByCode and
/// joinTrip; [joinError] lets a test force a repository failure.
class _FakeTripRepository implements TripRepository {
  Trip? found;
  Object? joinError;
  final List<String> findCalls = <String>[];
  final List<String> joinCalls = <String>[];

  @override
  Future<Trip?> findTripByCode(String code) async {
    findCalls.add(code);
    return found;
  }

  @override
  Future<Trip> joinTrip(String code, {required String uid}) async {
    joinCalls.add(code);
    final err = joinError;
    if (err != null) throw err;
    final trip = found;
    if (trip == null) throw StateError('No trip found for join code $code.');
    return trip;
  }

  @override
  Future<Trip> createTrip({
    required String name,
    required String origin,
    required String destination,
    required String hostUid,
    int maxParticipants = 5,
  }) async {
    throw UnimplementedError();
  }

  @override
  Future<void> leaveTrip(String tripId, {required String uid}) async {}

  @override
  Stream<Trip?> watchTrip(String tripId) => const Stream<Trip?>.empty();

  @override
  Stream<List<LivePosition>> watchLive(String tripId) =>
      const Stream<List<LivePosition>>.empty();
}

void main() {
  Future<ProviderContainer> pumpFlow(
    WidgetTester t, {
    required TripRepository repository,
  }) async {
    final container = ProviderContainer(
      overrides: [tripRepositoryProvider.overrideWithValue(repository)],
    );
    addTearDown(container.dispose);
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: _JoinFlowHost()),
      ),
    );
    return container;
  }

  Future<void> openJoin(WidgetTester t) async {
    await t.tap(find.text('Open join trip'));
    await t.pumpAndSettle();
    expect(find.byType(JoinTripScreen), findsOneWidget);
  }

  Future<void> submitCode(WidgetTester t, String code) async {
    await t.enterText(find.byKey(const Key('join-trip-code')), code);
    await t.tap(find.byKey(const Key('join-trip-find')));
    await t.pumpAndSettle();
  }

  testWidgets('invalid code TRIP-123 shows the format error without calling '
      'the repository', (t) async {
    final fake = _FakeTripRepository();
    await pumpFlow(t, repository: fake);
    await openJoin(t);
    await submitCode(t, 'TRIP-123');

    expect(find.textContaining('Invalid code'), findsOneWidget);
    expect(fake.findCalls, isEmpty);
    expect(fake.joinCalls, isEmpty);
  });

  testWidgets('unknown code shows a not-found state and is normalised to '
      'uppercase', (t) async {
    final fake = _FakeTripRepository();
    await pumpFlow(t, repository: fake);
    await openJoin(t);
    await submitCode(t, 'trip-QQ99');

    expect(find.textContaining('No trip found'), findsOneWidget);
    expect(fake.findCalls, ['TRIP-QQ99']);
    expect(fake.joinCalls, isEmpty);
  });

  testWidgets('full trip shows the capacity error and disables joining',
      (t) async {
    final repo = MockTripDataSource(joinCodeGenerator: () => 'TRIP-AB12');
    final trip = await repo.createTrip(
      name: 'Konkan Run',
      origin: 'Pune',
      destination: 'Lonavala',
      hostUid: 'host-uid',
      maxParticipants: 2,
    );
    await repo.joinTrip('TRIP-AB12', uid: 'rider-2');

    await pumpFlow(t, repository: repo);
    await openJoin(t);
    await submitCode(t, 'TRIP-AB12');

    expect(find.textContaining('Trip is full'), findsOneWidget);
    expect(
      t.widget<FilledButton>(find.byKey(const Key('join-trip-join'))).onPressed,
      isNull,
    );
    expect(repo.membersFor(trip.id), hasLength(2));
  });

  testWidgets('valid code shows the join preview, then joins and lands in '
      'watchTrips', (t) async {
    final repo = MockTripDataSource(joinCodeGenerator: () => 'TRIP-AB12');
    final trip = await repo.createTrip(
      name: 'Konkan Run',
      origin: 'Pune',
      destination: 'Lonavala',
      hostUid: 'host-uid',
    );
    final c = await pumpFlow(t, repository: repo);
    await openJoin(t);
    await submitCode(t, 'trip-ab12');

    // Join preview: host, destination, capacity — before joining.
    expect(find.textContaining('Konkan Run'), findsOneWidget);
    expect(find.textContaining('host-uid'), findsOneWidget);
    expect(find.textContaining('Lonavala'), findsWidgets);
    expect(find.textContaining('1 of 5'), findsOneWidget);
    expect(find.byKey(const Key('join-trip-join')), findsOneWidget);
    expect(repo.membersFor(trip.id), hasLength(1));

    await t.tap(find.byKey(const Key('join-trip-join')));
    await t.pumpAndSettle();

    expect(find.byType(JoinTripScreen), findsNothing);
    expect(repo.membersFor(trip.id).map((m) => m.uid), contains('mock-uid'));
    expect(c.read(selectedTripIdProvider), trip.id);
    expect(find.text('trips:1'), findsOneWidget);
  });

  testWidgets('join repository failure shows an inline error, never an '
      'unhandled exception', (t) async {
    final fake = _FakeTripRepository()
      ..found = Trip(
        id: 't1',
        name: 'Konkan Run',
        origin: 'Pune',
        destination: 'Lonavala',
        status: TripStatus.planning,
        hostUid: 'host-uid',
        joinCode: 'TRIP-AB12',
        maxParticipants: 5,
      )
      ..joinError = StateError('network down');

    await pumpFlow(t, repository: fake);
    await openJoin(t);
    await submitCode(t, 'TRIP-AB12');
    await t.tap(find.byKey(const Key('join-trip-join')));
    await t.pumpAndSettle();

    expect(t.takeException(), isNull);
    expect(find.textContaining("Couldn't join"), findsOneWidget);
    expect(find.byType(JoinTripScreen), findsOneWidget);
    expect(fake.joinCalls, ['TRIP-AB12']);
  });
}
