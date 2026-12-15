/// Library: five tabs (Tracks / Playlists / Albums / Artists / Folders).
///
/// * Tracks — FTS search (debounced 250ms via
///   `trackRepositoryProvider.searchFts`), a sort menu
///   (title/artist/album/year/duration, asc/desc), optional album /
///   artist / folder filter chips (set from the other tabs and from
///   track menus), and [SongTile] rows.
/// * Playlists — shelves from `shelvesProvider`, create dialog, and an
///   in-page detail view with Play/Shuffle and remove-from-playlist.
/// * Albums — artwork grid sized by `profile.layout.gridExtent`,
///   grouped by album + album artist.
/// * Artists / Folders — grouped lists; tapping filters the Tracks tab.
///
/// All data arrives through providers; widgets never touch the database
/// directly. Grouping/sorting helpers are top-level pure functions and
/// are unit-tested in `test/wave8_home_library_test.dart`.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math' show Random;

// Stock material import pinned by docs/DESIGN.md (see sonata_theme.dart).
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:file_picker/file_picker.dart';

import '../../core/providers.dart';
import '../../data/import/m3u.dart';
import '../../core/theme/sonata_tokens.dart';
import '../../domain/track.dart';
import '../widgets/cover.dart';
import '../widgets/track_tile.dart';

String _tr(bool arabic, String en, String ar) => arabic ? ar : en;

// ---------------------------------------------------------------------------
// Pure helpers: sorting, grouping, filtering (unit-tested).
// ---------------------------------------------------------------------------

/// Sortable track fields for the Tracks-tab sort menu.
enum TrackSortField { title, artist, album, year, duration }

/// Primary-field label (EN/AR) for [field].
String sortFieldLabel(TrackSortField field, {required bool arabic}) =>
    switch (field) {
      TrackSortField.title => _tr(arabic, 'Title', 'العنوان'),
      TrackSortField.artist => _tr(arabic, 'Artist', 'الفنان'),
      TrackSortField.album => _tr(arabic, 'Album', 'الألبوم'),
      TrackSortField.year => _tr(arabic, 'Year', 'السنة'),
      TrackSortField.duration => _tr(arabic, 'Duration', 'المدة'),
    };

int _comparePrimary(Track a, Track b, TrackSortField field) => switch (field) {
  TrackSortField.title => a.title.toLowerCase().compareTo(
    b.title.toLowerCase(),
  ),
  TrackSortField.artist => a.artist.toLowerCase().compareTo(
    b.artist.toLowerCase(),
  ),
  TrackSortField.album => a.album.toLowerCase().compareTo(
    b.album.toLowerCase(),
  ),
  TrackSortField.year => a.year.compareTo(b.year),
  TrackSortField.duration => a.ms.compareTo(b.ms),
};

/// Compares [a] and [b] by [field] (case-insensitive for strings),
/// honouring [ascending]. Ties break consistently by title, then
/// artist, then id (always ascending, so the order is stable under
/// direction flips apart from the primary key itself).
int compareTracks(
  Track a,
  Track b,
  TrackSortField field, {
  bool ascending = true,
}) {
  var result = _comparePrimary(a, b, field);
  if (result == 0) {
    result = a.title.toLowerCase().compareTo(b.title.toLowerCase());
  }
  if (result == 0) {
    result = a.artist.toLowerCase().compareTo(b.artist.toLowerCase());
  }
  if (result == 0) {
    result = a.id.compareTo(b.id);
  }
  if (result == 0) return 0;
  final primary = _comparePrimary(a, b, field);
  if (primary != 0) return ascending ? primary : -primary;
  return result;
}

/// A new list of [tracks] sorted by [field]/[ascending]. Pure.
List<Track> sortTracks(
  List<Track> tracks,
  TrackSortField field, {
  bool ascending = true,
}) {
  final out = [...tracks]
    ..sort((a, b) => compareTracks(a, b, field, ascending: ascending));
  return out;
}

/// One album: tracks sharing an [albumKeyOf] key, in album order.
class AlbumGroup {
  const AlbumGroup({
    required this.key,
    required this.title,
    required this.artist,
    required this.tracks,
  });

  /// [albumKeyOf] value shared by [tracks].
  final String key;

  /// Album title as stored (may be empty → display fallback).
  final String title;

  /// Album artist (or artist fallback), as stored on the first track.
  final String artist;

  /// Tracks in disc/track-number order.
  final List<Track> tracks;

  Track get representative => tracks.first;

  /// Latest non-zero year among [tracks], or 0 when unknown.
  int get year {
    var y = 0;
    for (final t in tracks) {
      if (t.year > y) y = t.year;
    }
    return y;
  }
}

