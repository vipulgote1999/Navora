import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:navora/core/links/place_link.dart';
import 'package:navora/features/home/places/opening_hours.dart';
import 'package:navora/features/home/places/place_details.dart';
import 'package:navora/features/home/places/place_poi.dart';
import 'package:navora/features/home/places/place_selection.dart';
import 'package:navora/features/home/places/poi_icons.dart';
import 'package:navora/features/navigation/route_providers.dart';

/// Draggable host for [PlaceDetailsSheet] (one scrollable inside the sheet —
/// audit §6.5: no nested scrollables).
class PlaceDetailsSheetHost extends StatelessWidget {
  const PlaceDetailsSheetHost({super.key, required this.poi, this.now});

  final PlacePoi poi;

  /// Clock seam for deterministic opening-status tests.
  final DateTime Function()? now;

  @override
  Widget build(BuildContext context) {
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.55,
      minChildSize: 0.28,
      maxChildSize: 0.92,
      snap: true,
      builder: (context, scrollController) => PlaceDetailsSheet(
        poi: poi,
        scrollController: scrollController,
        now: now,
      ),
    );
  }
}

/// Organic Maps-style place page: whatever OSM knows + honest blanks.
///
/// Sections: identity header, address, opening hours (open/closed now +
/// weekly schedule), phone/website/social links, cuisine/wheelchair/wikipedia
/// rows, and a 48 dp action bar [Navigate][Save][Add to trip][Share].
/// Only OSM-supplied fields render — missing data shows nothing.
class PlaceDetailsSheet extends ConsumerWidget {
  const PlaceDetailsSheet({
    super.key,
    required this.poi,
    required this.scrollController,
    this.now,
  });

  final PlacePoi poi;
  final ScrollController scrollController;
  final DateTime Function()? now;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final detailsAsync = ref.watch(placeDetailsProvider(poi));
    final details = detailsAsync.value;
    final facts = _PlaceFacts(poi, details);
    final nowFn = now ?? DateTime.now;
    final status = facts.openingHours == null
        ? null
        : parseOpeningHours(facts.openingHours, now: nowFn());

    final detailRows = <Widget>[
      if (facts.openingHours != null && status != null)
        _OpeningHoursSection(
          status: status,
          now: nowFn(),
        ),
      if (facts.phone != null)
        _InfoRow(
          icon: Icons.call_outlined,
          label: 'Phone',
          value: facts.phone!,
          onTap: () => _open(_phoneUri(facts.phone!)),
        ),
      if (facts.website != null)
        _InfoRow(
          icon: Icons.language,
          label: 'Website',
          value: facts.website!,
          onTap: () => _open(_webUri(facts.website!)),
        ),
      if (facts.instagram != null)
        _InfoRow(
          icon: Icons.photo_camera_outlined,
          label: 'Instagram',
          value: facts.instagram!,
          onTap: () => _open(_webUri(_instagramUrl(facts.instagram!))),
        ),
      if (facts.facebook != null)
        _InfoRow(
          icon: Icons.thumb_up_outlined,
          label: 'Facebook',
          value: facts.facebook!,
          onTap: () => _open(_webUri(_facebookUrl(facts.facebook!))),
        ),
      if (facts.cuisine != null)
        _InfoRow(
          icon: Icons.restaurant_menu,
          label: 'Cuisine',
          value: facts.cuisine!,
        ),
      if (facts.wheelchair != null)
        _InfoRow(
          icon: Icons.accessible,
          label: 'Wheelchair access',
          value: facts.wheelchair!,
        ),
      if (facts.wikipedia != null)
        _InfoRow(
          icon: Icons.menu_book_outlined,
          label: 'Wikipedia',
          value: facts.wikipedia!,
          onTap: () => _open(_webUri(_wikipediaUrl(facts.wikipedia!))),
        ),
    ];

