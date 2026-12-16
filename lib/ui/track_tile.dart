/// Track row + centralized conductor/shelf actions for the rebuilt
/// front-end. Tap plays in context; two-way configurable swipes
/// (Settings → Library); long-press opens the track menu.
library;

// Stock material import pinned by docs/DESIGN.md.
// ignore_for_file: deprecated_member_use
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../core/providers.dart';
import '../core/profile/sonata_profile.dart';
import '../core/theme/sonata_tokens.dart';
import '../data/downloads/downloader.dart';
import '../domain/swipe_actions.dart';
import '../domain/track.dart';
import '../state.dart' show httpProvider;
import 'control_wheel.dart' show ThumbSide, thumbSideProvider;
import 'cover.dart';

String _tr(bool arabic, String en, String ar) => arabic ? ar : en;

/// Whether [locale] (Locale, code string, or null) denotes Arabic.
bool isArabicLocaleValue(Object? locale) => switch (locale) {
  Locale l => l.languageCode == 'ar',
  String s => s == 'ar' || s.startsWith('ar-') || s.startsWith('ar_'),
  _ => false,
};

bool currentIsArabic(WidgetRef ref) =>
    isArabicLocaleValue(ref.read(settingsProvider).value?.locale);

SonataProfile currentProfile(WidgetRef ref) =>
    ref.read(settingsProvider).value?.profile ?? const SonataProfile();

/// Subtitle for a track row with tile-customization toggles.
String trackSubtitle(
  Track track, {
  bool arabic = false,
  bool includeDuration = true,
  bool includeAlbum = false,
}) {
  final parts = <String>[
    track.artist.trim().isNotEmpty
        ? track.artist
        : _tr(arabic, 'Unknown artist', 'فنان غير معروف'),
    if (includeAlbum && track.album.trim().isNotEmpty) track.album.trim(),
    if (track.isLive)
      _tr(arabic, 'Live', 'مباشر')
    else if (includeDuration && track.ms > 0)
      clockMs(track.ms),
  ];
  return parts.join(' · ');
}

bool isFavouriteTrack(Map<String, List<Track>> shelves, String trackId) {
  for (final entry in shelves.entries) {
    if (entry.key.toLowerCase() == kLikesList.toLowerCase()) {
      return entry.value.any((t) => t.id == trackId);
    }
  }
  return false;
}

/// [current] favourites with [track] toggled (duplicates collapsed).
List<Track> toggledFavourites(List<Track> current, Track track) {
  final seen = <String>{};
  final out = <Track>[];
  var present = false;
  for (final t in current) {
    if (!seen.add(t.id)) continue;
    if (t.id == track.id) {
      present = true;
      continue;
    }
    out.add(t);
  }
  if (!present) out.add(track);
  return out;
}

/// Display name for a shelf: the hearts list reads as "Favourites".
String shelfDisplayName(String name, {bool arabic = false}) =>
    name.toLowerCase() == kLikesList.toLowerCase()
    ? _tr(arabic, 'Favourites', 'المفضلة')
    : name;

/// Grouping key for albums (album-artist|album, case-insensitive).
String albumKeyOf(Track track) {
  final artist = track.albumArtist.trim().isNotEmpty
      ? track.albumArtist
      : track.artist;
  return '${artist.trim().toLowerCase()}|${track.album.trim().toLowerCase()}';
}

/// Ordering inside an album: disc, track number, title.
int compareAlbumOrder(Track a, Track b) {
  final byDisc = a.disc.compareTo(b.disc);
  if (byDisc != 0) return byDisc;
  final byNumber = a.number.compareTo(b.number);
  if (byNumber != 0) return byNumber;
  return a.title.toLowerCase().compareTo(b.title.toLowerCase());
}

/// Tracks sharing [seed]'s album, in album order. Pure.
List<Track> albumTracksOf(List<Track> tracks, Track seed) {
  final key = albumKeyOf(seed);
  final mine = [
    for (final t in tracks)
      if (albumKeyOf(t) == key) t,
  ]..sort(compareAlbumOrder);
  return mine;
}

