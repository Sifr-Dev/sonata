/// Rebuilt Library: tabs + sort + search anchored in the bottom
/// thumb cluster; track rows use the shared SongTile (configurable
/// swipes); albums/artists/folders/playlists as simple lists.
library;

// Stock material import pinned by docs/DESIGN.md.
// ignore_for_file: deprecated_member_use
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/providers.dart';
import '../core/theme/sonata_tokens.dart';
import '../domain/track.dart';
import 'app.dart' show isArabicLocale;
import 'cover.dart';
import 'track_tile.dart';

String _tr(bool arabic, String en, String ar) => arabic ? ar : en;

/// Sort fields for the tracks tab.
enum TrackSortField { title, artist, album, year, duration, dateAdded }

String sortFieldLabel(TrackSortField f, {required bool arabic}) => switch (f) {
  TrackSortField.title => arabic ? 'العنوان' : 'Title',
  TrackSortField.artist => arabic ? 'الفنان' : 'Artist',
  TrackSortField.album => arabic ? 'الألبوم' : 'Album',
  TrackSortField.year => arabic ? 'السنة' : 'Year',
  TrackSortField.duration => arabic ? 'المدة' : 'Duration',
  TrackSortField.dateAdded => arabic ? 'تاريخ الإضافة' : 'Date added',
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
  TrackSortField.dateAdded => a.modifiedMs.compareTo(b.modifiedMs),
};

/// Compares [a] and [b] by [field]; ties break by title, artist, id
/// (always ascending, so direction flips only the primary key).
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

/// Sorts [tracks] by [field]/[ascending]. Pure; new list.
List<Track> sortTracks(
  List<Track> tracks,
  TrackSortField field, {
  bool ascending = true,
}) {
  final out = [...tracks]
    ..sort((a, b) => compareTracks(a, b, field, ascending: ascending));
  return out;
}

/// One album bucket: tracks sharing an [albumKeyOf] key.
class AlbumGroup {
  const AlbumGroup({
    required this.key,
    required this.title,
    required this.artist,
    required this.tracks,
  });

  final String key;
  final String title;
  final String artist;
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

/// Groups [tracks] into albums, ordered by title then artist.
/// Pure.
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

/// One artist bucket (case-insensitive grouping).
class ArtistGroup {
  const ArtistGroup({required this.name, required this.tracks});

  final String name;
  final List<Track> tracks;
}

/// Groups [tracks] by artist (case-insensitive), unknown last. Pure.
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

  final String path;
  final List<Track> tracks;
}

/// Groups [tracks] by folder, ordered by path (unknown last). Pure.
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

/// Tracks by [artist] (case-insensitive, trimmed), input order.
List<Track> filterByArtist(List<Track> tracks, String artist) {
  final wanted = artist.trim().toLowerCase();
  return [
    for (final t in tracks)
      if (t.artist.trim().toLowerCase() == wanted) t,
  ];
}

/// Tracks in the album identified by [key], album order.
List<Track> tracksForAlbumKey(List<Track> tracks, String key) {
  final mine = [
    for (final t in tracks)
      if (albumKeyOf(t) == key) t,
  ]..sort(compareAlbumOrder);
  return mine;
}

/// Tracks in folder [path] (exact match), input order.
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

class LibraryView extends ConsumerStatefulWidget {
  const LibraryView({super.key});

  @override
  ConsumerState<LibraryView> createState() => _LibraryViewState();
}