    return Material(
      elevation: 6,
      color: Theme.of(context).colorScheme.surface,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
      clipBehavior: Clip.antiAlias,
      child: SingleChildScrollView(
        controller: scrollController,
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Center(
              child: Semantics(
                label: 'Place details',
                container: true,
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.outlineVariant,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  categoryIconData(poi.icon ?? 'place'),
                  size: 28,
                  color: Theme.of(context).colorScheme.primary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Semantics(
                        header: true,
                        child: Text(
                          poi.name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                      ),
                      if (poi.kind != poi.name)
                        Text(
                          poi.kind,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                    ],
                  ),
                ),
                Semantics(
                  label: 'Close place details',
                  button: true,
                  child: IconButton(
                    tooltip: 'Close',
                    icon: const Icon(Icons.close),
                    constraints: const BoxConstraints(
                      minWidth: 48,
                      minHeight: 48,
                    ),
                    onPressed: () => closePlaceDetails(ref),
                  ),
                ),
              ],
            ),
            if (facts.address != null) ...[
              const SizedBox(height: 4),
              _InfoRow(
                icon: Icons.place_outlined,
                label: 'Address',
                value: facts.address!,
              ),
            ],
            const SizedBox(height: 8),
            if (!poi.hasOsmElement)
              _HonestRow(
                icon: Icons.push_pin_outlined,
                text: poi.address == null
                    ? 'Dropped pin — no address available offline'
                    : 'Pinned location',
              )
            else
              detailsAsync.when(
                loading: () => const Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                      SizedBox(width: 12),
                      Text('Loading OSM details…'),
                    ],
                  ),
                ),
                error: (_, _) => _RetryRow(
                  message: 'Details unavailable from OSM',
                  onRetry: () =>
                      ref.invalidate(placeDetailsProvider(poi)),
                ),
                data: (data) {
                  if (data == null) {
                    return _RetryRow(
                      message: 'Details unavailable from OSM',
                      onRetry: () =>
                          ref.invalidate(placeDetailsProvider(poi)),
                    );
                  }
                  if (detailRows.isEmpty) {
                    return const _HonestRow(
                      icon: Icons.info_outline,
                      text: 'No extra details in OSM',
                    );
                  }
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: detailRows,
                  );
                },
              ),
            const SizedBox(height: 8),
            const Divider(height: 1),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _action(
                  context,
                  label: 'Navigate',
                  icon: Icons.directions,
                  filled: true,
                  onTap: () => _navigate(context, ref),
                ),
                _action(
                  context,
                  label: 'Save',
                  icon: Icons.bookmark_border,
                  onTap: () => unawaited(_save(context, ref)),
                ),
                _action(
                  context,
                  label: 'Add to trip',
                  icon: Icons.add_location_alt_outlined,
                  onTap: () => _addToTrip(context, ref),
                ),
                _action(
                  context,
                  label: 'Share',
                  icon: Icons.share_outlined,
                  onTap: () => unawaited(_share()),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _action(
    BuildContext context, {
    required String label,
    required IconData icon,
    required VoidCallback onTap,
    bool filled = false,
  }) {
    final button = filled
        ? FilledButton.icon(
            style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
            onPressed: onTap,
            icon: Icon(icon, size: 18),
            label: Text(label),
          )
        : OutlinedButton.icon(
            style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
            onPressed: onTap,
            icon: Icon(icon, size: 18),
            label: Text(label),
          );
    return ConstrainedBox(
      key: ValueKey<String>('place-action-$label'),
      constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
      child: button,
    );
  }

  void _navigate(BuildContext context, WidgetRef ref) {
    final noFix = startRouteTo(ref.read, LatLng(poi.lat, poi.lng));
    closePlaceDetails(ref);
    if (noFix && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No GPS fix — routing from trip area')),
      );
    }
  }

  Future<void> _save(BuildContext context, WidgetRef ref) async {
    final saver = ref.read(bookmarkSaverProvider);
    if (saver == null) {
      // W1-3 supplies the bookmark store; never pretend to save.
      _snack(context, 'Bookmarks coming in P1');
      return;
    }
    try {
      await saver(poi);
      if (!context.mounted) return;
      _snack(context, 'Saved to bookmarks');
    } catch (_) {
      if (!context.mounted) return;
      _snack(context, "Couldn't save place");
    }
  }

  void _addToTrip(BuildContext context, WidgetRef ref) {
    if (ref.read(waypointsProvider).length >= maxWaypoints) {
      _snack(context, 'Stop limit reached ($maxWaypoints)');
      return;
    }
    addWaypoint(ref, LatLng(poi.lat, poi.lng));
    _snack(context, 'Added to route as a stop');
  }

  Future<void> _share() async {
    try {
      await Share.share(buildPlaceShareTextForPoi(poi));
    } catch (_) {
      // No share target (tests/desktop): share is best-effort, never throws.
    }
  }

  void _snack(BuildContext context, String message) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }
}

/// Merged view of the POI's own tags and the Nominatim enrichment.
class _PlaceFacts {
  final String? address;
  final String? openingHours;
  final String? phone;
  final String? website;
  final String? instagram;
  final String? facebook;
  final String? cuisine;
  final String? wheelchair;
  final String? wikipedia;

  const _PlaceFacts._({
    this.address,
    this.openingHours,
    this.phone,
    this.website,
    this.instagram,
    this.facebook,
    this.cuisine,
    this.wheelchair,
    this.wikipedia,
  });