/// Groups [tracks] into albums (album + album-artist key), albums
/// ordered by title then artist (unknown titles last), tracks inside
/// each album in disc/number order. Pure.
List<AlbumGroup> groupAlbums(List<Track> tracks) {
  final byKey = <String, List<Track>>{};
  for (final t in tracks) {
    (byKey[albumKeyOf(t)] ??= []).add(t);
  }
  final groups =
      [
        for (final entry in byKey.entries)
          AlbumGroup(
            key: entry.key,
            title: entry.value.first.album,
            artist: entry.value.first.albumArtist.trim().isNotEmpty
                ? entry.value.first.albumArtist
                : entry.value.first.artist,
            tracks: [...entry.value]..sort(compareAlbumOrder),
          ),
      ]..sort((a, b) {
        final at = a.title.trim().isEmpty ? '￿' : a.title.toLowerCase();
        final bt = b.title.trim().isEmpty ? '￿' : b.title.toLowerCase();
        final byTitle = at.compareTo(bt);
        if (byTitle != 0) return byTitle;
        return a.artist.toLowerCase().compareTo(b.artist.toLowerCase());
      });
  return groups;
}

/// One artist bucket: all tracks whose artist matches case-insensitively.
class ArtistGroup {
  const ArtistGroup({required this.name, required this.tracks});

  /// Display name as first stored (may be empty → "Unknown artist").
  final String name;
  final List<Track> tracks;
}

/// Groups [tracks] by artist (case-insensitive), each group's tracks
/// title-sorted, groups ordered by name with the unknown artist last.
/// Pure.
List<ArtistGroup> groupArtists(List<Track> tracks) {
  final byKey = <String, List<Track>>{};
  final display = <String, String>{};
  for (final t in tracks) {
    final key = t.artist.trim().toLowerCase();
    (byKey[key] ??= []).add(t);
    display.putIfAbsent(key, () => t.artist);
  }
  final groups =
      [
        for (final entry in byKey.entries)
          ArtistGroup(
            name: display[entry.key] ?? '',
            tracks: sortTracks(entry.value, TrackSortField.title),
          ),
      ]..sort((a, b) {
        final an = a.name.trim().isEmpty ? '￿' : a.name.toLowerCase();
        final bn = b.name.trim().isEmpty ? '￿' : b.name.toLowerCase();
        return an.compareTo(bn);
      });
  return groups;
}

/// One folder bucket: tracks sharing a [Track.folder] path.
class FolderGroup {
  const FolderGroup({required this.path, required this.tracks});

  /// Folder path as stored (may be empty → "Unknown folder").
  final String path;
  final List<Track> tracks;
}

/// Groups [tracks] by folder, groups ordered by path with the
/// unknown-folder bucket last, tracks inside title-sorted. Pure.
List<FolderGroup> groupFolders(List<Track> tracks) {
  final byPath = <String, List<Track>>{};
  for (final t in tracks) {
    (byPath[t.folder] ??= []).add(t);
  }
  final groups =
      [
        for (final entry in byPath.entries)
          FolderGroup(
            path: entry.key,
            tracks: sortTracks(entry.value, TrackSortField.title),
          ),
      ]..sort((a, b) {
        final ap = a.path.trim().isEmpty ? '￿' : a.path.toLowerCase();
        final bp = b.path.trim().isEmpty ? '￿' : b.path.toLowerCase();
        return ap.compareTo(bp);
      });
  return groups;
}

/// Sum of [Track.ms] over [tracks] as a [Duration]. Pure.
Duration totalDuration(List<Track> tracks) {
  var ms = 0;
  for (final t in tracks) {
    if (t.ms > 0) ms += t.ms;
  }
  return Duration(milliseconds: ms);
}

/// Tracks by [artist] (case-insensitive, trimmed), in input order.
List<Track> filterByArtist(List<Track> tracks, String artist) {
  final wanted = artist.trim().toLowerCase();
  return [
    for (final t in tracks)
      if (t.artist.trim().toLowerCase() == wanted) t,
  ];
}

/// Tracks in the album identified by [key] ([albumKeyOf]), album order.
List<Track> tracksForAlbumKey(List<Track> tracks, String key) {
  final mine = [
    for (final t in tracks)
      if (albumKeyOf(t) == key) t,
  ]..sort(compareAlbumOrder);
  return mine;
}

/// Tracks in folder [path] (exact match), in input order.
List<Track> filterByFolder(List<Track> tracks, String path) => [
  for (final t in tracks)
    if (t.folder == path) t,
];

/// Last path segment of [path] for display; empty → empty.
String folderBasename(String path) {
  if (path.isEmpty) return '';
  final trimmed = path.endsWith('/')
      ? path.substring(0, path.length - 1)
      : path;
  final slash = trimmed.lastIndexOf('/');
  return slash >= 0 ? trimmed.substring(slash + 1) : trimmed;
}

// ---------------------------------------------------------------------------
// LibraryScreen
// ---------------------------------------------------------------------------

/// The Library tab with its five-section [TabBar].
class LibraryScreen extends ConsumerStatefulWidget {
  const LibraryScreen({super.key});

