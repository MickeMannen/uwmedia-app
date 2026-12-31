/// Where a page's results go: a "Save to…" button and under it the place
/// chosen (owner, 2026-11-17; the place stood on the button before, which
/// made it wide). [SaveToPlace] is the desktop's, with the page's own
/// places; [SaveToButton] a phone's Color and Resize pages', with a new
/// album in Photos or a folder of the phone's files, kept in the settings
/// so that both pages and the next start have it (owner, 2026-11-16).
library;

import 'package:flutter/material.dart';
import 'package:uwmedia_app/core/config/config_store.dart';
import 'package:uwmedia_app/engine/result_folder.dart';
import 'package:uwmedia_app/pages/shared/place_menu.dart';
import 'package:uwmedia_app/widgets/section_card.dart';

const saveToLabel = 'Save to…';
const saveToFolderChoice = 'A folder in Files…';
const saveToAlbumChoice = 'An album in Photos…';

/// What a phone's button says while neither an album nor a folder is
/// chosen: nothing is saved then (owner, 2026-12-19, "grey out until album
/// selected"; spec §10.233; before, a run made an album of its own).
const noPlaceChosenText = 'Choose an album or a folder to save into';

/// Why a phone's Save is grey while no place is chosen.
const choosePlaceFirstText = 'Choose where to save first ("Save to…")';

/// Whether a phone has a place for its results: an album or a folder.
bool resultPlaceChosen(ConfigStore config) =>
    keptResultFolder(config) != null || keptResultAlbum(config) != null;

/// What stands under the button for [folder], else for [album].
String saveToText(ResultFolder? folder, [String? album]) => folder != null
    ? 'The folder "${folder.name}"'
    : album != null
    ? 'The album "$album" in Photos'
    : noPlaceChosenText;

/// [place] ([saveToText], or a folder's path) after "Saved to": "the
/// album …", not "The album …" (owner on the Mac, 2026-12-19).
String savedToLine(String place) => place.startsWith('The ')
    ? 'Saved to t${place.substring(1)}'
    : 'Saved to $place';

/// The desktop's "An album in Photos…": the album chosen or typed in
/// [AlbumDialog], kept for every page as a phone's is (owner, 2026-11-19:
/// the desktop's entry asked nothing, and a second press did nothing);
/// `null` when the dialog was cancelled.
Future<String?> chooseResultAlbum(
  BuildContext context,
  ConfigStore config, {
  Future<List<PhotoAlbum>> Function() albums = photoAlbums,
}) async {
  final album = await showDialog<PhotoAlbum>(
    context: context,
    builder: (_) => AlbumDialog(
      album: keptResultAlbum(config) ?? '',
      albumId: keptResultAlbumId(config),
      albums: albums,
    ),
  );
  if (album == null || album.title.trim().isEmpty) {
    return null;
  }
  keepResultAlbum(config, album.title, id: album.id);
  return keptResultAlbum(config);
}

/// The desktop's button with its [places], and under it [location]
/// (`null`: none chosen yet).
class SaveToPlace extends StatelessWidget {
  const SaveToPlace({
    super.key,
    required this.location,
    required this.places,
    this.enabled = true,
    this.none = noOutputText,
  });

  final String? location;
  final List<PlaceEntry> places;

  /// What stands under the button while no place is chosen.
  final String none;

  /// Off during a run.
  final bool enabled;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 4,
    children: [
      PlaceMenuButton(
        label: saveToLabel,
        icon: Icons.save_alt_outlined,
        enabled: enabled,
        places: places,
      ),
      if (location case final place?)
        SelectableText(place, style: const TextStyle(fontSize: 12))
      else
        MutedText(none),
    ],
  );
}

class SaveToButton extends StatefulWidget {
  const SaveToButton({
    super.key,
    required this.config,
    this.folders = const PlatformResultFolders(),
    this.albums = photoAlbums,
    this.enabled = true,
    this.line = false,
    this.onChanged,
  });

  final ConfigStore config;
  final ResultFolders folders;

  /// The library's albums by name, to choose one from.
  final Future<List<PhotoAlbum>> Function() albums;

  /// Off during a run.
  final bool enabled;

  /// Called when another place is chosen: the page's Save may be pressed
  /// from then on ([resultPlaceChosen]).
  final VoidCallback? onChanged;

  /// One row: the button "Save to" with where the results go beside
  /// it, in place of the button with its line under it.
  final bool line;

  @override
  State<SaveToButton> createState() => _SaveToButtonState();
}

class _SaveToButtonState extends State<SaveToButton> {
  late ResultFolder? _folder = keptResultFolder(widget.config);
  late String? _album = keptResultAlbum(widget.config);

  void _keep(ResultFolder? folder) {
    keepResultFolder(widget.config, folder);
    setState(() => _folder = folder);
    widget.onChanged?.call();
  }

  // An album of the user's choosing ("a new album each run" is no
  // longer offered: owner, 2026-11-17, it did not work on the iPhone).
  void _keepAlbum(PhotoAlbum album) {
    keepResultAlbum(widget.config, album.title, id: album.id);
    setState(() {
      _folder = null;
      _album = keptResultAlbum(widget.config);
    });
    widget.onChanged?.call();
  }

