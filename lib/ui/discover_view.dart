/// Rebuilt Discover: source chips (YouTube / Archive / Radio /
/// Server), per-source search, infinite scroll for catalog feeds,
/// loading/error/empty states with retry.
library;

// Stock material import pinned by docs/DESIGN.md.
// ignore_for_file: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/errors.dart';
import '../core/providers.dart';
import '../data/catalog/catalog.dart' as catalog;
import '../data/youtube/youtube_client.dart';
import '../domain/track.dart';
import '../state.dart' show catalogProvider, httpProvider;
import 'app.dart' show isArabicLocale;
import 'track_tile.dart';

String _tr(bool arabic, String en, String ar) => arabic ? ar : en;

/// Browse sources in Discover.
enum DiscoverSource {
  youtube,
  archive,
  radio,
  server;

  /// Catalog provider string (`youtube` = direct client chip).
  String get provider => switch (this) {
    DiscoverSource.youtube => 'youtube',
    DiscoverSource.archive => 'archive',
    DiscoverSource.radio => 'radio',
    DiscoverSource.server => 'server',
  };
}

/// Default (empty-search) query per provider.
String discoverDefaultsFor(String provider) =>
    switch (provider.trim().toLowerCase()) {
      'youtube' => 'popular music',
      'archive' || 'radio' || 'server' || 'jellyfin' => '',
      _ => '',
    };

/// The query a browse actually runs (submitted or default).
String effectiveDiscoverQuery(String provider, String? submittedQuery) {
  final submitted = submittedQuery?.trim() ?? '';
  return submitted.isEmpty ? discoverDefaultsFor(provider) : submitted;
}

/// Offset for the following page; never loops on a stuck offset.
int nextDiscoverOffset({
  required int currentOffset,
  required int fetchedCount,
  required bool more,
}) {
  final base = currentOffset < 0 ? 0 : currentOffset;
  if (!more || fetchedCount <= 0) return base;
  return base + fetchedCount;
}

/// Appends [incoming] de-duplicated by track id (first wins).
List<Track> mergeDiscoverPages(List<Track> existing, List<Track> incoming) =>
    catalog.unique(<Track>[...existing, ...incoming]);

/// Tracks in [tracks] belonging to [source] (by Track.source).
List<Track> filterDiscoverTracks(List<Track> tracks, DiscoverSource source) {
  final wanted = switch (source) {
    DiscoverSource.youtube => TrackSource.youtube,
    DiscoverSource.archive => TrackSource.archive,
    DiscoverSource.radio => TrackSource.radio,
    DiscoverSource.server => TrackSource.server,
  };
  return [
    for (final track in tracks)
      if (track.source == wanted) track,
  ];
}

/// Whether a scroll position warrants fetching the next page.
bool shouldLoadMoreDiscover({
  required bool isLoading,
  required bool more,
  required double pixels,
  required double maxScrollExtent,
  double threshold = 240,
}) {
  if (isLoading || !more) return false;
  return pixels >= maxScrollExtent - threshold;
}

/// Localised message for a catalog [Failure].
String discoverFailureMessage(
  Failure failure, {
  required bool arabic,
}) => switch (failure) {
  Failure.offline =>
    arabic
        ? 'لا يوجد اتصال. تحقق من الشبكة وحاول مجدداً.'
        : 'No connection. Check your network and try again.',
  Failure.timeout =>
    arabic
        ? 'انتهت مهلة الطلب. حاول مجدداً.'
        : 'The request timed out. Try again.',
  Failure.access =>
    arabic
        ? 'هذا المصدر غير مهيأ أو تم رفض الوصول إليه.'
        : 'This source is not configured, or access was denied.',
  Failure.limit =>
    arabic
        ? 'تم تجاوز حد الطلبات. انتظر قليلاً ثم حاول مجدداً.'
        : 'Rate limited. Wait a moment and try again.',
  Failure.server =>
    arabic
        ? 'تعطل الخادم. حاول مجدداً لاحقاً.'
        : 'The server is unavailable. Try again later.',
  _ => arabic ? 'حدث خطأ ما. حاول مجدداً.' : 'Something went wrong. Try again.',
};

