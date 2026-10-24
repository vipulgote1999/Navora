import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:navora/features/home/providers/map_ui_providers.dart';
import 'package:navora/features/tracks/data/gpx_codec.dart';
import 'package:navora/features/tracks/data/track_models.dart';
import 'package:navora/features/tracks/providers/track_providers.dart';

/// Tracks screen (W2-1): recorded/imported tracks with stats, GPX export and
/// import, delete, and "show on map" through [trackOverlayProvider].
class TracksScreen extends ConsumerStatefulWidget {
  const TracksScreen({super.key});

  @override
  ConsumerState<TracksScreen> createState() => _TracksScreenState();
}

class _TracksScreenState extends ConsumerState<TracksScreen> {
  String? _importError;
  bool _importing = false;

  Future<void> _startRecording() async {
    final recorder = ref.read(trackRecorderProvider);
    recorder.start(tripId: ref.read(selectedTripIdProvider));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Recording track')),
    );
  }

  Future<void> _import() async {
    if (_importing) return;
    setState(() {
      _importing = true;
      _importError = null;
    });
    try {
      final picked = await ref.read(trackImportPickerProvider)();
      if (picked == null) {
        if (mounted) setState(() => _importing = false);
        return; // cancelled: not an error
      }
      final points = decodeGpx(picked.contents);
      final track = Track.fromPoints(
        id: 'import_${DateTime.now().microsecondsSinceEpoch}',
        name: _fileBaseName(picked.name),
        points: [
          for (final point in points)
            TrackPoint(
              lat: point.lat,
              lng: point.lng,
              elevationM: point.elevationM,
              time: point.time,
            ),
        ],
      );
      await ref.read(trackStoreProvider).add(track);
      ref.invalidate(tracksProvider);
      if (!mounted) return;
      setState(() => _importing = false);
    } on GpxFormatException {
      if (!mounted) return;
      setState(() {
        _importing = false;
        _importError = "Couldn't import that file — it isn't a valid GPX "
            'track.';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _importing = false;
        _importError = "Couldn't import that file.";
      });
    }
  }

  Future<void> _delete(Track track) async {
    await ref.read(trackStoreProvider).delete(track.id);
    ref.invalidate(tracksProvider);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Track deleted')),
    );
  }

  Future<void> _share(Track track) async {
    final gpx = await ref.read(trackStoreProvider).exportGpx(track.id);
    if (gpx == null) return;
    await ref.read(trackShareProvider)(
      '${_fileBaseName(track.name)}.gpx',
      gpx,
    );
  }

  void _showOnMap(Track track) {
    ref.read(trackOverlayProvider.notifier).state = [
      for (final point in track.points) point.latLng,
    ];
    Navigator.of(context).maybePop();
  }

  static String _fileBaseName(String name) {
    final base = name.split(RegExp(r'[/\\]')).last;
    final dot = base.lastIndexOf('.');
    return (dot > 0 ? base.substring(0, dot) : base).trim();
  }

  @override
  Widget build(BuildContext context) {
    final tracksAsync = ref.watch(tracksProvider);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Tracks'),
        actions: [
          Semantics(
            label: 'Import GPX track',
            button: true,
            child: IconButton(
              icon: const Icon(Icons.file_upload_outlined),
              tooltip: 'Import GPX track',
              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
              onPressed: _importing ? null : _import,
            ),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: tracksAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (_, _) => _LoadFailed(
          onRetry: () => ref.invalidate(tracksProvider),
        ),
        data: (tracks) => ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          children: [
            if (_importError != null) ...[
              Semantics(
                liveRegion: true,
                label: _importError,
                child: ExcludeSemantics(
                  child: Text(
                    _importError!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
            ],
            if (tracks.isEmpty)
              _EmptyTracks(onRecord: _startRecording)
            else ...[
              for (final track in tracks.reversed)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: _TrackRow(
                    track: track,
                    onShare: () => _share(track),
                    onDelete: () => _delete(track),
                    onShowOnMap: () => _showOnMap(track),
                  ),
                ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(48, 48),
                ),
                onPressed: _startRecording,
                icon: const Icon(Icons.fiber_manual_record),
                label: const Text('Record another track'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _EmptyTracks extends StatelessWidget {
  final VoidCallback onRecord;

  const _EmptyTracks({required this.onRecord});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 48),
      child: Column(
        children: [
          Icon(
            Icons.route_outlined,
            size: 48,
            color: Theme.of(context).colorScheme.outline,
          ),
          const SizedBox(height: 12),
          const Text('No tracks yet — record a drive to create one.'),
          const SizedBox(height: 16),
          Semantics(
            label: 'Start track recording',
            button: true,
            container: true,
            excludeSemantics: true,
            onTap: onRecord,
            child: FilledButton.icon(
              style: FilledButton.styleFrom(
                minimumSize: const Size(48, 48),
              ),
              onPressed: onRecord,
              icon: const Icon(Icons.fiber_manual_record),
              label: const Text('Record'),
            ),
          ),
        ],
      ),
    );
  }
}

class _LoadFailed extends StatelessWidget {
  final VoidCallback onRetry;

  const _LoadFailed({required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text("Couldn't load tracks"),
          const SizedBox(height: 8),
          OutlinedButton(
            style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
            onPressed: onRetry,
            child: const Text('Retry'),
          ),
        ],
      ),
    );
  }
}

class _TrackRow extends StatelessWidget {
  final Track track;
  final VoidCallback onShare;
  final VoidCallback onDelete;
  final VoidCallback onShowOnMap;

  const _TrackRow({
    required this.track,
    required this.onShare,
    required this.onDelete,
    required this.onShowOnMap,
  });

  @override
  Widget build(BuildContext context) {
    final date = formatTrackDate(track.startedAt);
    return Card(
      margin: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ListTile(
            title: Text(
              track.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${formatTrackDistance(track.stats.distanceM)} · '
                  '${formatTrackDuration(track.stats.durationS)} · $date',
                ),
                Text(
                  'Ascent ${formatTrackElevation(track.stats.ascentM)} · '
                  'Descent ${formatTrackElevation(track.stats.descentM)}',
                ),
              ],
            ),
            dense: true,
          ),
          Padding(
            padding: const EdgeInsets.only(left: 8, right: 16, bottom: 4),
            child: Row(
              children: [
                Semantics(
                  label: 'Show track ${track.name} on map',
                  button: true,
                  child: IconButton(
                    icon: const Icon(Icons.map_outlined),
                    tooltip: 'Show on map',
                    constraints:
                        const BoxConstraints(minWidth: 48, minHeight: 48),
                    onPressed: onShowOnMap,
                  ),
                ),
                Semantics(
                  label: 'Share track ${track.name}',
                  button: true,
                  child: IconButton(
                    icon: const Icon(Icons.share_outlined),
                    tooltip: 'Share GPX',
                    constraints:
                        const BoxConstraints(minWidth: 48, minHeight: 48),
                    onPressed: onShare,
                  ),
                ),
                const Spacer(),
                Semantics(
                  label: 'Delete track ${track.name}',
                  button: true,
                  child: IconButton(
                    icon: const Icon(Icons.delete_outline),
                    tooltip: 'Delete track',
                    constraints:
                        const BoxConstraints(minWidth: 48, minHeight: 48),
                    onPressed: onDelete,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// `1.2 km` — honest one-decimal length.
String formatTrackDistance(double distanceM) =>
    '${(distanceM / 1000).toStringAsFixed(1)} km';

/// `20 m`, or `—` when the track carries no elevation data (honest unknown,
/// never a fabricated 0).
String formatTrackElevation(double? meters) =>
    meters == null ? '—' : '${meters.round()} m';

/// `0:20` (minutes:seconds) — duration of the recorded segment.
String formatTrackDuration(int durationS) {
  final minutes = durationS ~/ 60;
  final seconds = (durationS % 60).toString().padLeft(2, '0');
  return '$minutes:$seconds';
}

/// `YYYY-MM-DD` local date for list rows.
String formatTrackDate(DateTime date) {
  final local = date.toLocal();
  String two(int value) => value.toString().padLeft(2, '0');
  return '${local.year}-${two(local.month)}-${two(local.day)}';
}
