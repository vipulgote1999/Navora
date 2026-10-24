import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';
import 'package:share_plus/share_plus.dart';

import 'package:navora/features/bookmarks/providers/bookmark_providers.dart';
import 'package:navora/features/bookmarks/ui/bookmark_edit_sheet.dart';
import 'package:navora/features/bookmarks/ui/saved_routes_section.dart';
import 'package:navora/features/home/providers/map_ui_providers.dart';
import 'package:navora/shared/models/bookmark.dart';

String _coord(double value) => value.toStringAsFixed(5);

/// Plain-text share payload for one bookmark (no fabricated data: just the
/// stored name, coordinates and the public OSM map link).
String bookmarkShareText(Bookmark bookmark) {
  final lat = _coord(bookmark.lat);
  final lng = _coord(bookmark.lng);
  return '${bookmark.name}\n'
      '$lat, $lng\n'
      'https://www.openstreetmap.org/?mlat=$lat&mlon=$lng#map=17/$lat/$lng';
}

/// Plain-text share payload for a collection: name, count and one
/// `- name: lat, lng` line per bookmark (deterministic order given by caller).
String collectionShareText(
  BookmarkCollection collection,
  List<Bookmark> bookmarks,
) {
  final header = 'Navora collection "${collection.name}" '
      '(${bookmarks.length} place${bookmarks.length == 1 ? '' : 's'})';
  final lines = [
    for (final bookmark in bookmarks)
      '- ${bookmark.name}: ${_coord(bookmark.lat)}, ${_coord(bookmark.lng)}',
  ];
  return ([header, ...lines]).join('\n');
}

/// Local bookmarks screen (W1-3): All / Collections / Trip tabs, deterministic
/// sorting, CRUD via the edit sheet, saved-route preview reopen and share.
///
/// All data comes from the local store; nothing here invents distance, ETA or
/// opening times (audit §6.10). Trip favorites are an exact tripId match, so
/// two trips never see each other's bookmarks.
class BookmarksScreen extends ConsumerStatefulWidget {
  const BookmarksScreen({super.key});

  @override
  ConsumerState<BookmarksScreen> createState() => _BookmarksScreenState();
}

class _BookmarksScreenState extends ConsumerState<BookmarksScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs;

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 3, vsync: this);
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  String _sortLabel(BookmarkSort sort) => switch (sort) {
        BookmarkSort.name => 'Name',
        BookmarkSort.created => 'Recently added',
        BookmarkSort.distance => 'Distance',
      };

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Bookmarks'),
        actions: [
          Semantics(
            label: 'Sort bookmarks',
            button: true,
            child: PopupMenuButton<BookmarkSort>(
              key: const Key('bookmark-sort'),
              tooltip: 'Sort bookmarks',
              icon: const Icon(Icons.sort),
              onSelected: (sort) =>
                  ref.read(bookmarkSortProvider.notifier).state = sort,
              itemBuilder: (_) => [
                for (final sort in BookmarkSort.values)
                  PopupMenuItem<BookmarkSort>(
                    value: sort,
                    child: Text(_sortLabel(sort)),
                  ),
              ],
            ),
          ),
        ],
        bottom: TabBar(
          controller: _tabs,
          tabs: const [
            Tab(text: 'All'),
            Tab(text: 'Collections'),
            Tab(text: 'Trip'),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabs,
        children: const [
          _AllBookmarksTab(),
          _CollectionsTab(),
          _TripBookmarksTab(),
        ],
      ),
      floatingActionButton: Semantics(
        label: 'Add bookmark',
        button: true,
        child: FloatingActionButton.extended(
          key: const Key('add-bookmark'),
          onPressed: () => BookmarkEditSheet.show(
            context,
            tripId: ref.read(selectedTripIdProvider),
          ),
          icon: const Icon(Icons.add_location_alt_outlined),
          label: const Text('Add bookmark'),
        ),
      ),
      // Keeps the empty-state CTA and the FAB from both owning the same
      // semantics label on screens where the empty state shows.
      floatingActionButtonLocation: FloatingActionButtonLocation.endFloat,
    );
  }

}

