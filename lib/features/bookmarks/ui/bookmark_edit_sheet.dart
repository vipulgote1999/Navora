import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:navora/features/bookmarks/providers/bookmark_providers.dart';
import 'package:navora/features/home/providers/map_ui_providers.dart';
import 'package:navora/shared/models/bookmark.dart';

/// Accessible Material color for a bookmark color token.
Color bookmarkColorValue(BookmarkColor color) => switch (color) {
      BookmarkColor.red => const Color(0xFFE53935),
      BookmarkColor.orange => const Color(0xFFF29900),
      BookmarkColor.yellow => const Color(0xFFF9AB00),
      BookmarkColor.green => const Color(0xFF188038),
      BookmarkColor.blue => const Color(0xFF1A73E8),
      BookmarkColor.purple => const Color(0xFF8E24AA),
      BookmarkColor.grey => const Color(0xFF5F6368),
    };

/// Icon for a bookmark icon token.
IconData bookmarkIconData(BookmarkIcon icon) => switch (icon) {
      BookmarkIcon.star => Icons.star,
      BookmarkIcon.home => Icons.home,
      BookmarkIcon.work => Icons.work,
      BookmarkIcon.food => Icons.restaurant,
      BookmarkIcon.fuel => Icons.local_gas_station,
      BookmarkIcon.park => Icons.park,
      BookmarkIcon.camera => Icons.photo_camera,
      BookmarkIcon.flag => Icons.flag,
    };

/// Create/edit modal for a bookmark (W1-3). A separate modal on purpose —
/// never nested inside the vibe sheet (audit §6.5 sheet gesture trap).
///
/// Fields are labelled (name/note/coords/collection), the color and icon
/// pickers are text chips, and Save is a full-width 48 dp target. Saving an
/// invalid coordinate shows an inline message instead of throwing.
class BookmarkEditSheet extends ConsumerStatefulWidget {
  const BookmarkEditSheet({
    super.key,
    this.bookmark,
    this.initialLat = defaultMapCenterLat,
    this.initialLng = defaultMapCenterLng,
    this.tripId,
  });

  /// Null = create; non-null = edit that bookmark (id is preserved).
  final Bookmark? bookmark;
  final double initialLat;
  final double initialLng;
  final String? tripId;

  /// Opens the sheet. [initialLat]/[initialLng] prefill a new bookmark (the
  /// place sheet passes the place, the map passes the map center).
  static Future<void> show(
    BuildContext context, {
    Bookmark? bookmark,
    double initialLat = defaultMapCenterLat,
    double initialLng = defaultMapCenterLng,
    String? tripId,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => BookmarkEditSheet(
        bookmark: bookmark,
        initialLat: initialLat,
        initialLng: initialLng,
        tripId: tripId,
      ),
    );
  }

  @override
  ConsumerState<BookmarkEditSheet> createState() => _BookmarkEditSheetState();
}