class _LibraryViewState extends ConsumerState<LibraryView>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: 5, vsync: this);
  final TextEditingController _searchController = TextEditingController();
  TrackSortField _sortField = TrackSortField.title;
  bool _ascending = true;
  String? _filterLabel;
  bool Function(Track)? _filterTest;
  String? _openPlaylist;

  @override
  void dispose() {
    _tabs.dispose();
    _searchController.dispose();
    super.dispose();
  }

  List<Track> _applyFilter(List<Track> tracks) {
    var out = tracks;
    final test = _filterTest;
    if (test != null) out = out.where(test).toList();
    final q = _searchController.text.trim().toLowerCase();
    if (q.isNotEmpty) {
      out = out
          .where(
            (t) =>
                t.title.toLowerCase().contains(q) ||
                t.artist.toLowerCase().contains(q) ||
                t.album.toLowerCase().contains(q),
          )
          .toList();
    }
    return out;
  }

  void _filterToAlbum(Track seed) {
    final key = albumKeyOf(seed);
    setState(() {
      _filterLabel = seed.album.isNotEmpty ? seed.album : seed.title;
      _filterTest = (t) => albumKeyOf(t) == key;
    });
    _tabs.animateTo(0);
  }

  void _filterToArtist(String artist) {
    setState(() {
      _filterLabel = artist;
      _filterTest = (t) => t.artist == artist;
    });
    _tabs.animateTo(0);
  }

  void _clearFilters() {
    setState(() {
      _filterLabel = null;
      _filterTest = null;
    });
    _searchController.clear();
  }

  void _applySort(TrackSortField f) {
    setState(() {
      if (f == _sortField) {
        _ascending = !_ascending;
      } else {
        _sortField = f;
        _ascending = true;
      }
    });
  }

  Future<void> _createPlaylist() async {
    final arabic = isArabicLocale(ref.read(settingsProvider).value?.locale);
    final name = await showDialog<String>(
      context: context,
      builder: (_) => PlaylistNameDialog(
        existingNames: (ref.read(shelvesProvider).value ?? const {}).keys,
        arabic: arabic,
      ),
    );
    if (name == null || !mounted) return;
    await saveShelf(ref, name, const []);
    if (mounted) setState(() => _openPlaylist = name);
  }

  Future<void> _importM3u() async {
    final arabic = isArabicLocale(ref.read(settingsProvider).value?.locale);
    final picked = await FilePicker.pickFiles(
      dialogTitle: _tr(arabic, 'Choose M3U playlist', 'اختر قائمة M3U'),
      type: FileType.custom,
      allowedExtensions: const ['m3u', 'm3u8', 'txt'],
    );
    if (picked.isEmpty || !mounted) return;
    final bytes = await picked.first.readAsBytes();
    if (!mounted) return;
    final text = String.fromCharCodes(bytes);
    final tracks = ref.read(collectionProvider).value ?? const <Track>[];
    final byPath = <String, Track>{
      for (final t in tracks)
        if (t.path.isNotEmpty) t.path: t,
    };
    final matched = <Track>[];
    for (final raw in text.split('\n')) {
      final line = raw.trim();
      if (line.isEmpty || line.startsWith('#')) continue;
      final hit = byPath[line];
      if (hit != null) matched.add(hit);
    }
    if (!mounted) return;
    final name = await showDialog<String>(
      context: context,
      builder: (_) => PlaylistNameDialog(
        existingNames: (ref.read(shelvesProvider).value ?? const {}).keys,
        arabic: arabic,
      ),
    );
    if (name == null || !mounted) return;
    await saveShelf(ref, name, matched);
    if (mounted) {
      setState(() => _openPlaylist = name);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _tr(
              arabic,
              'Imported ${matched.length} tracks',
              'تم استيراد ${matched.length} مقطع',
            ),
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = theme.extension<SonataTokens>() ?? SonataTokens.standard;
    final settings =
        ref.watch(settingsProvider).value ?? SettingsState.fallback;
    final arabic = isArabicLocale(settings.locale);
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
      appBar: AppBar(title: Text(_tr(arabic, 'Library', 'المكتبة'))),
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
          // Bottom thumb cluster: tabs → sort → search.
          Material(
            color: theme.colorScheme.surfaceContainer,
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

  Widget _buildTracksTab(
    List<Track> tracks,
    bool loading,
    bool arabic,
    SonataTokens tokens,
  ) {
    final visible = sortTracks(
      _applyFilter(tracks),
      _sortField,
      ascending: _ascending,
    );
    final query = _searchController.text.trim();

    final Widget body;
    if (loading && tracks.isEmpty) {
      body = const Center(child: CircularProgressIndicator());
    } else if (visible.isEmpty) {
      body = Center(
        child: Padding(
          padding: EdgeInsets.all(tokens.spacingLg),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.search_off_rounded,
                size: 56,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
              SizedBox(height: tokens.spacingSm),
              Text(
                query.isNotEmpty
                    ? _tr(arabic, 'No results', 'لا نتائج')
                    : _tr(arabic, 'No tracks found', 'لا توجد مقاطع'),
                style: Theme.of(context).textTheme.titleMedium,
                textAlign: TextAlign.center,
              ),
              SizedBox(height: tokens.spacingXs),
              Text(
                query.isNotEmpty
                    ? _tr(
                        arabic,
                        'Nothing matches “$query”.',
                        'لا شيء يطابق «$query».',
                      )
                    : _tr(
                        arabic,
                        'Scan your device or clear the search.',
                        'امسح جهازك أو امسح البحث.',
                      ),
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
                textAlign: TextAlign.center,
              ),
              if (tracks.isEmpty) ...[
                SizedBox(height: tokens.spacingMd),
                FilledButton.icon(
                  onPressed: () => ref.read(collectionProvider.notifier).scan(),
                  icon: const Icon(Icons.refresh_rounded),
                  label: Text(_tr(arabic, 'Scan library', 'مسح المكتبة')),
                ),
              ],
            ],
          ),
        ),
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
        if (_filterLabel != null)
          Padding(
            padding: EdgeInsetsDirectional.only(
              start: tokens.spacingMd,
              top: tokens.spacingSm,
            ),
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: InputChip(
                label: Text(_filterLabel!),
                onDeleted: _clearFilters,
              ),
            ),
          ),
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
                    Flexible(
                      child: Text(
                        '${_tr(arabic, 'Sort', 'فرز')}: ${sortFieldLabel(_sortField, arabic: arabic)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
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
            tokens.spacingXs,
            tokens.spacingMd,
            0,
          ),
          child: Row(
            children: [
              TextButton.icon(
                style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                onPressed: _createPlaylist,
                icon: const Icon(Icons.playlist_add_rounded),
                label: Text(_tr(arabic, 'New', 'جديد')),
              ),
              TextButton.icon(
                style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                onPressed: _importM3u,
                icon: const Icon(Icons.upload_file_rounded),
                label: Text(_tr(arabic, 'Import', 'استيراد')),
              ),
              const Spacer(),
              IconButton(
                tooltip: _tr(arabic, 'Scan library', 'مسح المكتبة'),
                style: IconButton.styleFrom(minimumSize: const Size(48, 48)),
                onPressed: () => ref.read(collectionProvider.notifier).scan(),
                icon: const Icon(Icons.refresh_rounded),
              ),
            ],
          ),
        ),
        Padding(
          padding: EdgeInsetsDirectional.fromSTEB(
            tokens.spacingMd,
            tokens.spacingXs,
            tokens.spacingMd,
            tokens.spacingSm,
          ),
          child: ValueListenableBuilder<TextEditingValue>(
            valueListenable: _searchController,
            builder: (context, value, _) => TextField(
              controller: _searchController,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search_rounded),
                hintText: _tr(arabic, 'Search your library', 'ابحث في مكتبتك'),
                suffixIcon: value.text.trim().isEmpty
                    ? null
                    : IconButton(
                        tooltip: _tr(arabic, 'Clear search', 'مسح البحث'),
                        onPressed: _clearFilters,
                        icon: const Icon(Icons.close_rounded),
                      ),
              ),
            ),
          ),
        ),
      ],
    );
  }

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
      return Center(
        child: Padding(
          padding: EdgeInsets.all(tokens.spacingLg),
          child: Text(
            _tr(arabic, 'No playlists yet', 'لا قوائم بعد'),
            style: Theme.of(context).textTheme.bodyLarge,
            textAlign: TextAlign.center,
          ),
        ),
      );
    }
    return ListView.builder(
      itemCount: entries.length,
      itemBuilder: (context, i) {
        final entry = entries.elementAt(i);
        final first = entry.value.isEmpty ? null : entry.value.first;
        return ListTile(
          leading: first == null
              ? const Icon(Icons.queue_music_rounded)
              : Cover(track: first, size: 48),
          title: Text(shelfDisplayName(entry.key, arabic: arabic)),
          subtitle: Text(
            '${entry.value.length} ${_tr(arabic, 'tracks', 'مقطع')}',
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => setState(() => _openPlaylist = entry.key),
        );
      },
    );
  }

  Widget _buildPlaylistDetail(
    String name,
    List<Track> tracks,
    bool arabic,
    SonataTokens tokens,
  ) {
    return Column(
      children: [
        ListTile(
          leading: IconButton(
            icon: const Icon(Icons.arrow_back),
            onPressed: () => setState(() => _openPlaylist = null),
          ),
          title: Text(shelfDisplayName(name, arabic: arabic)),
          subtitle: Text('${tracks.length} ${_tr(arabic, 'tracks', 'مقطع')}'),
          trailing: tracks.isEmpty
              ? null
              : FilledButton.icon(
                  onPressed: () => playTrackAt(ref, tracks, 0, origin: name),
                  icon: const Icon(Icons.play_arrow_rounded),
                  label: Text(_tr(arabic, 'Play all', 'تشغيل الكل')),
                ),
        ),
        Expanded(
          child: tracks.isEmpty
              ? Center(
                  child: Text(
                    _tr(arabic, 'No tracks yet', 'لا مقاطع بعد'),
                    style: Theme.of(context).textTheme.bodyLarge,
                  ),
                )
              : ListView.builder(
                  itemCount: tracks.length,
                  itemBuilder: (context, i) => SongTile(
                    track: tracks[i],
                    tracks: tracks,
                    index: i,
                    origin: name,
                    onGoToAlbum: _filterToAlbum,
                    onGoToArtist: (t) => _filterToArtist(t.artist),
                  ),
                ),
        ),
      ],
    );
  }

  Widget _buildAlbumsTab(
    List<Track> tracks,
    bool arabic,
    SonataTokens tokens,
    double gridExtent,
  ) {
    final albums = <String, List<Track>>{};
    for (final t in tracks) {
      albums.putIfAbsent(albumKeyOf(t), () => []).add(t);
    }
    if (albums.isEmpty) {
      return Center(child: Text(_tr(arabic, 'No albums', 'لا ألبومات')));
    }
    final entries = albums.entries.toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    return GridView.builder(
      padding: EdgeInsets.all(tokens.spacingMd),
      gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: gridExtent,
        mainAxisSpacing: tokens.spacingMd,
        crossAxisSpacing: tokens.spacingMd,
        childAspectRatio: 0.82,
      ),
      itemCount: entries.length,
      itemBuilder: (context, i) {
        final list = entries[i].value;
        final first = [...list]..sort(compareAlbumOrder);
        final seed = first.first;
        return InkWell(
          onTap: () => _filterToAlbum(seed),
          borderRadius: BorderRadius.circular(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Cover(track: seed, size: gridExtent),
              SizedBox(height: tokens.spacingXs),
              Text(
                seed.album.isNotEmpty ? seed.album : seed.title,
                style: Theme.of(context).textTheme.titleSmall,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              Text(
                '${seed.albumArtist.isNotEmpty ? seed.albumArtist : seed.artist} · ${list.length}',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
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

  Widget _buildArtistsTab(
    List<Track> tracks,
    bool arabic,
    SonataTokens tokens,
  ) {
    final counts = <String, int>{};
    for (final t in tracks) {
      counts[t.artist] = (counts[t.artist] ?? 0) + 1;
    }
    if (counts.isEmpty) {
      return Center(child: Text(_tr(arabic, 'No artists', 'لا فنانين')));
    }
    final entries = counts.entries.toList()
      ..sort((a, b) => a.key.toLowerCase().compareTo(b.key.toLowerCase()));
    return ListView.builder(
      itemCount: entries.length,
      itemBuilder: (context, i) {
        final e = entries[i];
        return ListTile(
          leading: const CircleAvatar(child: Icon(Icons.person_rounded)),
          title: Text(
            e.key.isEmpty
                ? _tr(arabic, 'Unknown artist', 'فنان غير معروف')
                : e.key,
          ),
          subtitle: Text('${e.value} ${_tr(arabic, 'tracks', 'مقطع')}'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => _filterToArtist(e.key),
        );
      },
    );
  }

  Widget _buildFoldersTab(
    List<Track> tracks,
    bool arabic,
    SonataTokens tokens,
  ) {
    final folders = <String, int>{};
    for (final t in tracks) {
      final f = t.folder.trim().isNotEmpty
          ? t.folder
          : (t.path.contains('/')
                ? t.path.substring(0, t.path.lastIndexOf('/'))
                : '');
      if (f.isEmpty) continue;
      folders[f] = (folders[f] ?? 0) + 1;
    }
    if (folders.isEmpty) {
      return Center(child: Text(_tr(arabic, 'No folders', 'لا مجلدات')));
    }
    final entries = folders.entries.toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    return ListView.builder(
      itemCount: entries.length,
      itemBuilder: (context, i) {
        final e = entries[i];
        return ListTile(
          leading: const Icon(Icons.folder_rounded),
          title: Text(e.key, maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: Text('${e.value} ${_tr(arabic, 'tracks', 'مقطع')}'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () {
            setState(() {
              _filterLabel = e.key.split('/').last;
              _filterTest = (t) =>
                  t.folder == e.key || t.path.startsWith('${e.key}/');
            });
            _tabs.animateTo(0);
          },
        );
      },
    );
  }
}