class _AllBookmarksTab extends ConsumerWidget {
  const _AllBookmarksTab();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(bookmarksProvider).value ?? BookmarkState.empty;
    final sort = ref.watch(bookmarkSortProvider);
    final position = ref.watch(myPositionProvider);
    final sorted =
        sortBookmarks(state.bookmarks, sort, from: position);
    final empty = sorted.isEmpty && state.routes.isEmpty;
    return ListView(
      padding: const EdgeInsets.only(bottom: 96, top: 4),
      children: [
        const SavedRoutesSection(),
        if (empty)
          _EmptyState(
            message: 'No bookmarks yet — save a place from the map.',
            onAdd: () => BookmarkEditSheet.show(context),
          )
        else ...[
          for (final bookmark in sorted) _BookmarkRow(bookmark: bookmark),
        ],
      ],
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.message, required this.onAdd});

  final String message;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        children: [
          const Icon(Icons.bookmark_border, size: 48),
          const SizedBox(height: 8),
          Text(message, textAlign: TextAlign.center),
          const SizedBox(height: 12),
          FilledButton.icon(
            key: const Key('empty-add-bookmark'),
            style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
            onPressed: onAdd,
            icon: const Icon(Icons.add),
            label: const Text('Add bookmark'),
          ),
        ],
      ),
    );
  }
}

class _BookmarkRow extends ConsumerWidget {
  const _BookmarkRow({required this.bookmark});

  final Bookmark bookmark;

  String _subtitle(LatLng? position) {
    final parts = <String>[];
    if (position != null) {
      final metres = bookmark.distanceFrom(position);
      parts.add(metres < 1000
          ? '${metres.round()} m away'
          : '${(metres / 1000).toStringAsFixed(1)} km away');
    }
    if (bookmark.note.isNotEmpty) parts.add(bookmark.note);
    if (bookmark.tripId != null) parts.add('Trip favorite');
    return parts.isEmpty ? 'Saved bookmark' : parts.join(' · ');
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final position = ref.watch(myPositionProvider);
    return Card(
      margin: const EdgeInsets.fromLTRB(16, 4, 16, 4),
      child: ListTile(
        leading: Icon(
          bookmarkIconData(bookmark.icon),
          color: bookmarkColorValue(bookmark.color),
          semanticLabel: '${bookmark.icon.label} bookmark',
        ),
        title: Text(bookmark.name),
        subtitle: Text(_subtitle(position)),
        onTap: () => BookmarkEditSheet.show(context, bookmark: bookmark),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Semantics(
              label: 'Edit bookmark ${bookmark.name}',
              button: true,
              child: IconButton(
                icon: const Icon(Icons.edit_outlined),
                tooltip: 'Edit bookmark',
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                onPressed: () =>
                    BookmarkEditSheet.show(context, bookmark: bookmark),
              ),
            ),
            Semantics(
              label: 'Delete bookmark ${bookmark.name}',
              button: true,
              child: IconButton(
                icon: const Icon(Icons.delete_outline),
                tooltip: 'Delete bookmark',
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                onPressed: () async {
                  await ref
                      .read(bookmarksProvider.notifier)
                      .deleteBookmark(bookmark.id);
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Bookmark deleted')),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CollectionsTab extends ConsumerWidget {
  const _CollectionsTab();

  Future<void> _share(
    BookmarkCollection collection,
    List<Bookmark> bookmarks,
  ) async {
    try {
      await Share.share(collectionShareText(collection, bookmarks));
    } catch (_) {
      // No share target: never crash.
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final collections = ref.watch(bookmarkCollectionsProvider);
    final all = ref.watch(bookmarkPinsProvider);
    return ListView(
      padding: const EdgeInsets.only(bottom: 96, top: 8),
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: OutlinedButton.icon(
            key: const Key('new-collection'),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(48, 48),
            ),
            onPressed: () => _NewCollectionDialog.show(context),
            icon: const Icon(Icons.create_new_folder_outlined),
            label: const Text('New collection'),
          ),
        ),
        if (collections.isEmpty)
          const Padding(
            padding: EdgeInsets.all(24),
            child: Text(
              'No collections yet — group your bookmarks to keep places tidy.',
              textAlign: TextAlign.center,
            ),
          )
        else
          for (final collection in collections)
            _CollectionRow(
              collection: collection,
              bookmarks: bookmarksInCollection(all, collection.id),
              onShare: _share,
            ),
      ],
    );
  }
}

class _NewCollectionDialog extends ConsumerStatefulWidget {
  const _NewCollectionDialog();

  static Future<void> show(BuildContext context) {
    return showDialog<void>(
      context: context,
      builder: (_) => const _NewCollectionDialog(),
    );
  }

  @override
  ConsumerState<_NewCollectionDialog> createState() =>
      _NewCollectionDialogState();
}

class _NewCollectionDialogState extends ConsumerState<_NewCollectionDialog> {
  final _name = TextEditingController();
  BookmarkColor _color = BookmarkColor.blue;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    final name = _name.text.trim();
    if (name.isEmpty) return;
    await ref.read(bookmarksProvider.notifier).addCollection(
          BookmarkCollection(
            id: newCollectionId(),
            name: name,
            color: _color,
            createdAt: DateTime.now(),
          ),
        );
    if (!mounted) return;
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('New collection'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            key: const Key('collection-name'),
            controller: _name,
            decoration: const InputDecoration(labelText: 'Collection name'),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            children: [
              for (final color in BookmarkColor.values)
                ChoiceChip(
                  label: Text(color.label),
                  selected: _color == color,
                  onSelected: (_) => setState(() => _color = color),
                ),
            ],
          ),
        ],
      ),
      actions: [
        TextButton(
          style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('collection-save'),
          style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
          onPressed: _create,
          child: const Text('Create'),
        ),
      ],
    );
  }
}