// ---------------------------------------------------------------------------
// Conductor/shelf action funnel
// ---------------------------------------------------------------------------

void playTrackAt(
  WidgetRef ref,
  List<Track> tracks,
  int index, {
  String? origin,
}) {
  if (tracks.isEmpty || index < 0 || index >= tracks.length) return;
  ref.read(conductorProvider).start(tracks, index, origin: origin);
}

void playNextTrack(WidgetRef ref, Track track) {
  ref.read(conductorProvider).enqueueNext(track);
}

void enqueueTrack(WidgetRef ref, Track track) {
  ref.read(conductorProvider).enqueueLast(track);
}

Future<void> saveShelf(WidgetRef ref, String name, List<Track> tracks) =>
    ref.read(shelvesProvider.notifier).save(name, tracks);

Future<void> deleteShelf(WidgetRef ref, String name) async {
  await ref.read(playlistRepositoryProvider).deleteList(name);
  ref.invalidate(shelvesProvider);
}

Future<void> addTracksToShelf(
  WidgetRef ref,
  String name,
  List<Track> items,
) async {
  final shelves = ref.read(shelvesProvider).value ?? const {};
  final existing = shelves[name] ?? const <Track>[];
  final seen = <String>{for (final t in existing) t.id};
  final merged = [...existing];
  for (final t in items) {
    if (seen.add(t.id)) merged.add(t);
  }
  await saveShelf(ref, name, merged);
}

Future<void> toggleFavourite(WidgetRef ref, Track track) async {
  final shelves = ref.read(shelvesProvider).value ?? const {};
  var current = const <Track>[];
  for (final entry in shelves.entries) {
    if (entry.key.toLowerCase() == kLikesList.toLowerCase()) {
      current = entry.value;
      break;
    }
  }
  await saveShelf(ref, kLikesList, toggledFavourites(current, track));
}

void _notice(BuildContext context, String message) {
  if (!context.mounted) return;
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}

// ---------------------------------------------------------------------------
// Configurable swipe actions
// ---------------------------------------------------------------------------

TileSwipeAction _tileSwipeAction(
  WidgetRef ref,
  String key,
  TileSwipeAction fallback,
) {
  try {
    return TileSwipeAction.fromStored(
      ref.read(prefsProvider).getString(key),
      fallback,
    );
  } catch (_) {
    return fallback;
  }
}

bool tileFavouriteButtonVisible(WidgetRef ref) {
  try {
    return ref
            .read(prefsProvider)
            .getBool(TileCustomizationKeys.showFavouriteButton) ??
        true;
  } catch (_) {
    return true;
  }
}

bool tileShowDuration(WidgetRef ref) {
  try {
    return ref
            .read(prefsProvider)
            .getBool(TileCustomizationKeys.showDuration) ??
        true;
  } catch (_) {
    return true;
  }
}

bool tileShowAlbum(WidgetRef ref) {
  try {
    return ref.read(prefsProvider).getBool(TileCustomizationKeys.showAlbum) ??
        false;
  } catch (_) {
    return false;
  }
}

IconData swipeActionIcon(TileSwipeAction action) => switch (action) {
  TileSwipeAction.none => Icons.block_rounded,
  TileSwipeAction.playNext => Icons.queue_play_next_rounded,
  TileSwipeAction.addToQueue => Icons.queue_music_rounded,
  TileSwipeAction.favourite => Icons.favorite_rounded,
  TileSwipeAction.download => Icons.download_rounded,
};

String swipeActionLabel(TileSwipeAction action, {required bool arabic}) =>
    switch (action) {
      TileSwipeAction.none => _tr(arabic, 'None', 'لا شيء'),
      TileSwipeAction.playNext => _tr(arabic, 'Play next', 'تشغيل تالياً'),
      TileSwipeAction.addToQueue => _tr(
        arabic,
        'Add to queue',
        'إضافة إلى قائمة الانتظار',
      ),
      TileSwipeAction.favourite => _tr(arabic, 'Favourite', 'مفضلة'),
      TileSwipeAction.download => _tr(arabic, 'Download', 'تنزيل'),
    };

