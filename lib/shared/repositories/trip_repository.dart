import 'package:navora/shared/models/live_position.dart';
import 'package:navora/shared/models/trip.dart';

/// Trip data operations. Real Firestore + mock datasources implement this.
abstract class TripRepository {
  Future<Trip> createTrip({
    required String name,
    required String origin,
    required String destination,
    required String hostUid,
    int maxParticipants = 5,
  });

  Future<Trip> joinTrip(String code, {required String uid});

  /// Removes [uid] from [tripId]. The trip itself is kept (host role is
  /// transferred when the host leaves and other members remain). Idempotent:
  /// leaving a trip you are not in is a no-op. Unknown trips throw.
  Future<void> leaveTrip(String tripId, {required String uid});

  /// Looks up the trip for a join [code] (case-insensitive, surrounding
  /// whitespace tolerated) for the join preview. Returns null when no trip
  /// matches — including malformed codes — so callers can show a not-found
  /// state instead of handling a throw.
  Future<Trip?> findTripByCode(String code);

  Stream<Trip?> watchTrip(String tripId);

  Stream<List<LivePosition>> watchLive(String tripId);
}