  factory _PlaceFacts(PlacePoi poi, PlaceDetails? details) {
    String? pick(String? preferred, String? fallback) {
      final first = preferred?.trim();
      if (first != null && first.isNotEmpty) return first;
      final second = fallback?.trim();
      return (second == null || second.isEmpty) ? null : second;
    }

    final tags = poi.tags ?? const <String, String>{};
    return _PlaceFacts._(
      address: pick(poi.address, details?.address),
      openingHours: pick(details?.openingHours, tags['opening_hours']),
      phone: pick(
        details?.phone,
        tags['phone'] ?? tags['contact:phone'],
      ),
      website: pick(
        details?.website,
        tags['website'] ?? tags['contact:website'],
      ),
      instagram: pick(details?.instagram, tags['contact:instagram']),
      facebook: pick(details?.facebook, tags['contact:facebook']),
      cuisine: pick(details?.cuisine, tags['cuisine']),
      wheelchair: pick(details?.wheelchair, tags['wheelchair']),
      wikipedia: pick(
        details?.wikipedia,
        tags['wikipedia'] ?? poi.wikipedia,
      ),
    );
  }
}

class _OpeningHoursSection extends StatelessWidget {
  const _OpeningHoursSection({required this.status, required this.now});

  final OpeningStatus status;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final change = status.describeChange(now);
    final icon = status.isUnknown
        ? Icons.schedule
        : (status.openNow! ? Icons.lock_open_outlined : Icons.lock_outline);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            label: 'Opening hours: ${status.statusLabel}'
                '${change == null ? '' : ', $change'}',
            child: Row(
              children: [
                Icon(icon, size: 20),
                const SizedBox(width: 12),
                Text(
                  status.statusLabel,
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                if (change != null) ...[
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      change,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (status.isUnknown && status.raw != null)
            Padding(
              padding: const EdgeInsets.only(left: 32, top: 4),
              // Syntax outside the supported subset: show the raw tag
              // verbatim instead of guessing.
              child: Text(
                status.raw!,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          if (!status.isUnknown && status.week.isNotEmpty) ...[
            const SizedBox(height: 6),
            for (final row in status.week)
              Padding(
                padding: const EdgeInsets.only(left: 32, top: 2),
                child: Row(
                  children: [
                    SizedBox(
                      width: 44,
                      child: Text(
                        row.day,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                    Expanded(
                      child: Text(
                        row.text,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({
    required this.icon,
    required this.label,
    required this.value,
    this.onTap,
  });

  final IconData icon;
  final String label;
  final String value;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final row = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 48),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, size: 20),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: Theme.of(context).textTheme.labelSmall,
                  ),
                  Text(
                    value,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
    return Semantics(
      label: '$label: $value',
      button: onTap != null,
      child: onTap == null
          ? row
          : InkWell(onTap: onTap, child: row),
    );
  }
}

class _RetryRow extends StatelessWidget {
  const _RetryRow({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        const Icon(Icons.cloud_off_outlined, size: 20),
        const SizedBox(width: 8),
        Expanded(
          child: Text(message, style: Theme.of(context).textTheme.bodySmall),
        ),
        ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
          child: TextButton(onPressed: onRetry, child: const Text('Retry')),
        ),
      ],
    );
  }
}

class _HonestRow extends StatelessWidget {
  const _HonestRow({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Icon(icon, size: 20),
          const SizedBox(width: 12),
          Expanded(
            child: Text(text, style: Theme.of(context).textTheme.bodySmall),
          ),
        ],
      ),
    );
  }
}

void _open(Uri? uri) {
  if (uri == null) return;
  unawaited(_launch(uri));
}

Future<void> _launch(Uri uri) async {
  try {
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  } catch (_) {
    // No handler (tests/desktop): the row stays readable, never throws.
  }
}

String _normaliseUrl(String value) {
  final trimmed = value.trim();
  if (trimmed.contains('://')) return trimmed;
  return 'https://$trimmed';
}

Uri? _phoneUri(String value) => Uri.tryParse(
      'tel:${value.replaceAll(RegExp(r'[^0-9+]'), '')}',
    );

Uri? _webUri(String value) => Uri.tryParse(_normaliseUrl(value));

String _instagramUrl(String handle) {
  final trimmed = handle.trim();
  if (trimmed.contains('://')) return trimmed;
  return 'https://instagram.com/${trimmed.replaceFirst('@', '')}';
}

String _facebookUrl(String value) {
  final trimmed = value.trim();
  if (trimmed.contains('://')) return trimmed;
  final looksLikeUrl = trimmed.contains('.') || trimmed.contains('/');
  return looksLikeUrl ? 'https://$trimmed' : 'https://facebook.com/$trimmed';
}

String _wikipediaUrl(String value) {
  final trimmed = value.trim();
  if (trimmed.contains('://')) return trimmed;
  final parts = trimmed.split(':');
  final lang = parts.length == 2 ? parts.first : 'en';
  final title = parts.length == 2 ? parts[1] : trimmed;
  return 'https://$lang.wikipedia.org/wiki/${Uri.encodeComponent(title)}';
}