Future<void> runTileSwipeAction(
  BuildContext context,
  WidgetRef ref,
  TileSwipeAction action,
  Track track,
  bool arabic,
) async {
  switch (action) {
    case TileSwipeAction.none:
      return;
    case TileSwipeAction.playNext:
      playNextTrack(ref, track);
      _notice(context, _tr(arabic, 'Playing next', 'سيُشغَّل تالياً'));
    case TileSwipeAction.addToQueue:
      enqueueTrack(ref, track);
      _notice(
        context,
        _tr(arabic, 'Added to queue', 'أُضيف إلى قائمة الانتظار'),
      );
    case TileSwipeAction.favourite:
      await toggleFavourite(ref, track);
      if (!context.mounted) return;
      _notice(context, _tr(arabic, 'Favourites updated', 'تم تحديث المفضلة'));
    case TileSwipeAction.download:
      if (track.source == TrackSource.device) {
        _notice(
          context,
          _tr(arabic, 'Already on this device', 'موجود على هذا الجهاز أصلاً'),
        );
        return;
      }
      await downloadTrack(context, ref, track, arabic);
  }
}

// ---------------------------------------------------------------------------
// SongTile
// ---------------------------------------------------------------------------

/// One track row: tap plays in context, configurable two-way
/// swipes, favourite toggle, long-press track menu.
class SongTile extends ConsumerWidget {
  const SongTile({
    super.key,
    required this.track,
    required this.tracks,
    required this.index,
    this.origin,
    this.trailing,
    this.onTap,
    this.onGoToAlbum,
    this.onGoToArtist,
    this.showCover = true,
  });

  final Track track;
  final List<Track> tracks;
  final int index;
  final String? origin;
  final Widget? trailing;
  final VoidCallback? onTap;
  final void Function(Track track)? onGoToAlbum;
  final void Function(Track track)? onGoToArtist;
  final bool showCover;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final tokens = theme.extension<SonataTokens>() ?? SonataTokens.standard;
    final arabic = currentIsArabic(ref);
    ref.watch(playbackProvider);
    final isCurrent = ref.read(conductorProvider).current?.id == track.id;
    final shelves = ref.watch(shelvesProvider).value ?? const {};
    final favourite = isFavouriteTrack(shelves, track.id);

    void openMenu() => showTrackMenu(
      context,
      ref,
      track,
      onGoToAlbum: onGoToAlbum == null ? null : () => onGoToAlbum!(track),
      onGoToArtist: onGoToArtist == null ? null : () => onGoToArtist!(track),
    );

    final row = ListTile(
      contentPadding: EdgeInsetsDirectional.only(
        start: tokens.spacingMd,
        end: tokens.spacingXs,
      ),
      leading: showCover ? Cover(track: track, size: 48) : null,
      selected: isCurrent,
      title: Text(
        track.title.trim().isNotEmpty
            ? track.title
            : _tr(arabic, 'Unknown title', 'عنوان غير معروف'),
        style: theme.textTheme.titleMedium?.copyWith(
          color: isCurrent ? theme.colorScheme.primary : null,
        ),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(
        trackSubtitle(
          track,
          arabic: arabic,
          includeDuration: tileShowDuration(ref),
          includeAlbum: tileShowAlbum(ref),
        ),
        style: theme.textTheme.bodyMedium?.copyWith(
          color: isCurrent
              ? theme.colorScheme.primary
              : theme.colorScheme.onSurfaceVariant,
        ),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      trailing:
          trailing ??
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (tileFavouriteButtonVisible(ref))
                IconButton(
                  tooltip: _tr(arabic, 'Favourite', 'مفضلة'),
                  onPressed: () => toggleFavourite(ref, track),
                  icon: Icon(
                    favourite
                        ? Icons.favorite_rounded
                        : Icons.favorite_border_rounded,
                    color: favourite ? theme.colorScheme.primary : null,
                  ),
                ),
              IconButton(
                tooltip: _tr(arabic, 'Track options', 'خيارات المقطع'),
                onPressed: openMenu,
                icon: const Icon(Icons.more_horiz_rounded),
              ),
            ],
          ),
      onTap: onTap ?? () => playTrackAt(ref, tracks, index, origin: origin),
      onLongPress: openMenu,
    );