  Future<void> _pickAlbum() async {
    final album = await showDialog<PhotoAlbum>(
      context: context,
      builder: (_) => AlbumDialog(
        album: _album ?? '',
        albumId: keptResultAlbumId(widget.config),
        albums: widget.albums,
      ),
    );
    if (album != null && album.title.trim().isNotEmpty && mounted) {
      _keepAlbum(album);
    }
  }

  Future<void> _pickFolder() async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final folder = await widget.folders.pick();
      if (folder != null && mounted) {
        _keep(folder);
      }
    } on Exception catch (e) {
      messenger.showSnackBar(
        SnackBar(content: Text('Could not open the folder: $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 4,
    children: [
      MenuAnchor(
        menuChildren: [
          MenuItemButton(
            leadingIcon: const Icon(Icons.photo_album_outlined),
            onPressed: _pickAlbum,
            child: const Text(saveToAlbumChoice),
          ),
          MenuItemButton(
            leadingIcon: const Icon(Icons.folder_outlined),
            onPressed: _pickFolder,
            child: const Text(saveToFolderChoice),
          ),
        ],
        builder: (context, menu, _) {
          final open = widget.enabled
              ? () => menu.isOpen ? menu.close() : menu.open()
              : null;
          return widget.line
              ? Row(
                  spacing: 10,
                  children: [
                    OutlinedButton.icon(
                      key: const ValueKey('save to line'),
                      icon: const Icon(Icons.save_alt_outlined, size: 18),
                      label: const Text('Save to'),
                      style: OutlinedButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                      ),
                      onPressed: open,
                    ),
                    Expanded(
                      child: Text(
                        saveToText(_folder, _album),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                  ],
                )
              : OutlinedButton.icon(
                  icon: const Icon(Icons.save_alt_outlined),
                  label: const Text(saveToLabel),
                  onPressed: open,
                );
        },
      ),
      if (!widget.line)
        Text(saveToText(_folder, _album), style: const TextStyle(fontSize: 12)),
    ],
  );
}

/// The album the results go into: its name typed (one that is not there
/// is made at the first save), or one of the library's own tapped. Pops
/// the album: a tapped one as the library told it, a typed one by its
/// name alone.
class AlbumDialog extends StatefulWidget {
  const AlbumDialog({
    super.key,
    required this.album,
    required this.albums,
    this.albumId,
  });

  /// The album kept now; empty for none.
  final String album;

  /// Which album of that name, where the library told.
  final String? albumId;
  final Future<List<PhotoAlbum>> Function() albums;

  @override
  State<AlbumDialog> createState() => _AlbumDialogState();
}

class _AlbumDialogState extends State<AlbumDialog> {
  late final _name = TextEditingController(text: widget.album);
  late final Future<List<PhotoAlbum>> _albums = _read();

  // The folders shown open: those the album kept lies in, to begin with.
  final _open = <String>{};

  Future<List<PhotoAlbum>> _read() async {
    final albums = await widget.albums();
    for (final album in albums) {
      if (_kept(album)) {
        for (var i = 1; i <= album.folders.length; i++) {
          _open.add(albumFolderKey(album.folders.sublist(0, i)));
        }
        break;
      }
    }
    return albums;
  }

  // The album kept: the very one where the library told which, else the
  // one of its name.
  bool _kept(PhotoAlbum album) => widget.albumId != null
      ? album.id == widget.albumId
      : album.title == widget.album;

  Widget _row(AlbumRow row) {
    final inset = EdgeInsets.only(left: 16.0 + 20 * row.depth, right: 16);
    final album = row.album;
    if (album != null) {
      return ListTile(
        dense: true,
        contentPadding: inset,
        selected: _kept(album),
        leading: const Icon(Icons.photo_album_outlined),
        title: Text(album.title),
        onTap: () => Navigator.of(context).pop(album),
      );
    }
    final key = albumFolderKey(row.path);
    final open = _open.contains(key);
    return ListTile(
      key: ValueKey('album folder ${row.path.join('/')}'),
      dense: true,
      contentPadding: inset,
      leading: Icon(open ? Icons.folder_open : Icons.folder_outlined),
      title: Text(row.name),
      trailing: Icon(open ? Icons.expand_less : Icons.expand_more),
      onTap: () => setState(() => open ? _open.remove(key) : _open.add(key)),
    );
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Album in Photos'),
    content: SizedBox(
      width: double.maxFinite,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 8,
        children: [
          TextField(
            controller: _name,
            autofocus: true,
            decoration: const InputDecoration(labelText: 'Album name'),
            onSubmitted: (name) => Navigator.of(context).pop(PhotoAlbum(name)),
          ),
          FutureBuilder(
            future: _albums,
            builder: (context, read) {
              final albums = read.data ?? const <PhotoAlbum>[];
              return albums.isEmpty
                  ? const MutedText(
                      'An album that is not there yet is made at the first '
                      'save.',
                      size: 11,
                    )
                  : ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 320),
                      child: ListView(
                        shrinkWrap: true,
                        children: [
                          for (final row in albumRows(albums, _open)) _row(row),
                        ],
                      ),
                    );
            },
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: () => Navigator.of(context).pop(PhotoAlbum(_name.text)),
        child: const Text('OK'),
      ),
    ],
  );
}
