/// Discover: Spotify-style browsing across YouTube Music, the Internet
/// Archive, Radio Browser and the user's own server.
///
/// Provider APIs used (verified against the tree — there are TWO
/// provider files and they are not interchangeable):
/// * `httpProvider` + `catalogProvider` live in `lib/state.dart`
///   (shared [Dio] transport + [catalog.Catalog] facade). They are the
///   canonical catalog wiring; `lib/core/providers.dart` is the
///   separate bootstrap graph ([settingsProvider], database,
///   conductor, …) and has no http/catalog providers.
/// * There is NO canonical YouTube provider anywhere (`main.dart`
///   constructs `YoutubeClient(http)` directly for the conductor), so
///   this file defines [discoverYoutubeClientProvider] as a thin local
///   wrapper over the shared `httpProvider` transport.
/// * [catalog.Catalog.browse] serves the `archive` / `radio` / `server`
///   provider strings (and `jellyfin`, which has no chip in v1);
///   `youtube` is deliberately NOT served there — the YouTube Music
///   chip calls [YoutubeClient.searchSongs] (strict Songs scope)
///   directly, per the catalog library doc.
///
/// Pagination: catalog feeds page through `Page.next`/`Page.more`
/// (see [nextDiscoverOffset]). YouTube `searchSongs` has no paging
/// parameters (v1: a single page of results), so the YouTube chip
/// never fetches a second page — documented on [_DiscoverScreenState].
///
/// Known wiring gap (not this file's scope): `catalogProvider` in
/// `lib/state.dart` passes no `loadServer` loader, so the `server`
/// feed currently throws [Failure.access] until the providers wave
/// lands a Subsonic secure-store loader. The error view below (with
/// its prominent Retry) is what surfaces that honestly.
library;

// Stock material import pinned by docs/DESIGN.md (see sonata_theme.dart).
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/errors.dart';
import '../../core/providers.dart' show prefsProvider, settingsProvider;
import '../../core/theme/sonata_tokens.dart';
import '../../data/catalog/catalog.dart' as catalog;
import '../../data/youtube/youtube_client.dart';
import '../../domain/track.dart';
import '../../state.dart' show catalogProvider, httpProvider;
import '../widgets/track_tile.dart';

// ---------------------------------------------------------------------------
// Pure helpers (unit-tested in test/wave10_discover_test.dart).
// ---------------------------------------------------------------------------

/// Browse sources offered by the Discover chips, in display order.
///
/// [DiscoverSource.youtube] is the default chip and the only one not
/// served by [catalog.Catalog]; the other three map 1:1 onto catalog provider
/// strings (see [DiscoverSource.provider]).
enum DiscoverSource {
  youtube,
  archive,
  radio,
  server;

  /// Provider string for this source: the `Feed.provider` value for
  /// catalog-backed sources, `'youtube'` for the direct-client chip.
  String get provider => switch (this) {
    DiscoverSource.youtube => 'youtube',
    DiscoverSource.archive => 'archive',
    DiscoverSource.radio => 'radio',
    DiscoverSource.server => 'server',
  };
}

/// Default (empty-search) query per catalog/YouTube [provider]:
///
/// | provider    | default         | meaning                                   |
/// |-------------|-----------------|-------------------------------------------|
/// | `youtube`   | `'popular music'` | charts-ish landing for the Songs scope    |
/// | `archive`   | `''`            | client turns it into `mediatype:audio`    |
/// | `radio`     | `''`            | top stations (click-count order)          |
/// | `server`    | `''`            | client substitutes `'*'` (all songs)      |
/// | `jellyfin`  | `''`            | no chip in v1; harmless if ever wired     |
/// | anything else | `''`          | unknown providers browse unfiltered       |
String discoverDefaultsFor(String provider) =>
    switch (provider.trim().toLowerCase()) {
      'youtube' => 'popular music',
      'archive' || 'radio' || 'server' || 'jellyfin' => '',
      _ => '',
    };