    final leftHanded = ref.watch(thumbSideProvider) == ThumbSide.left;
    final configuredStart = _tileSwipeAction(
      ref,
      TileCustomizationKeys.swipeStart,
      TileSwipeDefaults.swipeStart,
    );
    final configuredEnd = _tileSwipeAction(
      ref,
      TileCustomizationKeys.swipeEnd,
      TileSwipeDefaults.swipeEnd,
    );
    // Left-thumb flicks mirror: outward swipe (toward thumb side)
    // takes the end-configured action and vice versa.
    final startAction = leftHanded ? configuredEnd : configuredStart;
    final endAction = leftHanded ? configuredStart : configuredEnd;
    final direction = switch ((startAction, endAction)) {
      (TileSwipeAction.none, TileSwipeAction.none) => DismissDirection.none,
      (_, TileSwipeAction.none) => DismissDirection.startToEnd,
      (TileSwipeAction.none, _) => DismissDirection.endToStart,
      _ => DismissDirection.horizontal,
    };

    Widget swipeBackground(TileSwipeAction action, bool startSide) {
      final color = startSide
          ? theme.colorScheme.primaryContainer
          : theme.colorScheme.secondaryContainer;
      final onColor = startSide
          ? theme.colorScheme.onPrimaryContainer
          : theme.colorScheme.onSecondaryContainer;
      return Container(
        color: color,
        alignment: startSide
            ? AlignmentDirectional.centerStart
            : AlignmentDirectional.centerEnd,
        padding: EdgeInsetsDirectional.only(
          start: startSide ? tokens.spacingMd : 0,
          end: startSide ? 0 : tokens.spacingMd,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!startSide) ...[
              Text(
                swipeActionLabel(action, arabic: arabic),
                style: theme.textTheme.labelLarge?.copyWith(color: onColor),
              ),
              SizedBox(width: tokens.spacingSm),
            ],
            Icon(swipeActionIcon(action), color: onColor),
            if (startSide) ...[
              SizedBox(width: tokens.spacingSm),
              Text(
                swipeActionLabel(action, arabic: arabic),
                style: theme.textTheme.labelLarge?.copyWith(color: onColor),
              ),
            ],
          ],
        ),
      );
    }

    return Dismissible(
      key: ValueKey('${track.id}#$index'),
      direction: direction,
      confirmDismiss: (dir) async {
        await runTileSwipeAction(
          context,
          ref,
          dir == DismissDirection.startToEnd ? startAction : endAction,
          track,
          arabic,
        );
        return false;
      },
      background: swipeBackground(startAction, true),
      secondaryBackground: swipeBackground(endAction, false),
      child: row,
    );
  }
}

// ---------------------------------------------------------------------------
// Track menu, playlist picker, download
// ---------------------------------------------------------------------------