class _CollectionRow extends StatelessWidget {
  const _CollectionRow({
    required this.collection,
    required this.bookmarks,
    required this.onShare,
  });

  final BookmarkCollection collection;
  final List<Bookmark> bookmarks;
  final Future<void> Function(BookmarkCollection, List<Bookmark>) onShare;

  @override
  Widget build(BuildContext context) {
    final count = bookmarks.length;
    return Card(
      margin: const EdgeInsets.fromLTRB(16, 4, 16, 4),
      child: ListTile(
        leading: Icon(
          Icons.folder_outlined,
          color: bookmarkColorValue(collection.color),
        ),
        title: Text(collection.name),
        subtitle: Text('$count bookmark${count == 1 ? '' : 's'}'),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Semantics(
              label: 'Share collection ${collection.name}',
              button: true,
              child: IconButton(
                icon: const Icon(Icons.share_outlined),
                tooltip: 'Share collection',
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                onPressed: () => onShare(collection, bookmarks),
              ),
            ),
            Semantics(
              label: 'Delete collection ${collection.name}',
              button: true,
              child: IconButton(
                icon: const Icon(Icons.delete_outline),
                tooltip: 'Delete collection',
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                onPressed: () async {
                  // Explicit default: keep the bookmarks, unfiled.
                  final notifier = ProviderScope.containerOf(context)
                      .read(bookmarksProvider.notifier);
                  await notifier.deleteCollection(collection.id);
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Collection deleted — bookmarks kept'),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TripBookmarksTab extends ConsumerWidget {
  const _TripBookmarksTab();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tripId = ref.watch(selectedTripIdProvider);
    if (tripId == null || tripId.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text(
            'No active trip — select a trip to see its favorites.',
            textAlign: TextAlign.center,
          ),
        ),
      );
    }
    final tripBookmarks = ref.watch(tripBookmarksProvider(tripId));
    final sort = ref.watch(bookmarkSortProvider);
    final position = ref.watch(myPositionProvider);
    final sorted = sortBookmarks(tripBookmarks, sort, from: position);
    return ListView(
      padding: const EdgeInsets.only(bottom: 96, top: 4),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Text(
            'Trip favorites',
            style: Theme.of(context).textTheme.titleMedium,
          ),
        ),
        if (sorted.isEmpty)
          const Padding(
            padding: EdgeInsets.all(24),
            child: Text(
              'No trip favorites yet — save a place while this trip is '
              'active.',
              textAlign: TextAlign.center,
            ),
          )
        else
          for (final bookmark in sorted) _BookmarkRow(bookmark: bookmark),
      ],
    );
  }
}