/// YouTube client for the Discover chip (shared transport).
final discoverYoutubeClientProvider = Provider<YoutubeClient>(
  (ref) =>
      YoutubeClient(ref.watch(httpProvider), prefs: ref.watch(prefsProvider)),
);

/// Backwards-compatible name for the discover screen widget.
typedef DiscoverScreen = DiscoverView;

class DiscoverView extends ConsumerStatefulWidget {
  const DiscoverView({super.key});

  @override
  ConsumerState<DiscoverView> createState() => _DiscoverViewState();
}

class _DiscoverViewState extends ConsumerState<DiscoverView> {
  final TextEditingController _searchController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  DiscoverSource _source = DiscoverSource.youtube;
  final Map<DiscoverSource, String> _queries = {};
  List<Track> _tracks = const [];
  bool _initialLoading = true;
  bool _loadingMore = false;
  bool _refreshing = false;
  bool _more = false;
  int _offset = 0;
  Failure? _error;
  Failure? _loadMoreError;
  bool _loadMoreErrorIsRefresh = false;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) => _load(reset: true));
  }

  @override
  void dispose() {
    _searchController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    if (shouldLoadMoreDiscover(
      isLoading: _initialLoading || _loadingMore || _refreshing,
      more: _more,
      pixels: _scrollController.position.pixels,
      maxScrollExtent: _scrollController.position.maxScrollExtent,
    )) {
      _load(reset: false);
    }
  }

  Future<void> _load({required bool reset, bool keepExisting = false}) async {
    if (!mounted) return;
    if (!reset && (_initialLoading || _loadingMore || _refreshing || !_more)) {
      return;
    }
    final generation = reset ? ++_generation : _generation;
    final source = _source;
    final offset = reset ? 0 : _offset;
    final query = effectiveDiscoverQuery(
      source.provider,
      _queries[source] ?? '',
    );
    setState(() {
      if (reset) {
        _initialLoading = !keepExisting || _tracks.isEmpty;
        _refreshing = keepExisting;
        if (!keepExisting) _tracks = const [];
        _error = null;
        _loadMoreError = null;
        _loadMoreErrorIsRefresh = false;
      } else {
        _loadingMore = true;
        _loadMoreError = null;
        _loadMoreErrorIsRefresh = false;
      }
    });
    try {
      final catalog.Page page;
      if (source == DiscoverSource.youtube) {
        final tracks = await ref
            .read(discoverYoutubeClientProvider)
            .searchSongs(query);
        page = (tracks: tracks, next: tracks.length, more: false);
      } else {
        page = await ref.read(catalogProvider).browse((
          query: query,
          provider: source.provider,
        ), offset);
      }
      if (!mounted || generation != _generation || source != _source) return;
      final fetchedRaw = page.next - offset;
      final nextOffsetRes = nextDiscoverOffset(
        currentOffset: offset,
        fetchedCount: fetchedRaw,
        more: page.more,
      );
      final more = page.more && nextOffsetRes != offset;
      setState(() {
        final merged = reset
            ? mergeDiscoverPages(const <Track>[], page.tracks)
            : mergeDiscoverPages(_tracks, page.tracks);
        _tracks = filterDiscoverTracks(merged, source);
        _offset = nextOffsetRes;
        _more = more;
        _initialLoading = false;
        _loadingMore = false;
        _refreshing = false;
        _error = null;
        _loadMoreError = null;
        _loadMoreErrorIsRefresh = false;
      });
    } catch (e) {
      if (!mounted || generation != _generation || source != _source) return;
      final failure = problem(e);
      setState(() {
        _initialLoading = false;
        _loadingMore = false;
        _refreshing = false;
        if (reset && keepExisting && _tracks.isNotEmpty) {
          _loadMoreError = failure;
          _loadMoreErrorIsRefresh = true;
        } else if (reset) {
          _error = failure;
        } else {
          _loadMoreError = failure;
          _loadMoreErrorIsRefresh = false;
        }
      });
    }
  }

  void _switchSource(DiscoverSource source) {
    if (source == _source) return;
    setState(() {
      _source = source;
      _searchController.text = _queries[source] ?? '';
    });
    _load(reset: true);
  }

  void _submitSearch() {
    _queries[_source] = _searchController.text;
    _load(reset: true);
  }

  @override
  Widget build(BuildContext context) {
    final arabic = isArabicLocale(ref.watch(settingsProvider).value?.locale);
    final labels = {
      DiscoverSource.youtube: _tr(arabic, 'YouTube Music', 'يوتيوب ميوزك'),
      DiscoverSource.archive: _tr(arabic, 'Archive', 'الأرشيف'),
      DiscoverSource.radio: _tr(arabic, 'Radio', 'راديو'),
      DiscoverSource.server: _tr(arabic, 'My server', 'الخادم'),
    };
    final Widget body;
    if (_initialLoading && _tracks.isEmpty && _error == null) {
      body = const Center(child: CircularProgressIndicator());
    } else if (_error != null && _tracks.isEmpty) {
      body = Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.cloud_off_rounded, size: 56),
              const SizedBox(height: 12),
              Text(
                discoverFailureMessage(_error!, arabic: arabic),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: () => _load(reset: true),
                icon: const Icon(Icons.refresh_rounded),
                label: Text(_tr(arabic, 'Retry', 'حاول مجدداً')),
              ),
            ],
          ),
        ),
      );
    } else if (_tracks.isEmpty) {
      body = Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            _tr(
              arabic,
              'Nothing here yet. Search or pull to refresh.',
              'لا شيء هنا بعد. ابحث أو اسحب للتحديث.',
            ),
            textAlign: TextAlign.center,
          ),
        ),
      );
    } else {
      body = RefreshIndicator(
        onRefresh: () => _load(reset: true, keepExisting: true),
        child: ListView.builder(
          controller: _scrollController,
          physics: const AlwaysScrollableScrollPhysics(),
          itemCount: _tracks.length + 1,
          itemBuilder: (context, i) {
            if (i == _tracks.length) {
              if (_loadingMore) {
                return const Padding(
                  padding: EdgeInsets.all(16),
                  child: Center(child: CircularProgressIndicator()),
                );
              }
              if (_loadMoreError != null) {
                return Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    children: [
                      Text(
                        discoverFailureMessage(_loadMoreError!, arabic: arabic),
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 8),
                      TextButton.icon(
                        onPressed: () => _loadMoreErrorIsRefresh
                            ? _load(reset: true, keepExisting: true)
                            : _load(reset: false),
                        icon: const Icon(Icons.refresh_rounded),
                        label: Text(_tr(arabic, 'Retry', 'حاول مجدداً')),
                      ),
                    ],
                  ),
                );
              }
              return const SizedBox(height: 24);
            }
            return SongTile(track: _tracks[i], tracks: _tracks, index: i);
          },
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(title: Text(_tr(arabic, 'Discover', 'اكتشف'))),
      body: Column(
        children: [
          Expanded(child: body),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Row(
              children: [
                for (final s in DiscoverSource.values) ...[
                  FilledButton.tonal(
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(64, 48),
                      backgroundColor: _source == s
                          ? Theme.of(context).colorScheme.primaryContainer
                          : null,
                    ),
                    onPressed: () => _switchSource(s),
                    child: Text(labels[s]!),
                  ),
                  const SizedBox(width: 8),
                ],
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: TextField(
              controller: _searchController,
              textInputAction: TextInputAction.search,
              onSubmitted: (_) => _submitSearch(),
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search_rounded),
                hintText: _tr(arabic, 'Search', 'ابحث'),
                suffixIcon: IconButton(
                  tooltip: _tr(arabic, 'Search', 'بحث'),
                  onPressed: _submitSearch,
                  icon: const Icon(Icons.arrow_circle_right_outlined),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