Future<void> showTrackMenu(
  BuildContext context,
  WidgetRef ref,
  Track track, {
  VoidCallback? onGoToAlbum,
  VoidCallback? onGoToArtist,
}) async {
  final arabic = currentIsArabic(ref);
  final choice = await showModalBottomSheet<int>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (sheetContext) => SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Consumer(
              builder: (ctx, menuRef, _) {
                final shelves =
                    menuRef.watch(shelvesProvider).value ?? const {};
                final favourite = isFavouriteTrack(shelves, track.id);
                return ListTile(
                  leading: Cover(track: track, size: 44),
                  title: Text(
                    track.title.trim().isNotEmpty
                        ? track.title
                        : _tr(arabic, 'Unknown title', 'عنوان غير معروف'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    trackSubtitle(track, arabic: arabic),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: IconButton(
                    tooltip: _tr(arabic, 'Favourite', 'مفضلة'),
                    onPressed: () => toggleFavourite(menuRef, track),
                    icon: Icon(
                      favourite
                          ? Icons.favorite_rounded
                          : Icons.favorite_border_rounded,
                      color: favourite
                          ? Theme.of(ctx).colorScheme.primary
                          : null,
                    ),
                  ),
                );
              },
            ),
            const Divider(),
            ListTile(
              leading: const Icon(Icons.queue_play_next_rounded),
              title: Text(_tr(arabic, 'Play next', 'تشغيل تالياً')),
              onTap: () => Navigator.pop(sheetContext, 0),
            ),
            ListTile(
              leading: const Icon(Icons.queue_music_rounded),
              title: Text(
                _tr(arabic, 'Add to queue', 'إضافة إلى قائمة الانتظار'),
              ),
              onTap: () => Navigator.pop(sheetContext, 1),
            ),
            ListTile(
              leading: const Icon(Icons.playlist_add_rounded),
              title: Text(_tr(arabic, 'Add to playlist', 'إضافة إلى قائمة')),
              onTap: () => Navigator.pop(sheetContext, 2),
            ),
            if (onGoToAlbum != null)
              ListTile(
                leading: const Icon(Icons.album_rounded),
                title: Text(_tr(arabic, 'Go to album', 'الانتقال إلى الألبوم')),
                onTap: () => Navigator.pop(sheetContext, 3),
              ),
            if (onGoToArtist != null)
              ListTile(
                leading: const Icon(Icons.person_rounded),
                title: Text(_tr(arabic, 'Go to artist', 'الانتقال إلى الفنان')),
                onTap: () => Navigator.pop(sheetContext, 4),
              ),
            if (track.source != TrackSource.device)
              ListTile(
                leading: const Icon(Icons.download_rounded),
                title: Text(_tr(arabic, 'Download', 'تنزيل')),
                onTap: () => Navigator.pop(sheetContext, 6),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    ),
  );
  if (!context.mounted || choice == null) return;
  switch (choice) {
    case 0:
      playNextTrack(ref, track);
      _notice(context, _tr(arabic, 'Playing next', 'سيُشغَّل تالياً'));
    case 1:
      enqueueTrack(ref, track);
      _notice(
        context,
        _tr(arabic, 'Added to queue', 'أُضيف إلى قائمة الانتظار'),
      );
    case 2:
      await pickPlaylistSheet(context, ref, [track]);
    case 3:
      onGoToAlbum?.call();
    case 4:
      onGoToArtist?.call();
    case 6:
      await downloadTrack(context, ref, track, arabic);
  }
}

/// Downloads [track] (streamed tracks) with a progress dialog,
/// then rescans so the device copy appears in the library.
Future<void> downloadTrack(
  BuildContext context,
  WidgetRef ref,
  Track track,
  bool arabic,
) async {
  final progress = ValueNotifier<double?>(null);
  final service = DownloadService(
    http: ref.read(httpProvider),
    musicDir: () async =>
        await getExternalStorageDirectory() ??
        await getApplicationDocumentsDirectory(),
    youtube: ref.read(conductorProvider).youtube,
  );
  unawaited(
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: Text(_tr(arabic, 'Downloading', 'جارٍ التنزيل')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(track.title, maxLines: 1, overflow: TextOverflow.ellipsis),
            const SizedBox(height: 16),
            ValueListenableBuilder<double?>(
              valueListenable: progress,
              builder: (_, value, _) => LinearProgressIndicator(value: value),
            ),
          ],
        ),
      ),
    ),
  );
  try {
    final result = await service.download(
      track,
      onProgress: (p) => progress.value = p,
    );
    if (!context.mounted) return;
    Navigator.of(context).pop();
    _notice(
      context,
      _tr(
        arabic,
        'Downloaded to ${result.file.path.split('/').reversed.skip(1).first}/${result.file.path.split('/').last}',
        'تم التنزيل',
      ),
    );
    unawaited(ref.read(collectionProvider.notifier).scan());
  } on DownloadException catch (e) {
    if (!context.mounted) return;
    Navigator.of(context).pop();
    _notice(context, e.message);
  } catch (e) {
    if (!context.mounted) return;
    Navigator.of(context).pop();
    _notice(context, '$e');
  } finally {
    progress.dispose();
  }
}

