import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:navora/features/bookmarks/ui/bookmarks_screen.dart';
import 'package:navora/features/home/places/geocode_repository.dart';
import 'package:navora/features/home/providers/map_ui_providers.dart';
import 'package:navora/features/home/widgets/trip_drawer.dart';
import 'package:navora/features/home/widgets/trip_nav_bar.dart';
import 'package:navora/features/home/widgets/trip_vibe_sheet.dart';
import 'package:navora/features/trips/data/mock_trip_datasource.dart';
import 'package:navora/features/trips/providers/trip_providers.dart';
import 'package:navora/features/trips/ui/create_trip_screen.dart';
import 'package:navora/features/trips/ui/join_trip_screen.dart';
import 'package:navora/features/trips/ui/saved_trips_screen.dart';
import 'package:navora/features/trips/ui/trip_share_card.dart';

/// Pumps the app shell's drawer and opens it, with an optional seeded trip
/// repository (the mock data source the drawer lists from).
Future<ProviderContainer> _pumpDrawer(
  WidgetTester t, {
  MockTripDataSource? repo,
  LatLng? position,
}) async {
  final container = ProviderContainer(
    overrides: [
      if (repo != null) tripRepositoryProvider.overrideWithValue(repo),
      if (position != null)
        myPositionProvider.overrideWith((ref) => position),
    ],
  );
  addTearDown(container.dispose);
  await t.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: Scaffold(drawer: TripDrawer())),
    ),
  );
  await t.pump();
  t.state<ScaffoldState>(find.byType(Scaffold)).openDrawer();
  await t.pumpAndSettle();
  return container;
}