class _BookmarkEditSheetState extends ConsumerState<BookmarkEditSheet> {
  late final TextEditingController _name;
  late final TextEditingController _note;
  late final TextEditingController _lat;
  late final TextEditingController _lng;
  late BookmarkColor _color;
  late BookmarkIcon _icon;
  String? _collectionId;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    final bookmark = widget.bookmark;
    _name = TextEditingController(text: bookmark?.name ?? '');
    _note = TextEditingController(text: bookmark?.note ?? '');
    _lat = TextEditingController(
      text: (bookmark?.lat ?? widget.initialLat).toStringAsFixed(5),
    );
    _lng = TextEditingController(
      text: (bookmark?.lng ?? widget.initialLng).toStringAsFixed(5),
    );
    _color = bookmark?.color ?? BookmarkColor.red;
    _icon = bookmark?.icon ?? BookmarkIcon.star;
    _collectionId = bookmark?.collectionId;
  }

  @override
  void dispose() {
    _name.dispose();
    _note.dispose();
    _lat.dispose();
    _lng.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy) return;
    final name = _name.text.trim();
    final lat = double.tryParse(_lat.text.trim());
    final lng = double.tryParse(_lng.text.trim());
    if (name.isEmpty) {
      setState(() => _error = 'Enter a name');
      return;
    }
    if (lat == null || lng == null || lat.abs() > 90 || lng.abs() > 180) {
      setState(() => _error = 'Enter a valid latitude and longitude');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final notifier = ref.read(bookmarksProvider.notifier);
    final existing = widget.bookmark;
    if (existing == null) {
      await notifier.addBookmark(Bookmark(
        id: newBookmarkId(),
        name: name,
        lat: lat,
        lng: lng,
        color: _color,
        icon: _icon,
        collectionId: _collectionId,
        note: _note.text.trim(),
        tripId: widget.tripId,
      ));
    } else {
      await notifier.updateBookmark(existing.copyWith(
        name: name,
        lat: lat,
        lng: lng,
        color: _color,
        icon: _icon,
        collectionId: _collectionId,
        note: _note.text.trim(),
      ));
    }
    if (!mounted) return;
    Navigator.of(context).pop();
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('Bookmark saved')));
  }

  Future<void> _delete() async {
    final existing = widget.bookmark;
    if (existing == null) return;
    await ref.read(bookmarksProvider.notifier).deleteBookmark(existing.id);
    if (!mounted) return;
    Navigator.of(context).pop();
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('Bookmark deleted')));
  }

  @override
  Widget build(BuildContext context) {
    final collections = ref.watch(bookmarkCollectionsProvider);
    // Bounded + scrollable on short screens/keyboards: the sheet must never
    // render Save below the screen edge (an unreachable control is a bug).
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.85,
        ),
        child: Padding(
          padding: EdgeInsets.only(
            left: 16,
            right: 16,
            bottom: MediaQuery.viewInsetsOf(context).bottom + 16,
          ),
          child: SingleChildScrollView(
            child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.bookmark == null ? 'New bookmark' : 'Edit bookmark',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('bookmark-name'),
              controller: _name,
              autofocus: false,
              textInputAction: TextInputAction.next,
              decoration: const InputDecoration(
                labelText: 'Name',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              key: const Key('bookmark-note'),
              controller: _note,
              minLines: 1,
              maxLines: 3,
              decoration: const InputDecoration(
                labelText: 'Note (optional)',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    key: const Key('bookmark-lat'),
                    controller: _lat,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(
                      labelText: 'Latitude',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    key: const Key('bookmark-lng'),
                    controller: _lng,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(
                      labelText: 'Longitude',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
              ],
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  _error!,
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.error,
                  ),
                ),
              ),
            const SizedBox(height: 16),
            Text('Color', style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 4),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final color in BookmarkColor.values)
                  Semantics(
                    label: 'Color ${color.label}',
                    selected: _color == color,
                    button: true,
                    child: ChoiceChip(
                      label: Text(color.label),
                      avatar: CircleAvatar(
                        backgroundColor: bookmarkColorValue(color),
                        radius: 8,
                      ),
                      selected: _color == color,
                      onSelected: (_) => setState(() => _color = color),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Text('Icon', style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 4),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final icon in BookmarkIcon.values)
                  Semantics(
                    label: 'Icon ${icon.label}',
                    selected: _icon == icon,
                    button: true,
                    child: ChoiceChip(
                      label: Text(icon.label),
                      avatar: Icon(bookmarkIconData(icon), size: 18),
                      selected: _icon == icon,
                      onSelected: (_) => setState(() => _icon = icon),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String?>(
              key: const Key('bookmark-collection'),
              initialValue: _collectionId,
              decoration: const InputDecoration(
                labelText: 'Collection',
                border: OutlineInputBorder(),
              ),
              items: [
                const DropdownMenuItem<String?>(
                  value: null,
                  child: Text('None'),
                ),
                for (final collection in collections)
                  DropdownMenuItem<String?>(
                    value: collection.id,
                    child: Text(collection.name),
                  ),
              ],
              onChanged: (value) => setState(() => _collectionId = value),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                if (widget.bookmark != null) ...[
                  OutlinedButton(
                    key: const Key('bookmark-delete'),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(48, 48),
                    ),
                    onPressed: _busy ? null : _delete,
                    child: const Text('Delete'),
                  ),
                  const SizedBox(width: 8),
                ],
                Expanded(
                  child: FilledButton(
                    key: const Key('bookmark-save'),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(48, 48),
                    ),
                    onPressed: _busy ? null : _save,
                    child: const Text('Save'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
          ],
        ),
          ),
        ),
      ),
    );
  }
}
