import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';
import 'package:navora/features/home/providers/map_ui_providers.dart';
import 'package:navora/shared/models/trip.dart';

/// Deep link for a join code, shared and scanned as `navora://join/<CODE>`.
String joinDeepLinkFor(String code) => 'navora://join/$code';

/// Shareable trip invite (TRIP-008): join code, deep link, QR code and the
/// system-share action.
///
/// The QR payload is the join code itself (exactly what [JoinTripScreen]
/// expects typed), so any scanner hands the rider a code they can paste in.
class TripShareCard extends StatelessWidget {
  final Trip trip;

  const TripShareCard({super.key, required this.trip});

  /// Exact data encoded in the QR code: the join code.
  String get qrPayload => trip.joinCode;

  Future<void> _share() async {
    try {
      await Share.share(shareTextFor(trip));
    } catch (_) {
      // No share target (tests/desktop): stay on the screen, never crash.
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Invite riders', style: theme.textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(trip.name, style: theme.textTheme.titleLarge),
            const SizedBox(height: 12),
            Text(
              trip.joinCode,
              style: theme.textTheme.headlineMedium?.copyWith(
                fontWeight: FontWeight.w700,
                letterSpacing: 4,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              joinDeepLinkFor(trip.joinCode),
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            Center(
              child: Semantics(
                label: 'QR code for join code ${trip.joinCode}',
                image: true,
                container: true,
                child: Container(
                  color: Colors.white,
                  padding: const EdgeInsets.all(8),
                  child: QrImageView(
                    data: qrPayload,
                    size: 160,
                    backgroundColor: Colors.white,
                    semanticsLabel: '',
                    eyeStyle: const QrEyeStyle(
                      eyeShape: QrEyeShape.square,
                      color: Colors.black,
                    ),
                    dataModuleStyle: const QrDataModuleStyle(
                      dataModuleShape: QrDataModuleShape.square,
                      color: Colors.black,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: Semantics(
                label: 'Share trip invite',
                button: true,
                container: true,
                excludeSemantics: true,
                onTap: _share,
                child: FilledButton.icon(
                  key: const Key('trip-share-send'),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(48, 48),
                  ),
                  onPressed: _share,
                  icon: const Icon(Icons.share_outlined),
                  label: const Text('Share invite'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Opens [TripShareCard] in a modal sheet (trip drawer share action).
Future<void> showTripShareSheet(BuildContext context, Trip trip) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (context) => SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: TripShareCard(trip: trip),
      ),
    ),
  );
}
