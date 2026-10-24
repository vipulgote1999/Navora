import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navora/features/home/providers/map_ui_providers.dart';
import 'package:navora/features/trips/data/mock_trip_datasource.dart';
import 'package:navora/features/trips/providers/trip_providers.dart';
import 'package:navora/features/trips/ui/create_trip_screen.dart';
import 'package:navora/shared/models/live_position.dart';
import 'package:navora/shared/models/member.dart';
import 'package:navora/shared/models/trip.dart';
import 'package:navora/shared/repositories/trip_repository.dart';

/// Host page mirroring the drawer wiring: pushes [CreateTripScreen], then
/// selects the popped trip id (the screen's documented result).
class _CreateFlowHost extends ConsumerWidget {
  const _CreateFlowHost();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selected = ref.watch(selectedTripIdProvider);
    return Scaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextButton(
              onPressed: () async {
                final id = await Navigator.of(context).push<String>(
                  MaterialPageRoute<String>(
                    builder: (_) => const CreateTripScreen(),
                  ),
                );
                if (id == null || !context.mounted) return;
                ref.read(selectedTripIdProvider.notifier).state = id;
              },
              child: const Text('Open create trip'),
            ),
            Text(selected == null ? 'selected: none' : 'selected: $selected'),
          ],
        ),
      ),
    );
  }
}

/// Repository whose first create fails (offline), second succeeds.
class _FlakyCreateRepository implements TripRepository {
  final MockTripDataSource _inner = MockTripDataSource();
  int createCalls = 0;

  @override
  Future<Trip> createTrip({
    required String name,
    required String origin,
    required String destination,
    required String hostUid,
    int maxParticipants = 5,
  }) {
    createCalls++;
    if (createCalls == 1) {
      return Future<Trip>.error(StateError('network down'));
    }
    return _inner.createTrip(
      name: name,
      origin: origin,
      destination: destination,
      hostUid: hostUid,
      maxParticipants: maxParticipants,
    );
  }

  @override
  Future<Trip?> findTripByCode(String code) => _inner.findTripByCode(code);

  @override
  Future<Trip> joinTrip(String code, {required String uid}) =>
      _inner.joinTrip(code, uid: uid);

  @override
  Future<void> leaveTrip(String tripId, {required String uid}) =>
      _inner.leaveTrip(tripId, uid: uid);

  @override
  Stream<List<LivePosition>> watchLive(String tripId) =>
      _inner.watchLive(tripId);

  @override
  Stream<Trip?> watchTrip(String tripId) => _inner.watchTrip(tripId);
}

void main() {
  Future<ProviderContainer> pumpFlow(
    WidgetTester t, {
    TripRepository? repository,
  }) async {
    final container = ProviderContainer(
      overrides: [
        if (repository != null)
          tripRepositoryProvider.overrideWithValue(repository),
      ],
    );
    addTearDown(container.dispose);
    await t.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: _CreateFlowHost()),
      ),
    );
    return container;
  }

  Future<void> openForm(WidgetTester t) async {
    await t.tap(find.text('Open create trip'));
    await t.pumpAndSettle();
    expect(find.byType(CreateTripScreen), findsOneWidget);
  }

  Future<void> fill(
    WidgetTester t, {
    String name = 'Pune Ride',
    String destination = 'Lonavala',
  }) async {
    if (name.isNotEmpty) {
      await t.enterText(find.byKey(const Key('create-trip-name')), name);
    }
    if (destination.isNotEmpty) {
      await t.enterText(
        find.byKey(const Key('create-trip-destination')),
        destination,
      );
    }
  }

  testWidgets('submitting name + destination creates the trip and navigates '
      'to it', (t) async {
    final c = await pumpFlow(t);
    await openForm(t);
    await fill(t);
    await t.tap(find.byKey(const Key('create-trip-submit')));
    await t.pumpAndSettle();

    final repo = c.read(tripRepositoryProvider) as MockTripDataSource;
    expect(repo.trips, hasLength(1));
    final trip = repo.trips.values.single;
    expect(trip.name, 'Pune Ride');
    expect(trip.destination, 'Lonavala');
    expect(trip.origin, isNotEmpty);

    expect(find.byType(CreateTripScreen), findsNothing);
    expect(c.read(selectedTripIdProvider), trip.id);
    expect(find.text('selected: ${trip.id}'), findsOneWidget);
  });

  testWidgets('empty name is rejected with a validation message and no '
      'repository call', (t) async {
    final c = await pumpFlow(t);
    await openForm(t);
    await fill(t, name: '', destination: 'Lonavala');
    await t.tap(find.byKey(const Key('create-trip-submit')));
    await t.pumpAndSettle();

    expect(find.text('Enter a trip name'), findsOneWidget);
    expect(find.byType(CreateTripScreen), findsOneWidget);
    expect((c.read(tripRepositoryProvider) as MockTripDataSource).trips,
        isEmpty);
  });

  testWidgets('capacity defaults to 5 and the creator appears as host member',
      (t) async {
    final c = await pumpFlow(t);
    await openForm(t);
    expect(
      t
          .widget<DropdownButtonFormField<int>>(
            find.byKey(const Key('create-trip-capacity')),
          )
          .initialValue,
      5,
    );
    await fill(t);
    await t.tap(find.byKey(const Key('create-trip-submit')));
    await t.pumpAndSettle();

    final repo = c.read(tripRepositoryProvider) as MockTripDataSource;
    final trip = repo.trips.values.single;
    expect(trip.maxParticipants, 5);
    final host =
        repo.membersFor(trip.id).singleWhere((m) => m.uid == 'mock-uid');
    expect(host.role, MemberRole.host);
  });

  testWidgets('repository failure surfaces an inline retry, never an '
      'unhandled exception', (t) async {
    final repo = _FlakyCreateRepository();
    final c = await pumpFlow(t, repository: repo);
    await openForm(t);
    await fill(t);
    await t.tap(find.byKey(const Key('create-trip-submit')));
    await t.pumpAndSettle();

    expect(t.takeException(), isNull);
    expect(find.textContaining("Couldn't create"), findsOneWidget);
    expect(repo.createCalls, 1);
    expect(find.byType(CreateTripScreen), findsOneWidget);

    await t.tap(find.text('Try again'));
    await t.pumpAndSettle();

    expect(repo.createCalls, 2);
    expect(find.byType(CreateTripScreen), findsNothing);
    expect(c.read(selectedTripIdProvider), isNotNull);
  });
}