/// Playlist picker sheet for [items] (existing shelves + new).
Future<void> pickPlaylistSheet(
  BuildContext context,
  WidgetRef ref,
  List<Track> items,
) async {
  final arabic = currentIsArabic(ref);
  Map<String, List<Track>> shelves;
  try {
    shelves = await ref.read(shelvesProvider.future);
  } catch (_) {
    shelves = ref.read(shelvesProvider).value ?? const {};
  }
  if (!context.mounted) return;
  final names =
      shelves.keys
          .where(
            (n) =>
                n.toLowerCase() != kLikesList.toLowerCase() &&
                n.toLowerCase() != kSessionList.toLowerCase(),
          )
          .toList()
        ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  final picked = await showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (sheetContext) => SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.playlist_add_rounded),
              title: Text(_tr(arabic, 'New playlist', 'قائمة جديدة')),
              onTap: () => Navigator.pop(sheetContext, ''),
            ),
            const Divider(),
            for (final name in names)
              ListTile(
                leading: const Icon(Icons.queue_music_rounded),
                title: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text(
                  '${shelves[name]?.length ?? 0} '
                  '${_tr(arabic, 'tracks', 'مقطع')}',
                ),
                onTap: () => Navigator.pop(sheetContext, name),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    ),
  );
  if (!context.mounted || picked == null) return;
  var name = picked;
  if (name.isEmpty) {
    final created = await showDialog<String>(
      context: context,
      builder: (_) =>
          PlaylistNameDialog(existingNames: shelves.keys, arabic: arabic),
    );
    if (!context.mounted || created == null) return;
    name = created;
  }
  await addTracksToShelf(ref, name, items);
  if (!context.mounted) return;
  _notice(context, _tr(arabic, 'Saved to $name', 'حُفظ في $name'));
}

/// New-playlist name dialog with validation.
class PlaylistNameDialog extends StatefulWidget {
  const PlaylistNameDialog({
    super.key,
    required this.existingNames,
    required this.arabic,
  });

  final Iterable<String> existingNames;
  final bool arabic;

  @override
  State<PlaylistNameDialog> createState() => _PlaylistNameDialogState();
}

class _PlaylistNameDialogState extends State<PlaylistNameDialog> {
  final _controller = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _controller.text.trim();
    if (name.isEmpty) {
      setState(
        () => _error = _tr(widget.arabic, 'Name is required', 'الاسم مطلوب'),
      );
      return;
    }
    final taken = {for (final n in widget.existingNames) n.toLowerCase()};
    if (taken.contains(name.toLowerCase())) {
      setState(
        () => _error = _tr(
          widget.arabic,
          'A playlist with this name exists',
          'توجد قائمة بهذا الاسم',
        ),
      );
      return;
    }
    Navigator.pop(context, name);
  }

  @override
  Widget build(BuildContext context) {
    final arabic = widget.arabic;
    return AlertDialog(
      title: Text(_tr(arabic, 'New playlist', 'قائمة جديدة')),
      content: TextField(
        controller: _controller,
        autofocus: true,
        decoration: InputDecoration(
          labelText: _tr(arabic, 'Playlist name', 'اسم القائمة'),
          errorText: _error,
        ),
        onSubmitted: (_) => _submit(),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(_tr(arabic, 'Cancel', 'إلغاء')),
        ),
        FilledButton(
          onPressed: _submit,
          child: Text(_tr(arabic, 'Create', 'إنشاء')),
        ),
      ],
    );
  }
}