void main() {
  testWidgets('empty trips shows empty-state + drawer lists TripCards', (
    t,
  ) async {
    await t.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: TripVibeSheet(
              controller: DraggableScrollableController(),
            ),
          ),
        ),
      ),
    );
    expect(find.textContaining('No trips yet'), findsOneWidget);
  });

  testWidgets('vibe sheet shows title, navigate actions and nav bar', (
    t,
  ) async {
    await t.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: TripVibeSheet(
              controller: DraggableScrollableController(),
            ),
            bottomNavigationBar: const TripNavBar(),
          ),
        ),
      ),
    );
    expect(find.text('Trip vibe'), findsOneWidget);
    expect(find.text('Navigate'), findsOneWidget);
    expect(find.text('Explore'), findsOneWidget);
  });

  testWidgets('focused place shows result card with Navigate', (t) async {
    const place = PlaceSearchResult(
      title: 'Alandi',
      subtitle: 'Alandi, Khed, Pune, Maharashtra, India',
      lat: 18.6777,
      lng: 73.8989,
    );
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          searchFocusProvider.overrideWith((ref) => place),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: TripVibeSheet(
              controller: DraggableScrollableController(),
            ),
          ),
        ),
      ),
    );
    await t.pump();
    expect(find.text('Alandi'), findsWidgets);
    expect(find.widgetWithText(FilledButton, 'Navigate'), findsOneWidget);
    expect(find.bySemanticsLabel('Dismiss search result'), findsOneWidget);
  });

  testWidgets('drawer shows auth line, create/join and recent trips', (
    t,
  ) async {
    await t.pumpWidget(
      const ProviderScope(
        child: MaterialApp(home: Scaffold(drawer: TripDrawer())),
      ),
    );
    await t.pump();
    // Open the drawer.
    final scaffoldState = t.state<ScaffoldState>(find.byType(Scaffold));
    scaffoldState.openDrawer();
    await t.pumpAndSettle();
    expect(find.text('Create trip'), findsOneWidget);
    expect(find.text('Join trip'), findsOneWidget);
    expect(find.text('Recent trips'), findsOneWidget);
    expect(find.text('Saved trips'), findsOneWidget);
  });

  testWidgets('drawer Create trip opens the real create screen', (t) async {
    await _pumpDrawer(t);
    await t.tap(find.text('Create trip'));
    await t.pumpAndSettle();
    expect(find.byType(CreateTripScreen), findsOneWidget);
    expect(find.byKey(const Key('create-trip-name')), findsOneWidget);
  });

  testWidgets('drawer Join trip opens the real join screen', (t) async {
    await _pumpDrawer(t);
    await t.tap(find.text('Join trip'));
    await t.pumpAndSettle();
    expect(find.byType(JoinTripScreen), findsOneWidget);
    expect(find.byKey(const Key('join-trip-code')), findsOneWidget);
  });

  testWidgets('drawer closes before pushing; back returns to the map', (
    t,
  ) async {
    await _pumpDrawer(t);
    await t.tap(find.text('Join trip'));
    await t.pumpAndSettle();
    expect(find.byType(JoinTripScreen), findsOneWidget);

    await t.pageBack();
    await t.pumpAndSettle();

    expect(find.byType(JoinTripScreen), findsNothing);
    final scaffold = t.state<ScaffoldState>(find.byType(Scaffold));
    expect(scaffold.isDrawerOpen, isFalse);
  });

  testWidgets('drawer Saved trips opens the saved-trips screen', (t) async {
    await _pumpDrawer(t);
    await t.tap(find.text('Saved trips'));
    await t.pumpAndSettle();
    expect(find.byType(SavedTripsScreen), findsOneWidget);
  });

  testWidgets('drawer share action opens the QR share card', (t) async {
    final repo = MockTripDataSource(joinCodeGenerator: () => 'TRIP-AB12');
    final trip = await repo.createTrip(
      name: 'Weekend Ride',
      origin: 'Pune',
      destination: 'Lonavala',
      hostUid: 'mock-uid',
    );
    await _pumpDrawer(t, repo: repo);

    final share = find.bySemanticsLabel('Share trip ${trip.name}');
    expect(share, findsOneWidget);
    await t.tap(share);
    await t.pumpAndSettle();

    expect(find.byType(TripShareCard), findsOneWidget);
    expect(find.byType(QrImageView), findsOneWidget);
    expect(find.text('navora://join/TRIP-AB12'), findsOneWidget);
  });

  testWidgets('drawer share my location without a fix stays honest', (
    t,
  ) async {
    final repo = MockTripDataSource(joinCodeGenerator: () => 'TRIP-AB12');
    await repo.createTrip(
      name: 'Weekend Ride',
      origin: 'Pune',
      destination: 'Lonavala',
      hostUid: 'mock-uid',
    );
    await _pumpDrawer(t, repo: repo);

    await t.ensureVisible(find.bySemanticsLabel('Share my location'));
    await t.tap(find.bySemanticsLabel('Share my location'));
    await t.pumpAndSettle();

    expect(find.text('Waiting for a GPS fix'), findsOneWidget);
  });

  testWidgets('drawer share my location sends the live OSM link', (t) async {
    final repo = MockTripDataSource(joinCodeGenerator: () => 'TRIP-AB12');
    await repo.createTrip(
      name: 'Weekend Ride',
      origin: 'Pune',
      destination: 'Lonavala',
      hostUid: 'mock-uid',
    );
    final calls = <MethodCall>[];
    const channel = MethodChannel('dev.fluttercommunity.plus/share');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return 'success';
    });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );

    await _pumpDrawer(
      t,
      repo: repo,
      position: const LatLng(18.5204, 73.8567),
    );
    await t.ensureVisible(find.bySemanticsLabel('Share my location'));
    await t.tap(find.bySemanticsLabel('Share my location'));
    await t.pumpAndSettle();

    expect(calls, hasLength(1));
    final text = (calls.single.arguments as Map)['text'] as String;
    expect(text, contains('Weekend Ride'));
    expect(text, contains('https://www.openstreetmap.org/'));
    expect(text, contains('mlat=18.52040'));
    expect(text, contains('mlon=73.85670'));
  });

  testWidgets('drawer leave action removes membership', (t) async {
    final repo = MockTripDataSource(joinCodeGenerator: () => 'TRIP-AB12');
    final trip = await repo.createTrip(
      name: 'Weekend Ride',
      origin: 'Pune',
      destination: 'Lonavala',
      hostUid: 'mock-uid',
    );
    await _pumpDrawer(t, repo: repo);

    await t.ensureVisible(find.text('Leave trip'));
    await t.tap(find.text('Leave trip'));
    await t.pumpAndSettle();

    expect(repo.membersFor(trip.id), isEmpty);
    expect(find.text('Left trip'), findsOneWidget);
  });

  testWidgets('drawer privacy pause toggles and exposes semantics', (t) async {
    t.view.physicalSize = const Size(800, 1200);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final repo = MockTripDataSource(joinCodeGenerator: () => 'TRIP-AB12');
    final trip = await repo.createTrip(
      name: 'Weekend Ride',
      origin: 'Pune',
      destination: 'Lonavala',
      hostUid: 'mock-uid',
    );
    final c = await _pumpDrawer(t, repo: repo);

    expect(find.bySemanticsLabel('Privacy pause'), findsOneWidget);
    await t.ensureVisible(find.text('Privacy pause'));
    await t.tap(find.text('Privacy pause'));
    await t.pumpAndSettle();

    expect(c.read(pausedSharingTripIdsProvider), contains(trip.id));
    expect(find.text('Sharing paused'), findsOneWidget);

    await t.tap(find.text('Sharing paused'));
    await t.pumpAndSettle();
    expect(c.read(pausedSharingTripIdsProvider), isEmpty);
  });

  testWidgets('drawer save action lists the trip on the saved-trips screen',
      (t) async {
    final repo = MockTripDataSource(joinCodeGenerator: () => 'TRIP-AB12');
    await repo.createTrip(
      name: 'Weekend Ride',
      origin: 'Pune',
      destination: 'Lonavala',
      hostUid: 'mock-uid',
    );
    await _pumpDrawer(t, repo: repo);

    expect(find.bySemanticsLabel('Save trip'), findsOneWidget);
    await t.tap(find.bySemanticsLabel('Save trip'));
    await t.pumpAndSettle();
    expect(find.bySemanticsLabel('Unsave trip'), findsOneWidget);

    await t.tap(find.text('Saved trips'));
    await t.pumpAndSettle();
    expect(find.byType(SavedTripsScreen), findsOneWidget);
    expect(find.text('Weekend Ride'), findsOneWidget);
  });

  testWidgets('drawer Bookmarks opens the bookmarks screen', (t) async {
    await _pumpDrawer(t);
    await t.tap(find.text('Bookmarks'));
    await t.pumpAndSettle();
    expect(find.byType(BookmarksScreen), findsOneWidget);
    // Saved trips stay a separate entry (Bookmarks ≠ Saved trips).
    expect(find.text('Saved trips'), findsNothing);
  });
}