/// The query a browse actually runs for [provider]: the trimmed
/// submitted query, or [discoverDefaultsFor] when it is blank (the
/// charts/default browse for that source).
String effectiveDiscoverQuery(String provider, String? submittedQuery) {
  final submitted = submittedQuery?.trim() ?? '';
  return submitted.isEmpty ? discoverDefaultsFor(provider) : submitted;
}

/// Offset for the following page given the [currentOffset], how many
/// rows the backend actually consumed ([fetchedCount] — for catalog
/// pages this is `page.next - offset`, i.e. the raw row delta, NOT
/// the kept-track count, because archive/radio/server advance by raw
/// rows incl. skipped ones), and whether [more] pages may exist.
///
/// Returns [currentOffset] unchanged when there is no more page (or
/// nothing was fetched), so callers can never loop on a stuck offset;
/// negative inputs are clamped to 0. Pure.
int nextDiscoverOffset({
  required int currentOffset,
  required int fetchedCount,
  required bool more,
}) {
  final base = currentOffset < 0 ? 0 : currentOffset;
  if (!more || fetchedCount <= 0) return base;
  return base + fetchedCount;
}

/// Appends [incoming] to [existing], de-duplicated by track id with
/// the first occurrence winning (order preserved). This is
/// `catalog.unique` over the concatenation — the catalog's own dedupe,
/// reused so Discover and the clients agree on the rule.
List<Track> mergeDiscoverPages(List<Track> existing, List<Track> incoming) =>
    catalog.unique(<Track>[...existing, ...incoming]);

/// Tracks in [tracks] belonging to [source] (by [Track.source], the
/// id-prefix classification), in original order. Defensive filter:
/// each backend already returns only its own rows, but a stray row
/// from another source must never render under the wrong chip.
/// (Jellyfin rows carry `server:` ids, so they count as `server`.)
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

/// Whether a scroll position warrants fetching the next page: within
/// [threshold] pixels of the end, not already loading, and [more]
/// pages available. A non-scrollable list (`maxScrollExtent <= 0`)
/// counts as at-end. Pure.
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

/// Localised message for a catalog [Failure] in the error view.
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

/// YouTube client for the Discover chip, over the shared transport.
///
/// No canonical youtube provider exists (see the file header), so
/// this local provider is the Discover mount point; tests/other
/// waves may override it. The conductor keeps its own instance from
/// `main.dart` — this one is only used for [YoutubeClient.searchSongs].
final discoverYoutubeClientProvider = Provider<YoutubeClient>(
  (ref) =>
      YoutubeClient(ref.watch(httpProvider), prefs: ref.watch(prefsProvider)),
);

// ---------------------------------------------------------------------------
// Screen
// ---------------------------------------------------------------------------

/// The `/discover` tab: source chips, per-source search, infinite
/// scroll, pull-to-refresh, and loading/error/empty states.
class DiscoverScreen extends ConsumerStatefulWidget {
  const DiscoverScreen({super.key});

  @override
  ConsumerState<DiscoverScreen> createState() => _DiscoverScreenState();
}

class _DiscoverScreenState extends ConsumerState<DiscoverScreen> {
  final TextEditingController _searchController = TextEditingController();
  final ScrollController _scrollController = ScrollController();

  /// Per-source submitted/draft query: switching chips preserves each
  /// source's own search text instead of leaking it across sources.
  final Map<DiscoverSource, String> _queries = {
    for (final source in DiscoverSource.values) source: '',
  };

  DiscoverSource _source = DiscoverSource.youtube;
  List<Track> _tracks = const [];
  int _offset = 0;
  bool _more = false;
  bool _initialLoading = true;
  bool _loadingMore = false;

  /// Pull-to-refresh in flight over an existing list: the list (and
  /// the [RefreshIndicator] spinner) stay mounted instead of flashing
  /// the skeleton over the rows the user is looking at.
  bool _refreshing = false;
  Failure? _error;
  Failure? _loadMoreError;