  @override
  ConsumerState<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends ConsumerState<LibraryScreen>
    with SingleTickerProviderStateMixin {
  static const int _tabTracks = 0;
  static const int _tabPlaylists = 1;

  late final TabController _tabs;
  final TextEditingController _searchController = TextEditingController();
  Timer? _debounce;
  int _searchGeneration = 0;
  List<Track>? _searchResults;
  bool _searching = false;

  TrackSortField _sortField = TrackSortField.title;
  bool _ascending = true;

  // At most one active filter drives the Tracks tab.
  String? _filterArtist;
  String? _filterAlbumKey;
  String? _filterAlbumLabel;
  String? _filterFolder;

  String? _openPlaylist;

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 5, vsync: this);
  }

  @override
  void dispose() {
    _tabs.dispose();
    _searchController.dispose();
    _debounce?.cancel();
    super.dispose();
  }

  // -- search ---------------------------------------------------------------

  void _onSearchChanged(String query) {
    _debounce?.cancel();
    final q = query.trim();
    if (q.isEmpty) {
      setState(() {
        _searchResults = null;
        _searching = false;
      });
      return;
    }
    setState(() => _searching = true);
    final generation = ++_searchGeneration;
    _debounce = Timer(const Duration(milliseconds: 250), () async {
      try {
        final results = await ref
            .read(trackRepositoryProvider)
            .searchFts(q, limit: 200);
        if (!mounted || generation != _searchGeneration) return;
        setState(() {
          _searchResults = results;
          _searching = false;
        });
      } catch (_) {
        if (!mounted || generation != _searchGeneration) return;
        setState(() {
          _searchResults = const [];
          _searching = false;
        });
      }
    });
  }

  void _clearSearch() {
    _debounce?.cancel();
    _searchController.clear();
    setState(() {
      _searchResults = null;
      _searching = false;
    });
  }

  // -- sort + filters ---------------------------------------------------------

  void _applySort(TrackSortField field) {
    setState(() {
      if (field == _sortField) {
        _ascending = !_ascending;
      } else {
        _sortField = field;
        _ascending = true;
      }
    });
  }

  void _showTracksTab() {
    if (_tabs.index != _tabTracks) _tabs.animateTo(_tabTracks);
  }

  void _filterToAlbum(Track track) {
    setState(() {
      _filterAlbumKey = albumKeyOf(track);
      _filterAlbumLabel = track.album.trim().isNotEmpty
          ? track.album
          : _tr(currentIsArabic(ref), 'Unknown album', 'ألبوم غير معروف');
      _filterArtist = null;
      _filterFolder = null;
    });
    _showTracksTab();
  }

  void _filterToAlbumGroup(AlbumGroup group) {
    setState(() {
      _filterAlbumKey = group.key;
      _filterAlbumLabel = group.title.trim().isNotEmpty
          ? group.title
          : _tr(currentIsArabic(ref), 'Unknown album', 'ألبوم غير معروف');
      _filterArtist = null;
      _filterFolder = null;
    });
    _showTracksTab();
  }

  void _filterToArtist(String artist) {
    setState(() {
      _filterArtist = artist;
      _filterAlbumKey = null;
      _filterAlbumLabel = null;
      _filterFolder = null;
    });
    _showTracksTab();
  }

  void _filterToFolder(String path) {
    setState(() {
      _filterFolder = path;
      _filterArtist = null;
      _filterAlbumKey = null;
      _filterAlbumLabel = null;
    });
    _showTracksTab();
  }

  void _clearFilters() {
    setState(() {
      _filterArtist = null;
      _filterAlbumKey = null;
      _filterAlbumLabel = null;
      _filterFolder = null;
    });
  }

  /// Applies the active filter (if any) to [base], preserving order.
  List<Track> _applyFilter(List<Track> base) {
    if (_filterArtist != null) return filterByArtist(base, _filterArtist!);
    if (_filterAlbumKey != null) {
      return tracksForAlbumKey(base, _filterAlbumKey!);
    }
    if (_filterFolder != null) return filterByFolder(base, _filterFolder!);
    return base;
  }

  String? get _filterLabel {
    if (_filterArtist != null) {
      final name = _filterArtist!.trim().isNotEmpty
          ? _filterArtist!
          : _tr(currentIsArabic(ref), 'Unknown artist', 'فنان غير معروف');
      return '${_tr(currentIsArabic(ref), 'Artist', 'الفنان')}: $name';
    }
    if (_filterAlbumKey != null) {
      return '${_tr(currentIsArabic(ref), 'Album', 'الألبوم')}: '
          '${_filterAlbumLabel ?? ''}';
    }
    if (_filterFolder != null) {
      final label = folderBasename(_filterFolder!).isNotEmpty
          ? folderBasename(_filterFolder!)
          : _tr(currentIsArabic(ref), 'Unknown folder', 'مجلد غير معروف');
      return '${_tr(currentIsArabic(ref), 'Folder', 'المجلد')}: $label';
    }
    return null;
  }

  // -- playlists --------------------------------------------------------------

  Future<void> _createPlaylist() async {
    final arabic = currentIsArabic(ref);
    final shelves = ref.read(shelvesProvider).value ?? const {};
    final name = await showDialog<String>(
      context: context,
      builder: (_) =>
          PlaylistNameDialog(existingNames: shelves.keys, arabic: arabic),
    );
    if (!mounted || name == null) return;
    await saveShelf(ref, name, const []);
    if (!mounted) return;
    setState(() {
      _openPlaylist = name;
      if (_tabs.index != _tabPlaylists) _tabs.animateTo(_tabPlaylists);
    });
    _notice(_tr(arabic, 'Playlist created: $name', 'أُنشئت القائمة: $name'));
  }

  /// Imports an .m3u/.m3u8 file: entries are matched against the
  /// scanned library (path, then basename, then title/artist),
  /// unmatched stream URLs become radio tracks, and the result is
  /// saved as a new playlist.
  Future<void> _importM3u() async {
    final arabic = currentIsArabic(ref);
    final picked = await FilePicker.pickFiles(
      dialogTitle: _tr(arabic, 'Choose M3U playlist', 'اختر قائمة M3U'),
      type: FileType.custom,
      allowedExtensions: const ['m3u', 'm3u8', 'txt'],
    );
    if (picked.isEmpty || !mounted) return;
    final file = picked.first;
    final bytes = await file.readAsBytes();
    if (!mounted) return;
    if (bytes.isEmpty) {
      _notice(
        _tr(
          arabic,
          'Could not read the selected playlist file',
          'تعذّرت قراءة ملف القائمة المحدد',
        ),
      );
      return;
    }
    String content;
    try {
      content = utf8.decode(bytes);
    } catch (_) {
      content = latin1.decode(bytes);
    }
    final playlist = parseM3u(content);
    final library = ref.read(collectionProvider).value ?? const <Track>[];
    final resolved = resolveM3uEntries(playlist.entries, library);
    if (resolved.tracks.isEmpty) {
      _notice(
        _tr(
          arabic,
          'No tracks from this playlist were found in your library',
          'لم يتم العثور على مقاطع من هذه القائمة في مكتبتك',
        ),
      );
      return;
    }
    final shelves = ref.read(shelvesProvider).value ?? const {};
    final taken = {for (final key in shelves.keys) key.toLowerCase()};
    var name = m3uPlaylistName(file.name, playlist.title);
    var candidate = name;
    var suffix = 2;
    while (taken.contains(candidate.toLowerCase())) {
      candidate = '$name (${suffix++})';
    }
    await saveShelf(ref, candidate, resolved.tracks);
    if (!mounted) return;
    setState(() {
      _openPlaylist = candidate;
      if (_tabs.index != _tabPlaylists) _tabs.animateTo(_tabPlaylists);
    });
    _notice(
      _tr(
        arabic,
        'Imported ${resolved.tracks.length} tracks into $candidate'
            '${resolved.skipped > 0 ? ' (${resolved.skipped} skipped)' : ''}',
        'تم استيراد ${resolved.tracks.length} مقطعاً إلى $candidate'
            '${resolved.skipped > 0 ? ' (تم تخطي ${resolved.skipped})' : ''}',
      ),
    );
  }

  Future<void> _deletePlaylist(String name) async {
    final arabic = currentIsArabic(ref);
    final label = shelfDisplayName(name, arabic: arabic);
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(_tr(arabic, 'Delete playlist?', 'حذف القائمة؟')),
        content: Text(
          _tr(
            arabic,
            'Delete “$label”? Your tracks are not deleted.',
            'حذف «$label»؟ لن تُحذف مقاطعك.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(_tr(arabic, 'Cancel', 'إلغاء')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(_tr(arabic, 'Delete', 'حذف')),
          ),
        ],
      ),
    );
    if (!mounted || ok != true) return;
    await deleteShelf(ref, name);
    if (!mounted) return;
    setState(() {
      if (_openPlaylist == name) _openPlaylist = null;
    });
    _notice(_tr(arabic, 'Playlist deleted', 'حُذفت القائمة'));
  }

  Future<void> _removeFromPlaylist(String name, Track track) async {
    final arabic = currentIsArabic(ref);
    final shelves = ref.read(shelvesProvider).value ?? const {};
    final current = shelves[name] ?? const <Track>[];
    final updated = [
      for (final t in current)
        if (t.id != track.id) t,
    ];
    await saveShelf(ref, name, updated);
    if (!mounted) return;
    _notice(
      _tr(
        arabic,
        'Removed from ${shelfDisplayName(name, arabic: arabic)}',
        'أُزيل من ${shelfDisplayName(name, arabic: arabic)}',
      ),
    );
  }

  void _notice(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  // -- build ------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = theme.extension<SonataTokens>() ?? SonataTokens.standard;
    final settings =
        ref.watch(settingsProvider).value ?? SettingsState.fallback;
    final arabic = isArabicLocaleValue(settings.locale);
    final gridExtent = settings.profile.layout.gridExtent;

    final collection = ref.watch(collectionProvider);
    final tracks = collection.value ?? const <Track>[];
    final shelves = ref.watch(shelvesProvider).value ?? const {};

    final tabLabels = [
      _tr(arabic, 'Tracks', 'مقاطع'),
      _tr(arabic, 'Playlists', 'قوائم'),
      _tr(arabic, 'Albums', 'ألبومات'),
      _tr(arabic, 'Artists', 'فنانون'),
      _tr(arabic, 'Folders', 'مجلدات'),
    ];

    return Scaffold(
      appBar: AppBar(
        title: Text(_tr(arabic, 'Library', 'المكتبة')),
        actions: [
          IconButton(
            tooltip: _tr(arabic, 'New playlist', 'قائمة جديدة'),
            onPressed: _createPlaylist,
            icon: const Icon(Icons.playlist_add_rounded),
          ),
          IconButton(
            tooltip: _tr(arabic, 'Import M3U playlist', 'استيراد قائمة M3U'),
            onPressed: _importM3u,
            icon: const Icon(Icons.upload_file_rounded),
          ),
          IconButton(
            tooltip: _tr(arabic, 'Scan library', 'مسح المكتبة'),
            onPressed: () => ref.read(collectionProvider.notifier).scan(),
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      // One-handed: the tab strip lives in the bottom thumb cluster
      // (above each tab's own bottom search/sort cluster), not in
      // the top app bar.
      body: Column(
        children: [
          Expanded(
            child: TabBarView(
              controller: _tabs,
              children: [
                _buildTracksTab(tracks, collection.isLoading, arabic, tokens),
                _buildPlaylistsTab(shelves, arabic, tokens),
                _buildAlbumsTab(tracks, arabic, tokens, gridExtent),
                _buildArtistsTab(tracks, arabic, tokens),
                _buildFoldersTab(tracks, arabic, tokens),
              ],
            ),
          ),
          Material(
            color: Theme.of(context).colorScheme.surfaceContainer,
            child: TabBar(
              controller: _tabs,
              isScrollable: true,
              tabAlignment: TabAlignment.start,
              tabs: [for (final label in tabLabels) Tab(text: label)],
            ),
          ),
        ],
      ),
    );
  }

  // -- Tracks tab -------------------------------------------------------------

  Widget _buildTracksTab(
    List<Track> tracks,
    bool loading,
    bool arabic,
    SonataTokens tokens,
  ) {
    final base = _searchResults ?? tracks;
    final visible = sortTracks(
      _applyFilter(base),
      _sortField,
      ascending: _ascending,
    );
    final filterLabel = _filterLabel;
    final activeQuery = _searchController.text.trim();

    final Widget body;
    if (_searching && _searchResults == null) {
      body = const Center(child: CircularProgressIndicator());
    } else if (visible.isEmpty) {
      body = _emptyState(
        tokens: tokens,
        arabic: arabic,
        icon: Icons.search_off_rounded,
        title: activeQuery.isNotEmpty
            ? _tr(arabic, 'No results', 'لا نتائج')
            : _tr(arabic, 'No tracks found', 'لا توجد مقاطع'),
        subtitle: activeQuery.isNotEmpty
            ? _tr(
                arabic,
                'Nothing matches “$activeQuery”.',
                'لا شيء يطابق «$activeQuery».',
              )
            : _tr(
                arabic,
                'Scan your device or clear the search.',
                'امسح جهازك أو امسح البحث.',
              ),
        showScan: tracks.isEmpty && _searchResults == null,
      );
    } else {
      body = RefreshIndicator(
        onRefresh: () => ref.read(collectionProvider.notifier).scan(),
        child: ListView.builder(
          physics: const AlwaysScrollableScrollPhysics(),
          itemCount: visible.length,
          itemBuilder: (context, i) => SongTile(
            track: visible[i],
            tracks: visible,
            index: i,
            onGoToAlbum: _filterToAlbum,
            onGoToArtist: (t) => _filterToArtist(t.artist),
          ),
        ),
      );
    }

    return Column(
      children: [
        if (filterLabel != null)
          Padding(
            padding: EdgeInsetsDirectional.only(
              start: tokens.spacingMd,
              bottom: tokens.spacingSm,
            ),
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: InputChip(
                label: Text(filterLabel),
                onDeleted: _clearFilters,
              ),
            ),
          ),
        if (loading && tracks.isEmpty && _searchResults == null)
          const Expanded(child: Center(child: CircularProgressIndicator()))
        else
          Expanded(child: body),
        Padding(
          padding: EdgeInsetsDirectional.fromSTEB(
            tokens.spacingMd,
            tokens.spacingXs,
            tokens.spacingXs,
            tokens.spacingSm,
          ),
          child: Row(
            children: [
              PopupMenuButton<TrackSortField>(
                tooltip: _tr(arabic, 'Sort', 'فرز'),
                onSelected: _applySort,
                itemBuilder: (context) => [
                  for (final field in TrackSortField.values)
                    PopupMenuItem(
                      value: field,
                      child: Row(
                        children: [
                          SizedBox(
                            width: 24,
                            child: field == _sortField
                                ? const Icon(Icons.check_rounded, size: 18)
                                : null,
                          ),
                          Text(sortFieldLabel(field, arabic: arabic)),
                          if (field == _sortField) ...[
                            const SizedBox(width: 6),
                            Icon(
                              _ascending
                                  ? Icons.arrow_upward_rounded
                                  : Icons.arrow_downward_rounded,
                              size: 16,
                            ),
                          ],
                        ],
                      ),
                    ),
                ],
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.sort_rounded, size: 20),
                    SizedBox(width: tokens.spacingXs),
                    Text(
                      '${_tr(arabic, 'Sort', 'فرز')}: '
                      '${sortFieldLabel(_sortField, arabic: arabic)}',
                    ),
                    const Icon(Icons.arrow_drop_down_rounded),
                  ],
                ),
              ),
              const Spacer(),
              Text(
                '${visible.length} ${_tr(arabic, 'tracks', 'مقطع')}',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
              SizedBox(width: tokens.spacingSm),
            ],
          ),
        ),
        Padding(
          padding: EdgeInsetsDirectional.fromSTEB(
            tokens.spacingMd,
            tokens.spacingSm,
            tokens.spacingMd,
            tokens.spacingXs,
          ),
          child: TextField(
            controller: _searchController,
            onChanged: _onSearchChanged,
            decoration: InputDecoration(
              prefixIcon: const Icon(Icons.search_rounded),
              hintText: _tr(arabic, 'Search your library', 'ابحث في مكتبتك'),
              suffixIcon: activeQuery.isEmpty
                  ? null
                  : IconButton(
                      tooltip: _tr(arabic, 'Clear search', 'مسح البحث'),
                      onPressed: _clearSearch,
                      icon: const Icon(Icons.close_rounded),
                    ),
            ),
          ),
        ),
      ],
    );
  }

  // -- Playlists tab ----------------------------------------------------------

  Widget _buildPlaylistsTab(
    Map<String, List<Track>> shelves,
    bool arabic,
    SonataTokens tokens,
  ) {
    final openName = _openPlaylist;
    if (openName != null) {
      final openTracks = shelves[openName];
      if (openTracks != null) {
        return _buildPlaylistDetail(openName, openTracks, arabic, tokens);
      }
      // Shelf vanished underneath us (deleted elsewhere): fall back.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _openPlaylist == openName) {
          setState(() => _openPlaylist = null);
        }
      });
    }

    final entries =
        [
          for (final e in shelves.entries)
            if (e.key.toLowerCase() != kSessionList.toLowerCase()) e,
        ]..sort((a, b) {
          final aLikes = a.key.toLowerCase() == kLikesList.toLowerCase();
          final bLikes = b.key.toLowerCase() == kLikesList.toLowerCase();
          if (aLikes != bLikes) return aLikes ? -1 : 1;
          return a.key.toLowerCase().compareTo(b.key.toLowerCase());
        });

    if (entries.isEmpty) {
      return _emptyState(
        tokens: tokens,
        arabic: arabic,
        icon: Icons.queue_music_rounded,
        title: _tr(arabic, 'No playlists yet', 'لا قوائم بعد'),
        subtitle: _tr(
          arabic,
          'Create a playlist to start collecting tracks.',
          'أنشئ قائمة للبدء بجمع المقاطع.',
        ),
        action: FilledButton.icon(
          onPressed: _createPlaylist,
          icon: const Icon(Icons.playlist_add_rounded),
          label: Text(_tr(arabic, 'New playlist', 'قائمة جديدة')),
        ),
      );
    }

    return ListView.builder(
      padding: EdgeInsets.only(bottom: tokens.spacingMd),
      itemCount: entries.length,
      itemBuilder: (context, i) {
        final entry = entries[i];
        final name = entry.key;
        final shelfTracks = entry.value;
        final isReserved =
            name.toLowerCase() == kLikesList.toLowerCase() ||
            name.toLowerCase() == kSessionList.toLowerCase();
        final total = totalDuration(shelfTracks);
        final subtitleParts = <String>[
          '${shelfTracks.length} ${_tr(arabic, 'tracks', 'مقطع')}',
          if (total > Duration.zero) clock(total),
        ];
        return ListTile(
          leading: shelfTracks.isNotEmpty
              ? Cover(track: shelfTracks.first, size: 48)
              : Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.surfaceContainer,
                    borderRadius: BorderRadius.circular(tokens.artworkRadius),
                  ),
                  child: const Icon(Icons.queue_music_rounded),
                ),
          title: Text(
            shelfDisplayName(name, arabic: arabic),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Text(
            subtitleParts.join(' · '),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: isReserved
              ? null
              : IconButton(
                  tooltip: _tr(arabic, 'Delete playlist', 'حذف القائمة'),
                  onPressed: () => _deletePlaylist(name),
                  icon: const Icon(Icons.delete_outline_rounded),
                ),
          onTap: () => setState(() => _openPlaylist = name),
        );
      },
    );
  }

  Widget _buildPlaylistDetail(
    String name,
    List<Track> shelfTracks,
    bool arabic,
    SonataTokens tokens,
  ) {
    final theme = Theme.of(context);
    final label = shelfDisplayName(name, arabic: arabic);
    final total = totalDuration(shelfTracks);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: EdgeInsetsDirectional.fromSTEB(
            tokens.spacingXs,
            tokens.spacingSm,
            tokens.spacingMd,
            tokens.spacingSm,
          ),
          child: Row(
            children: [
              IconButton(
                tooltip: _tr(arabic, 'Back to playlists', 'عودة إلى القوائم'),
                onPressed: () => setState(() => _openPlaylist = null),
                icon: const Icon(Icons.arrow_back_rounded),
              ),
              if (shelfTracks.isNotEmpty)
                Cover(track: shelfTracks.first, size: 56),
              SizedBox(width: tokens.spacingSm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      style: theme.textTheme.titleLarge,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      [
                        '${shelfTracks.length} ${_tr(arabic, 'tracks', 'مقطع')}',
                        if (total > Duration.zero) clock(total),
                      ].join(' · '),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: EdgeInsetsDirectional.fromSTEB(
            tokens.spacingMd,
            0,
            tokens.spacingMd,
            tokens.spacingSm,
          ),
          child: Row(
            children: [
              FilledButton.icon(
                onPressed: shelfTracks.isEmpty
                    ? null
                    : () => playTrackAt(ref, shelfTracks, 0, origin: name),
                icon: const Icon(Icons.play_arrow_rounded),
                label: Text(_tr(arabic, 'Play', 'تشغيل')),
              ),
              SizedBox(width: tokens.spacingSm),
              OutlinedButton.icon(
                onPressed: shelfTracks.isEmpty
                    ? null
                    : () {
                        final shuffled = [...shelfTracks]..shuffle(Random());
                        playTrackAt(ref, shuffled, 0, origin: name);
                      },
                icon: const Icon(Icons.shuffle_rounded),
                label: Text(_tr(arabic, 'Shuffle', 'خلط')),
              ),
            ],
          ),
        ),
        Expanded(
          child: shelfTracks.isEmpty
              ? _emptyState(
                  tokens: tokens,
                  arabic: arabic,
                  icon: Icons.music_off_rounded,
                  title: _tr(arabic, 'No tracks yet', 'لا مقاطع بعد'),
                  subtitle: _tr(
                    arabic,
                    'Add tracks from the library with “Add to playlist”.',
                    'أضف مقاطع من المكتبة عبر «إضافة إلى قائمة».',
                  ),
                )
              : ListView.builder(
                  itemCount: shelfTracks.length,
                  itemBuilder: (context, i) => SongTile(
                    track: shelfTracks[i],
                    tracks: shelfTracks,
                    index: i,
                    origin: name,
                    onGoToAlbum: _filterToAlbum,
                    onGoToArtist: (t) => _filterToArtist(t.artist),
                    trailing: IconButton(
                      tooltip: _tr(
                        arabic,
                        'Remove from playlist',
                        'إزالة من القائمة',
                      ),
                      onPressed: () =>
                          _removeFromPlaylist(name, shelfTracks[i]),
                      icon: const Icon(Icons.remove_circle_outline_rounded),
                    ),
                  ),
                ),
        ),
      ],
    );
  }

  // -- Albums tab -------------------------------------------------------------

  Widget _buildAlbumsTab(
    List<Track> tracks,
    bool arabic,
    SonataTokens tokens,
    double gridExtent,
  ) {
    if (tracks.isEmpty) {
      return _emptyState(
        tokens: tokens,
        arabic: arabic,
        icon: Icons.album_rounded,
        title: _tr(arabic, 'No albums yet', 'لا ألبومات بعد'),
        subtitle: _tr(
          arabic,
          'Scan your device to group music into albums.',
          'امسح جهازك لتجميع الموسيقى في ألبومات.',
        ),
        showScan: true,
      );
    }
    final groups = groupAlbums(tracks);
    final theme = Theme.of(context);
    return GridView.builder(
      padding: EdgeInsets.all(tokens.spacingMd),
      gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: gridExtent,
        mainAxisSpacing: tokens.spacingMd,
        crossAxisSpacing: tokens.spacingMd,
        childAspectRatio: 0.78,
      ),
      itemCount: groups.length,
      itemBuilder: (context, i) {
        final group = groups[i];
        final meta = [
          if (group.artist.trim().isNotEmpty) group.artist,
          if (group.year > 0) '${group.year}',
          '${group.tracks.length} ${_tr(arabic, 'tracks', 'مقطع')}',
        ].join(' · ');
        return InkWell(
          onTap: () => _filterToAlbumGroup(group),
          borderRadius: BorderRadius.circular(tokens.artworkRadius),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Cover(track: group.representative, size: gridExtent),
              SizedBox(height: tokens.spacingXs),
              Text(
                group.title.trim().isNotEmpty
                    ? group.title
                    : _tr(arabic, 'Unknown album', 'ألبوم غير معروف'),
                style: theme.textTheme.titleSmall,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              Text(
                meta,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        );
      },
    );
  }

  // -- Artists tab --------------------------------------------------------------

  Widget _buildArtistsTab(
    List<Track> tracks,
    bool arabic,
    SonataTokens tokens,
  ) {
    if (tracks.isEmpty) {
      return _emptyState(
        tokens: tokens,
        arabic: arabic,
        icon: Icons.person_rounded,
        title: _tr(arabic, 'No artists yet', 'لا فنانين بعد'),
        subtitle: _tr(
          arabic,
          'Scan your device to browse by artist.',
          'امسح جهازك للتصفح حسب الفنان.',
        ),
        showScan: true,
      );
    }
    final groups = groupArtists(tracks);
    final theme = Theme.of(context);
    return ListView.builder(
      itemCount: groups.length,
      itemBuilder: (context, i) {
        final group = groups[i];
        final albumCount = {for (final t in group.tracks) albumKeyOf(t)}.length;
        final displayName = group.name.trim().isNotEmpty
            ? group.name
            : _tr(arabic, 'Unknown artist', 'فنان غير معروف');
        final initial = group.name.trim().isNotEmpty
            ? group.name.trim()[0].toUpperCase()
            : '?';
        return ListTile(
          leading: CircleAvatar(child: Text(initial)),
          title: Text(
            displayName,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Text(
            '${group.tracks.length} ${_tr(arabic, 'tracks', 'مقطع')}'
            ' · $albumCount ${_tr(arabic, 'albums', 'ألبوم')}',
            style: theme.textTheme.bodySmall,
          ),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () => _filterToArtist(group.name),
        );
      },
    );
  }

  // -- Folders tab --------------------------------------------------------------

  Widget _buildFoldersTab(
    List<Track> tracks,
    bool arabic,
    SonataTokens tokens,
  ) {
    if (tracks.isEmpty) {
      return _emptyState(
        tokens: tokens,
        arabic: arabic,
        icon: Icons.folder_rounded,
        title: _tr(arabic, 'No folders yet', 'لا مجلدات بعد'),
        subtitle: _tr(
          arabic,
          'Scan your device to browse by folder.',
          'امسح جهازك للتصفح حسب المجلد.',
        ),
        showScan: true,
      );
    }
    final groups = groupFolders(tracks);
    return ListView.builder(
      itemCount: groups.length,
      itemBuilder: (context, i) {
        final group = groups[i];
        final basename = folderBasename(group.path);
        final title = basename.isNotEmpty
            ? basename
            : _tr(arabic, 'Unknown folder', 'مجلد غير معروف');
        final subtitleParts = <String>[
          if (group.path.isNotEmpty) group.path,
          '${group.tracks.length} ${_tr(arabic, 'tracks', 'مقطع')}',
        ];
        return ListTile(
          leading: const Icon(Icons.folder_rounded),
          title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: Text(
            subtitleParts.join(' · '),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () => _filterToFolder(group.path),
        );
      },
    );
  }

  // -- shared -------------------------------------------------------------------

  Widget _emptyState({
    required SonataTokens tokens,
    required bool arabic,
    required IconData icon,
    required String title,
    required String subtitle,
    Widget? action,
    bool showScan = false,
  }) {
    final theme = Theme.of(context);
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      children: [
        SizedBox(height: tokens.spacingXl),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: tokens.spacingLg),
          child: Column(
            children: [
              Icon(icon, size: 56, color: theme.colorScheme.onSurfaceVariant),
              SizedBox(height: tokens.spacingMd),
              Text(
                title,
                style: theme.textTheme.titleLarge,
                textAlign: TextAlign.center,
              ),
              SizedBox(height: tokens.spacingXs),
              Text(
                subtitle,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                textAlign: TextAlign.center,
              ),
              if (action != null || showScan) ...[
                SizedBox(height: tokens.spacingMd),
                if (action != null)
                  action
                else
                  FilledButton.icon(
                    onPressed: () =>
                        ref.read(collectionProvider.notifier).scan(),
                    icon: const Icon(Icons.refresh_rounded),
                    label: Text(_tr(arabic, 'Scan library', 'مسح المكتبة')),
                  ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}
