import 'package:flutter_test/flutter_test.dart';
import 'package:navora/features/trips/data/mock_trip_datasource.dart';
import 'package:navora/shared/models/member.dart';

void main() {
  group('MockTripDataSource.findTripByCode', () {
    test('returns the trip for a known code, case-insensitively', () async {
      final ds = MockTripDataSource(joinCodeGenerator: () => 'TRIP-AB12');
      final trip = await ds.createTrip(
        name: 'Konkan Run',
        origin: 'Pune',
        destination: 'Lonavala',
        hostUid: 'host-uid',
      );

      expect((await ds.findTripByCode('TRIP-AB12'))?.id, trip.id);
      expect((await ds.findTripByCode('trip-ab12'))?.id, trip.id);
      expect((await ds.findTripByCode('  Trip-Ab12  '))?.id, trip.id);
    });

    test('returns null for an unknown well-formed code', () async {
      final ds = MockTripDataSource();
      expect(await ds.findTripByCode('TRIP-QQ99'), isNull);
    });

    test('returns null for a malformed code instead of throwing', () async {
      final ds = MockTripDataSource();
      expect(await ds.findTripByCode('BAD'), isNull);
      expect(await ds.findTripByCode(''), isNull);
    });
  });

  group('MockTripDataSource.leaveTrip', () {
    test('removes the member and keeps the trip', () async {
      final ds = MockTripDataSource(joinCodeGenerator: () => 'TRIP-AB12');
      final trip = await ds.createTrip(
        name: 'Konkan Run',
        origin: 'Pune',
        destination: 'Lonavala',
        hostUid: 'host-uid',
      );
      await ds.joinTrip('TRIP-AB12', uid: 'rider-2');

      await ds.leaveTrip(trip.id, uid: 'rider-2');

      expect(ds.membersFor(trip.id).map((m) => m.uid), ['host-uid']);
      expect(ds.trips[trip.id]?.id, trip.id);
    });

    test('host leaving transfers the host role to the next member', () async {
      final ds = MockTripDataSource(joinCodeGenerator: () => 'TRIP-AB12');
      final trip = await ds.createTrip(
        name: 'Konkan Run',
        origin: 'Pune',
        destination: 'Lonavala',
        hostUid: 'host-uid',
      );
      await ds.joinTrip('TRIP-AB12', uid: 'rider-2');

      await ds.leaveTrip(trip.id, uid: 'host-uid');

      final remaining = ds.membersFor(trip.id);
      expect(remaining, hasLength(1));
      expect(remaining.single.uid, 'rider-2');
      expect(remaining.single.role, MemberRole.host);
      expect(ds.trips[trip.id]?.hostUid, 'rider-2');
    });

    test('leaving twice is a no-op and leaving an unknown trip throws',
        () async {
      final ds = MockTripDataSource(joinCodeGenerator: () => 'TRIP-AB12');
      final trip = await ds.createTrip(
        name: 'Konkan Run',
        origin: 'Pune',
        destination: 'Lonavala',
        hostUid: 'host-uid',
      );
      await ds.leaveTrip(trip.id, uid: 'host-uid');
      await ds.leaveTrip(trip.id, uid: 'host-uid');
      expect(ds.membersFor(trip.id), isEmpty);

      expect(
        () => ds.leaveTrip('trip_unknown', uid: 'host-uid'),
        throwsStateError,
      );
    });
  });
}
