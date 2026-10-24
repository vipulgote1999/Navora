import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:navora/features/home/providers/map_ui_providers.dart';
import 'package:navora/features/tracks/providers/track_providers.dart';
import 'package:navora/features/tracks/ui/tracks_screen.dart'
    show formatTrackDistance, formatTrackDuration;

/// 48 dp map control that starts/stops track recording.
///
/// The recording itself is driven by [TrackRecorder] from the EXISTING
/// position pipeline (MapShell feeds throttled fixes); this chip never opens a
/// second geolocator listener (audit §6.13). Stop persists through
/// [finishTrackRecording] (empty guard included) and keeps the recorded line
/// visible via [trackOverlayProvider]. Stopping also happens independently of
/// navigation — the recorder is never tied to the guidance exit choke point
/// (audit §6.9).
class TrackRecordChip extends ConsumerWidget {
  const TrackRecordChip({super.key});

  Future<void> _toggle(BuildContext context, WidgetRef ref) async {
    final recorder = ref.read(trackRecorderProvider);
    final messenger = ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar();
    if (recorder.isRecording) {
      final points = [for (final point in recorder.points) point.latLng];
      final track = await finishTrackRecording(ref);
      if (track == null) {
        messenger.showSnackBar(
          const SnackBar(content: Text('Too short — track discarded')),
        );
        return;
      }
      ref.read(trackOverlayProvider.notifier).state = points;
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            'Track saved · ${formatTrackDistance(track.stats.distanceM)} · '
            '${formatTrackDuration(track.stats.durationS)}',
          ),
        ),
      );
      return;
    }
    recorder.start(tripId: ref.read(selectedTripIdProvider));
    messenger.showSnackBar(
      const SnackBar(content: Text('Recording track — stop to save')),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final recorder = ref.read(trackRecorderProvider);
    return ListenableBuilder(
      listenable: recorder,
      builder: (context, _) {
        final recording = recorder.isRecording;
        return Semantics(
          label: recording ? 'Stop track recording' : 'Start track recording',
          toggled: recording,
          button: true,
          container: true,
          excludeSemantics: true,
          onTap: () => _toggle(context, ref),
          child: FloatingActionButton.small(
            heroTag: 'track-record',
            tooltip: recording ? 'Stop track recording' : 'Start track recording',
            backgroundColor: recording ? Colors.red.shade600 : Colors.white,
            foregroundColor: recording ? Colors.white : const Color(0xFF5F6368),
            elevation: 2,
            onPressed: () => _toggle(context, ref),
            child: Icon(
              recording ? Icons.stop : Icons.fiber_manual_record,
            ),
          ),
        );
      },
    );
  }
}