  /// Whether [_loadMoreError] came from a refresh (retry = refresh)
  /// rather than a next-page load (retry = load next page again).
  bool _loadMoreErrorIsRefresh = false;

  /// Monotonic load generation: bumping it (on reset) invalidates any
  /// in-flight response from a previous source/query.
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _load(reset: true);
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    final position = _scrollController.position;
    if (shouldLoadMoreDiscover(
      isLoading: _initialLoading || _loadingMore || _refreshing,
      more: _more,
      pixels: position.pixels,
      maxScrollExtent: position.maxScrollExtent,
    )) {
      _load(reset: false);
    }
  }

  void _selectSource(DiscoverSource source) {
    if (source == _source) return;
    // Preserve the outgoing source's draft query before switching.
    _queries[_source] = _searchController.text.trim();
    _source = source;
    _searchController.text = _queries[source] ?? '';
    _searchController.selection = TextSelection.collapsed(
      offset: _searchController.text.length,
    );
    FocusScope.of(context).unfocus();
    _load(reset: true);
  }

  void _submitSearch() {
    _queries[_source] = _searchController.text.trim();
    FocusScope.of(context).unfocus();
    _load(reset: true);
  }

  void _clearSearch() {
    _searchController.clear();
    _queries[_source] = '';
    _load(reset: true);
  }

  /// Loads the first page ([reset]) or the next page (append).
  ///
  /// YouTube note: [YoutubeClient.searchSongs] takes no offset and
  /// swallows its own failures (returns `[]`), so the YouTube chip is
  /// v1 single-page (`more` is always false) and a network failure
  /// there surfaces as the empty view, not the error view. Catalog
  /// feeds throw a [Failure] (via `problem()`), which becomes the
  /// prominent error + Retry view.
  /// [keepExisting] (pull-to-refresh over a populated list): rows stay
  /// mounted while the first page reloads; a plain reset (source
  /// switch, search submit, retry) clears to the skeleton instead.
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
        // Single-page v1: no continuation token exists to page with.
        page = (tracks: tracks, next: tracks.length, more: false);
      } else {
        page = await ref.read(catalogProvider).browse((
          query: query,
          provider: source.provider,
        ), offset);
      }
      if (!mounted || generation != _generation || source != _source) return;

      final fetchedRaw = page.next - offset;
      final nextOffset = nextDiscoverOffset(
        currentOffset: offset,
        fetchedCount: fetchedRaw,
        more: page.more,
      );
      // Guard: a `more` page that does not advance the offset would
      // loop forever on scroll-end; treat it as the end.
      final more = page.more && nextOffset != offset;
      setState(() {
        final merged = reset
            ? mergeDiscoverPages(const <Track>[], page.tracks)
            : mergeDiscoverPages(_tracks, page.tracks);
        _tracks = filterDiscoverTracks(merged, source);
        _offset = nextOffset;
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
          // Refresh failed over a populated list: keep the rows and
          // offer the retry in the footer (retry = refresh again).
          _loadMoreError = failure;
          _loadMoreErrorIsRefresh = true;
        } else if (reset) {
          _error = failure;
          _tracks = const [];
          _offset = 0;
          _more = false;
        } else {
          // Keep the loaded list; the footer offers the retry.
          _loadMoreError = failure;
          _loadMoreErrorIsRefresh = false;
        }
      });
    }
  }

  String _sourceLabel(DiscoverSource source, bool arabic) => switch (source) {
    DiscoverSource.youtube => arabic ? 'موسيقى يوتيوب' : 'YouTube Music',
    DiscoverSource.archive => arabic ? 'الأرشيف' : 'Archive',
    DiscoverSource.radio => arabic ? 'الراديو' : 'Radio',
    DiscoverSource.server => arabic ? 'خادمي' : 'My server',
  };

  String _searchHint(DiscoverSource source, bool arabic) => switch (source) {
    DiscoverSource.youtube => arabic ? 'ابحث عن أغنية' : 'Search songs',
    DiscoverSource.archive => arabic ? 'ابحث في الأرشيف' : 'Search the Archive',
    DiscoverSource.radio => arabic ? 'ابحث عن محطة إذاعية' : 'Search stations',
    DiscoverSource.server => arabic ? 'ابحث في خادمي' : 'Search my server',
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = theme.extension<SonataTokens>() ?? SonataTokens.standard;
    final arabic = isArabicLocaleValue(
      ref.watch(settingsProvider).value?.locale,
    );

    return Scaffold(
      appBar: AppBar(title: Text(arabic ? 'اكتشف' : 'Discover')),
      body: Column(
        children: [
          Padding(
            padding: EdgeInsetsDirectional.only(
              start: tokens.spacingMd,
              end: tokens.spacingMd,
              top: tokens.spacingSm,
              bottom: tokens.spacingXs,
            ),
            child: TextField(
              controller: _searchController,
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                hintText: _searchHint(_source, arabic),
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_searchController.text.isNotEmpty)
                      IconButton(
                        tooltip: arabic ? 'مسح' : 'Clear',
                        icon: const Icon(Icons.clear_rounded),
                        onPressed: _clearSearch,
                      ),
                    IconButton(
                      tooltip: arabic ? 'بحث' : 'Search',
                      icon: const Icon(Icons.arrow_forward_rounded),
                      onPressed: _submitSearch,
                    ),
                  ],
                ),
              ),
              onSubmitted: (_) => _submitSearch(),
              onChanged: (_) => setState(() {}),
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: EdgeInsetsDirectional.symmetric(
              horizontal: tokens.spacingMd,
            ),
            child: Row(
              children: [
                for (final source in DiscoverSource.values) ...[
                  ChoiceChip(
                    label: Text(_sourceLabel(source, arabic)),
                    selected: source == _source,
                    onSelected: (_) => _selectSource(source),
                  ),
                  if (source != DiscoverSource.values.last)
                    SizedBox(width: tokens.spacingSm),
                ],
              ],
            ),
          ),
          SizedBox(height: tokens.spacingSm),
          Expanded(child: _buildBody(theme, tokens, arabic)),
        ],
      ),
    );
  }

  Widget _buildBody(ThemeData theme, SonataTokens tokens, bool arabic) {
    // Skeleton only when there is nothing to show yet: a refresh over
    // a populated list keeps the rows (and the indicator) mounted.
    if (_initialLoading && _tracks.isEmpty) {
      return _buildSkeleton(theme, tokens);
    }

    if (_error != null && _tracks.isEmpty) {
      return _buildError(theme, tokens, arabic, _error!);
    }

    if (_tracks.isEmpty) return _buildEmpty(theme, tokens, arabic);

    final itemCount =
        _tracks.length + ((_loadingMore || _loadMoreError != null) ? 1 : 0);
    return RefreshIndicator(
      onRefresh: () => _load(reset: true, keepExisting: true),
      child: ListView.builder(
        controller: _scrollController,
        physics: const AlwaysScrollableScrollPhysics(),
        itemCount: itemCount,
        itemBuilder: (context, index) {
          if (index < _tracks.length) {
            // No onTap override: SongTile plays within the current
            // page list at this index (see track_tile.dart).
            return SongTile(
              track: _tracks[index],
              tracks: _tracks,
              index: index,
            );
          }
          return _buildLoadMoreFooter(theme, tokens, arabic);
        },
      ),
    );
  }

  Widget _buildLoadMoreFooter(
    ThemeData theme,
    SonataTokens tokens,
    bool arabic,
  ) {
    if (_loadingMore) {
      return const Padding(
        padding: EdgeInsets.all(16),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    final failure = _loadMoreError;
    if (failure == null) return const SizedBox.shrink();
    return Padding(
      padding: EdgeInsets.all(tokens.spacingMd),
      child: Column(
        children: [
          Text(
            discoverFailureMessage(failure, arabic: arabic),
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          SizedBox(height: tokens.spacingSm),
          FilledButton.icon(
            onPressed: () => _load(
              reset: _loadMoreErrorIsRefresh,
              keepExisting: _loadMoreErrorIsRefresh,
            ),
            icon: const Icon(Icons.refresh_rounded),
            label: Text(arabic ? 'إعادة المحاولة' : 'Retry'),
          ),
        ],
      ),
    );
  }

  Widget _buildSkeleton(ThemeData theme, SonataTokens tokens) {
    final fill = theme.colorScheme.surfaceContainerHighest;
    return ListView.builder(
      physics: const AlwaysScrollableScrollPhysics(),
      itemCount: 8,
      itemBuilder: (context, index) {
        return Padding(
          padding: EdgeInsetsDirectional.only(
            start: tokens.spacingMd,
            end: tokens.spacingMd,
            bottom: tokens.spacingSm,
          ),
          child: Row(
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: fill,
                  borderRadius: BorderRadius.circular(tokens.radiusSm),
                ),
              ),
              SizedBox(width: tokens.spacingMd),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      height: 14,
                      decoration: BoxDecoration(
                        color: fill,
                        borderRadius: BorderRadius.circular(tokens.radiusXs),
                      ),
                    ),
                    SizedBox(height: tokens.spacingSm),
                    Container(
                      height: 12,
                      width: 140,
                      decoration: BoxDecoration(
                        color: fill,
                        borderRadius: BorderRadius.circular(tokens.radiusXs),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildError(
    ThemeData theme,
    SonataTokens tokens,
    bool arabic,
    Failure failure,
  ) {
    return RefreshIndicator(
      onRefresh: () => _load(reset: true),
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          SizedBox(height: MediaQuery.sizeOf(context).height * 0.18),
          Icon(
            Icons.cloud_off_rounded,
            size: 56,
            color: theme.colorScheme.onSurfaceVariant,
          ),
          SizedBox(height: tokens.spacingMd),
          Padding(
            padding: EdgeInsetsDirectional.symmetric(
              horizontal: tokens.spacingLg,
            ),
            child: Text(
              discoverFailureMessage(failure, arabic: arabic),
              textAlign: TextAlign.center,
              style: theme.textTheme.titleMedium,
            ),
          ),
          SizedBox(height: tokens.spacingMd),
          Center(
            child: FilledButton.icon(
              onPressed: () => _load(reset: true),
              icon: const Icon(Icons.refresh_rounded),
              label: Text(arabic ? 'إعادة المحاولة' : 'Retry'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEmpty(ThemeData theme, SonataTokens tokens, bool arabic) {
    final hasQuery = (_queries[_source] ?? '').trim().isNotEmpty;
    return RefreshIndicator(
      onRefresh: () => _load(reset: true),
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          SizedBox(height: MediaQuery.sizeOf(context).height * 0.18),
          Icon(
            Icons.search_off_rounded,
            size: 56,
            color: theme.colorScheme.onSurfaceVariant,
          ),
          SizedBox(height: tokens.spacingMd),
          Text(
            arabic ? 'لا توجد نتائج' : 'Nothing found',
            textAlign: TextAlign.center,
            style: theme.textTheme.titleMedium,
          ),
          SizedBox(height: tokens.spacingSm),
          Padding(
            padding: EdgeInsetsDirectional.symmetric(
              horizontal: tokens.spacingLg,
            ),
            child: Text(
              arabic
                  ? 'جرّب بحثاً آخر أو مصدراً آخر. اسحب للتحديث.'
                  : 'Try a different search or source. Pull to refresh.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          if (hasQuery) ...[
            SizedBox(height: tokens.spacingMd),
            Center(
              child: FilledButton.icon(
                onPressed: _clearSearch,
                icon: const Icon(Icons.clear_rounded),
                label: Text(arabic ? 'مسح البحث' : 'Clear search'),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
