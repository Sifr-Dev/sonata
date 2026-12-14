// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'app_db.dart';

// ignore_for_file: type=lint
class $TracksTable extends Tracks with TableInfo<$TracksTable, TrackRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $TracksTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _titleMeta = const VerificationMeta('title');
  @override
  late final GeneratedColumn<String> title = GeneratedColumn<String>(
    'title',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _artistTextMeta = const VerificationMeta(
    'artistText',
  );
  @override
  late final GeneratedColumn<String> artistText = GeneratedColumn<String>(
    'artist_text',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant(''),
  );
  static const VerificationMeta _albumTextMeta = const VerificationMeta(
    'albumText',
  );
  @override
  late final GeneratedColumn<String> albumText = GeneratedColumn<String>(
    'album_text',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant(''),
  );
  static const VerificationMeta _albumArtistMeta = const VerificationMeta(
    'albumArtist',
  );
  @override
  late final GeneratedColumn<String> albumArtist = GeneratedColumn<String>(
    'album_artist',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant(''),
  );
  static const VerificationMeta _composerMeta = const VerificationMeta(
    'composer',
  );
  @override
  late final GeneratedColumn<String> composer = GeneratedColumn<String>(
    'composer',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant(''),
  );
  static const VerificationMeta _genreMeta = const VerificationMeta('genre');
  @override
  late final GeneratedColumn<String> genre = GeneratedColumn<String>(
    'genre',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant(''),
  );
  static const VerificationMeta _yearMeta = const VerificationMeta('year');
  @override
  late final GeneratedColumn<int> year = GeneratedColumn<int>(
    'year',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _trackNoMeta = const VerificationMeta(
    'trackNo',
  );
  @override
  late final GeneratedColumn<int> trackNo = GeneratedColumn<int>(
    'track_no',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _discNoMeta = const VerificationMeta('discNo');
  @override
  late final GeneratedColumn<int> discNo = GeneratedColumn<int>(
    'disc_no',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _durationMsMeta = const VerificationMeta(
    'durationMs',
  );
  @override
  late final GeneratedColumn<int> durationMs = GeneratedColumn<int>(
    'duration_ms',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _uriMeta = const VerificationMeta('uri');
  @override
  late final GeneratedColumn<String> uri = GeneratedColumn<String>(
    'uri',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant(''),
  );
  static const VerificationMeta _pathMeta = const VerificationMeta('path');
  @override
  late final GeneratedColumn<String> path = GeneratedColumn<String>(
    'path',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant(''),
  );
  static const VerificationMeta _modifiedMsMeta = const VerificationMeta(
    'modifiedMs',
  );
  @override
  late final GeneratedColumn<int> modifiedMs = GeneratedColumn<int>(
    'modified_ms',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _formatMeta = const VerificationMeta('format');
  @override
  late final GeneratedColumn<String> format = GeneratedColumn<String>(
    'format',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant(''),
  );
  static const VerificationMeta _bpmMeta = const VerificationMeta('bpm');
  @override
  late final GeneratedColumn<int> bpm = GeneratedColumn<int>(
    'bpm',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _sourceMeta = const VerificationMeta('source');
  @override
  late final GeneratedColumn<String> source = GeneratedColumn<String>(
    'source',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _availableMeta = const VerificationMeta(
    'available',
  );
  @override
  late final GeneratedColumn<bool> available = GeneratedColumn<bool>(
    'available',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("available" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _ordinalMeta = const VerificationMeta(
    'ordinal',
  );
  @override
  late final GeneratedColumn<int> ordinal = GeneratedColumn<int>(
    'ordinal',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _titleNormMeta = const VerificationMeta(
    'titleNorm',
  );
  @override
  late final GeneratedColumn<String> titleNorm = GeneratedColumn<String>(
    'title_norm',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _sortTitleMeta = const VerificationMeta(
    'sortTitle',
  );
  @override
  late final GeneratedColumn<String> sortTitle = GeneratedColumn<String>(
    'sort_title',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _artPathMeta = const VerificationMeta(
    'artPath',
  );
  @override
  late final GeneratedColumn<String> artPath = GeneratedColumn<String>(
    'art_path',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant(''),
  );
  static const VerificationMeta _folderMeta = const VerificationMeta('folder');
  @override
  late final GeneratedColumn<String> folder = GeneratedColumn<String>(
    'folder',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant(''),
  );
  static const VerificationMeta _sizeBytesMeta = const VerificationMeta(
    'sizeBytes',
  );
  @override
  late final GeneratedColumn<int> sizeBytes = GeneratedColumn<int>(
    'size_bytes',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _urlMeta = const VerificationMeta('url');
  @override
  late final GeneratedColumn<String> url = GeneratedColumn<String>(
    'url',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant(''),
  );
  static const VerificationMeta _fileNameMeta = const VerificationMeta(
    'fileName',
  );
  @override
  late final GeneratedColumn<String> fileName = GeneratedColumn<String>(
    'file_name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant(''),
  );
  static const VerificationMeta _bitrateMeta = const VerificationMeta(
    'bitrate',
  );
  @override
  late final GeneratedColumn<int> bitrate = GeneratedColumn<int>(
    'bitrate',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _sampleRateMeta = const VerificationMeta(
    'sampleRate',
  );
  @override
  late final GeneratedColumn<int> sampleRate = GeneratedColumn<int>(
    'sample_rate',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _replayGainDbMeta = const VerificationMeta(
    'replayGainDb',
  );
  @override
  late final GeneratedColumn<double> replayGainDb = GeneratedColumn<double>(
    'replay_gain_db',
    aliasedName,
    false,
    type: DriftSqlType.double,
    requiredDuringInsert: false,
    defaultValue: const Constant(0.0),
  );
  static const VerificationMeta _mbidsMeta = const VerificationMeta('mbids');
  @override
  late final GeneratedColumn<String> mbids = GeneratedColumn<String>(
    'mbids',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _rawJsonMeta = const VerificationMeta(
    'rawJson',
  );
  @override
  late final GeneratedColumn<String> rawJson = GeneratedColumn<String>(
    'raw_json',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    title,
    artistText,
    albumText,
    albumArtist,
    composer,
    genre,
    year,
    trackNo,
    discNo,
    durationMs,
    uri,
    path,
    modifiedMs,
    format,
    bpm,
    source,
    available,
    ordinal,
    titleNorm,
    sortTitle,
    artPath,
    folder,
    sizeBytes,
    url,
    fileName,
    bitrate,
    sampleRate,
    replayGainDb,
    mbids,
    rawJson,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'tracks';
  @override
  VerificationContext validateIntegrity(
    Insertable<TrackRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('title')) {
      context.handle(
        _titleMeta,
        title.isAcceptableOrUnknown(data['title']!, _titleMeta),
      );
    } else if (isInserting) {
      context.missing(_titleMeta);
    }
    if (data.containsKey('artist_text')) {
      context.handle(
        _artistTextMeta,
        artistText.isAcceptableOrUnknown(data['artist_text']!, _artistTextMeta),
      );
    }
    if (data.containsKey('album_text')) {
      context.handle(
        _albumTextMeta,
        albumText.isAcceptableOrUnknown(data['album_text']!, _albumTextMeta),
      );
    }
    if (data.containsKey('album_artist')) {
      context.handle(
        _albumArtistMeta,
        albumArtist.isAcceptableOrUnknown(
          data['album_artist']!,
          _albumArtistMeta,
        ),
      );
    }
    if (data.containsKey('composer')) {
      context.handle(
        _composerMeta,
        composer.isAcceptableOrUnknown(data['composer']!, _composerMeta),
      );
    }
    if (data.containsKey('genre')) {
      context.handle(
        _genreMeta,
        genre.isAcceptableOrUnknown(data['genre']!, _genreMeta),
      );
    }
    if (data.containsKey('year')) {
      context.handle(
        _yearMeta,
        year.isAcceptableOrUnknown(data['year']!, _yearMeta),
      );
    }
    if (data.containsKey('track_no')) {
      context.handle(
        _trackNoMeta,
        trackNo.isAcceptableOrUnknown(data['track_no']!, _trackNoMeta),
      );
    }
    if (data.containsKey('disc_no')) {
      context.handle(
        _discNoMeta,
        discNo.isAcceptableOrUnknown(data['disc_no']!, _discNoMeta),
      );
    }
    if (data.containsKey('duration_ms')) {
      context.handle(
        _durationMsMeta,
        durationMs.isAcceptableOrUnknown(data['duration_ms']!, _durationMsMeta),
      );
    }
    if (data.containsKey('uri')) {
      context.handle(
        _uriMeta,
        uri.isAcceptableOrUnknown(data['uri']!, _uriMeta),
      );
    }
    if (data.containsKey('path')) {
      context.handle(
        _pathMeta,
        path.isAcceptableOrUnknown(data['path']!, _pathMeta),
      );
    }
    if (data.containsKey('modified_ms')) {
      context.handle(
        _modifiedMsMeta,
        modifiedMs.isAcceptableOrUnknown(data['modified_ms']!, _modifiedMsMeta),
      );
    }
    if (data.containsKey('format')) {
      context.handle(
        _formatMeta,
        format.isAcceptableOrUnknown(data['format']!, _formatMeta),
      );
    }
    if (data.containsKey('bpm')) {
      context.handle(
        _bpmMeta,
        bpm.isAcceptableOrUnknown(data['bpm']!, _bpmMeta),
      );
    }
    if (data.containsKey('source')) {
      context.handle(
        _sourceMeta,
        source.isAcceptableOrUnknown(data['source']!, _sourceMeta),
      );
    } else if (isInserting) {
      context.missing(_sourceMeta);
    }
    if (data.containsKey('available')) {
      context.handle(
        _availableMeta,
        available.isAcceptableOrUnknown(data['available']!, _availableMeta),
      );
    }
    if (data.containsKey('ordinal')) {
      context.handle(
        _ordinalMeta,
        ordinal.isAcceptableOrUnknown(data['ordinal']!, _ordinalMeta),
      );
    }
    if (data.containsKey('title_norm')) {
      context.handle(
        _titleNormMeta,
        titleNorm.isAcceptableOrUnknown(data['title_norm']!, _titleNormMeta),
      );
    } else if (isInserting) {
      context.missing(_titleNormMeta);
    }
    if (data.containsKey('sort_title')) {
      context.handle(
        _sortTitleMeta,
        sortTitle.isAcceptableOrUnknown(data['sort_title']!, _sortTitleMeta),
      );
    } else if (isInserting) {
      context.missing(_sortTitleMeta);
    }
    if (data.containsKey('art_path')) {
      context.handle(
        _artPathMeta,
        artPath.isAcceptableOrUnknown(data['art_path']!, _artPathMeta),
      );
    }
    if (data.containsKey('folder')) {
      context.handle(
        _folderMeta,
        folder.isAcceptableOrUnknown(data['folder']!, _folderMeta),
      );
    }
    if (data.containsKey('size_bytes')) {
      context.handle(
        _sizeBytesMeta,
        sizeBytes.isAcceptableOrUnknown(data['size_bytes']!, _sizeBytesMeta),
      );
    }
    if (data.containsKey('url')) {
      context.handle(
        _urlMeta,
        url.isAcceptableOrUnknown(data['url']!, _urlMeta),
      );
    }
    if (data.containsKey('file_name')) {
      context.handle(
        _fileNameMeta,
        fileName.isAcceptableOrUnknown(data['file_name']!, _fileNameMeta),
      );
    }
    if (data.containsKey('bitrate')) {
      context.handle(
        _bitrateMeta,
        bitrate.isAcceptableOrUnknown(data['bitrate']!, _bitrateMeta),
      );
    }
    if (data.containsKey('sample_rate')) {
      context.handle(
        _sampleRateMeta,
        sampleRate.isAcceptableOrUnknown(data['sample_rate']!, _sampleRateMeta),
      );
    }
    if (data.containsKey('replay_gain_db')) {
      context.handle(
        _replayGainDbMeta,
        replayGainDb.isAcceptableOrUnknown(
          data['replay_gain_db']!,
          _replayGainDbMeta,
        ),
      );
    }
    if (data.containsKey('mbids')) {
      context.handle(
        _mbidsMeta,
        mbids.isAcceptableOrUnknown(data['mbids']!, _mbidsMeta),
      );
    }
    if (data.containsKey('raw_json')) {
      context.handle(
        _rawJsonMeta,
        rawJson.isAcceptableOrUnknown(data['raw_json']!, _rawJsonMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  TrackRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return TrackRow(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      title: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}title'],
      )!,
      artistText: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}artist_text'],
      )!,
      albumText: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}album_text'],
      )!,
      albumArtist: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}album_artist'],
      )!,
      composer: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}composer'],
      )!,
      genre: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}genre'],
      )!,
      year: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}year'],
      )!,
      trackNo: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}track_no'],
      )!,
      discNo: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}disc_no'],
      )!,
      durationMs: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}duration_ms'],
      )!,
      uri: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}uri'],
      )!,
      path: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}path'],
      )!,
      modifiedMs: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}modified_ms'],
      )!,
      format: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}format'],
      )!,
      bpm: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}bpm'],
      )!,
      source: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}source'],
      )!,
      available: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}available'],
      )!,
      ordinal: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}ordinal'],
      )!,
      titleNorm: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}title_norm'],
      )!,
      sortTitle: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}sort_title'],
      )!,
      artPath: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}art_path'],
      )!,
      folder: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}folder'],
      )!,
      sizeBytes: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}size_bytes'],
      )!,
      url: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}url'],
      )!,
      fileName: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}file_name'],
      )!,
      bitrate: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}bitrate'],
      )!,
      sampleRate: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}sample_rate'],
      )!,
      replayGainDb: attachedDatabase.typeMapping.read(
        DriftSqlType.double,
        data['${effectivePrefix}replay_gain_db'],
      )!,
      mbids: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}mbids'],
      ),
      rawJson: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}raw_json'],
      ),
    );
  }

  @override
  $TracksTable createAlias(String alias) {
    return $TracksTable(attachedDatabase, alias);
  }
}

class TrackRow extends DataClass implements Insertable<TrackRow> {
  final String id;
  final String title;
  final String artistText;
  final String albumText;

  /// Legacy `Track` has no distinct album-artist field. Schema v2 gives
  /// it a real mapping: the importer stores the legacy `rawJson`
  /// `albumArtist` value when present (non-empty), otherwise falls back
  /// to [artistText]; writers going through a bare `Track` likewise fall
  /// back to `Track.artist`. Read paths ignore it (there is no `Track`
  /// field to populate) until the domain model grows one.
  final String albumArtist;
  final String composer;
  final String genre;
  final int year;
  final int trackNo;
  final int discNo;
  final int durationMs;

  /// Display/stream URI as derived by `Track.uri` at import time
  /// (device tracks: the `content://` id; stream tracks: the URL).
  final String uri;
  final String path;
  final int modifiedMs;
  final String format;
  final int bpm;

  /// `Source.name` from `lib/domain/track.dart` (`device`, `audius`, ...).
  /// Stored as text rather than the enum index so reordering the enum in
  /// the domain model can never silently rewrite stored rows.
  final String source;
  final bool available;
  final int ordinal;
  final String titleNorm;
  final String sortTitle;

  /// `Track.art` (artwork path/URL).
  final String artPath;

  /// `Track.folder`.
  final String folder;

  /// `Track.size` (bytes).
  final int sizeBytes;

  /// `Track.url` (stream URL for non-device tracks).
  final String url;

  /// `Track.file` (file name).
  final String fileName;

  /// `Track.bitrate` (kbps).
  final int bitrate;

  /// `Track.sampleRate` (Hz).
  final int sampleRate;

  /// `Track.replayGainDb`.
  final double replayGainDb;

  /// MusicBrainz identifiers as a JSON object string
  /// (`{"recording": "...", "album": "...", "artists": ["..."]}`).
  ///
  /// Schema room in this wave: `Track` has no MBID field and no
  /// Track-driven writer derives a value (the importer lifts a legacy
  /// rawJson `mbids` value when present). A future repair bot will
  /// write it directly (partial column update); read paths ignore it.
  final String? mbids;

  /// Lossless transition column: the exact legacy `songs.json` payload.
  ///
  /// Schema v1 kept it because `art`, `folder`, `size`, `url`, `file`,
  /// `bitrate`, `sampleRate` and `replayGainDb` lived only here. Schema
  /// v2 promotes all of them (above), so every `Track` field now has a
  /// column and no field is rawJson-only. The column is still written
  /// this wave (repository writes encode `Track.toJson()`; the importer
  /// preserves the exact legacy string) as round-trip safety while the
  /// read cutover settles. It may be dropped in a later schema once
  /// columns alone are proven authoritative (see `repositories.dart`).
  final String? rawJson;
  const TrackRow({
    required this.id,
    required this.title,
    required this.artistText,
    required this.albumText,
    required this.albumArtist,
    required this.composer,
    required this.genre,
    required this.year,
    required this.trackNo,
    required this.discNo,
    required this.durationMs,
    required this.uri,
    required this.path,
    required this.modifiedMs,
    required this.format,
    required this.bpm,
    required this.source,
    required this.available,
    required this.ordinal,
    required this.titleNorm,
    required this.sortTitle,
    required this.artPath,
    required this.folder,
    required this.sizeBytes,
    required this.url,
    required this.fileName,
    required this.bitrate,
    required this.sampleRate,
    required this.replayGainDb,
    this.mbids,
    this.rawJson,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['title'] = Variable<String>(title);
    map['artist_text'] = Variable<String>(artistText);
    map['album_text'] = Variable<String>(albumText);
    map['album_artist'] = Variable<String>(albumArtist);
    map['composer'] = Variable<String>(composer);
    map['genre'] = Variable<String>(genre);
    map['year'] = Variable<int>(year);
    map['track_no'] = Variable<int>(trackNo);
    map['disc_no'] = Variable<int>(discNo);
    map['duration_ms'] = Variable<int>(durationMs);
    map['uri'] = Variable<String>(uri);
    map['path'] = Variable<String>(path);
    map['modified_ms'] = Variable<int>(modifiedMs);
    map['format'] = Variable<String>(format);
    map['bpm'] = Variable<int>(bpm);
    map['source'] = Variable<String>(source);
    map['available'] = Variable<bool>(available);
    map['ordinal'] = Variable<int>(ordinal);
    map['title_norm'] = Variable<String>(titleNorm);
    map['sort_title'] = Variable<String>(sortTitle);
    map['art_path'] = Variable<String>(artPath);
    map['folder'] = Variable<String>(folder);
    map['size_bytes'] = Variable<int>(sizeBytes);
    map['url'] = Variable<String>(url);
    map['file_name'] = Variable<String>(fileName);
    map['bitrate'] = Variable<int>(bitrate);
    map['sample_rate'] = Variable<int>(sampleRate);
    map['replay_gain_db'] = Variable<double>(replayGainDb);
    if (!nullToAbsent || mbids != null) {
      map['mbids'] = Variable<String>(mbids);
    }
    if (!nullToAbsent || rawJson != null) {
      map['raw_json'] = Variable<String>(rawJson);
    }
    return map;
  }

  TracksCompanion toCompanion(bool nullToAbsent) {
    return TracksCompanion(
      id: Value(id),
      title: Value(title),
      artistText: Value(artistText),
      albumText: Value(albumText),
      albumArtist: Value(albumArtist),
      composer: Value(composer),
      genre: Value(genre),
      year: Value(year),
      trackNo: Value(trackNo),
      discNo: Value(discNo),
      durationMs: Value(durationMs),
      uri: Value(uri),
      path: Value(path),
      modifiedMs: Value(modifiedMs),
      format: Value(format),
      bpm: Value(bpm),
      source: Value(source),
      available: Value(available),
      ordinal: Value(ordinal),
      titleNorm: Value(titleNorm),
      sortTitle: Value(sortTitle),
      artPath: Value(artPath),
      folder: Value(folder),
      sizeBytes: Value(sizeBytes),
      url: Value(url),
      fileName: Value(fileName),
      bitrate: Value(bitrate),
      sampleRate: Value(sampleRate),
      replayGainDb: Value(replayGainDb),
      mbids: mbids == null && nullToAbsent
          ? const Value.absent()
          : Value(mbids),
      rawJson: rawJson == null && nullToAbsent
          ? const Value.absent()
          : Value(rawJson),
    );
  }

  factory TrackRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return TrackRow(
      id: serializer.fromJson<String>(json['id']),
      title: serializer.fromJson<String>(json['title']),
      artistText: serializer.fromJson<String>(json['artistText']),
      albumText: serializer.fromJson<String>(json['albumText']),
      albumArtist: serializer.fromJson<String>(json['albumArtist']),
      composer: serializer.fromJson<String>(json['composer']),
      genre: serializer.fromJson<String>(json['genre']),
      year: serializer.fromJson<int>(json['year']),
      trackNo: serializer.fromJson<int>(json['trackNo']),
      discNo: serializer.fromJson<int>(json['discNo']),
      durationMs: serializer.fromJson<int>(json['durationMs']),
      uri: serializer.fromJson<String>(json['uri']),
      path: serializer.fromJson<String>(json['path']),
      modifiedMs: serializer.fromJson<int>(json['modifiedMs']),
      format: serializer.fromJson<String>(json['format']),
      bpm: serializer.fromJson<int>(json['bpm']),
      source: serializer.fromJson<String>(json['source']),
      available: serializer.fromJson<bool>(json['available']),
      ordinal: serializer.fromJson<int>(json['ordinal']),
      titleNorm: serializer.fromJson<String>(json['titleNorm']),
      sortTitle: serializer.fromJson<String>(json['sortTitle']),
      artPath: serializer.fromJson<String>(json['artPath']),
      folder: serializer.fromJson<String>(json['folder']),
      sizeBytes: serializer.fromJson<int>(json['sizeBytes']),
      url: serializer.fromJson<String>(json['url']),
      fileName: serializer.fromJson<String>(json['fileName']),
      bitrate: serializer.fromJson<int>(json['bitrate']),
      sampleRate: serializer.fromJson<int>(json['sampleRate']),
      replayGainDb: serializer.fromJson<double>(json['replayGainDb']),
      mbids: serializer.fromJson<String?>(json['mbids']),
      rawJson: serializer.fromJson<String?>(json['rawJson']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'title': serializer.toJson<String>(title),
      'artistText': serializer.toJson<String>(artistText),
      'albumText': serializer.toJson<String>(albumText),
      'albumArtist': serializer.toJson<String>(albumArtist),
      'composer': serializer.toJson<String>(composer),
      'genre': serializer.toJson<String>(genre),
      'year': serializer.toJson<int>(year),
      'trackNo': serializer.toJson<int>(trackNo),
      'discNo': serializer.toJson<int>(discNo),
      'durationMs': serializer.toJson<int>(durationMs),
      'uri': serializer.toJson<String>(uri),
      'path': serializer.toJson<String>(path),
      'modifiedMs': serializer.toJson<int>(modifiedMs),
      'format': serializer.toJson<String>(format),
      'bpm': serializer.toJson<int>(bpm),
      'source': serializer.toJson<String>(source),
      'available': serializer.toJson<bool>(available),
      'ordinal': serializer.toJson<int>(ordinal),
      'titleNorm': serializer.toJson<String>(titleNorm),
      'sortTitle': serializer.toJson<String>(sortTitle),
      'artPath': serializer.toJson<String>(artPath),
      'folder': serializer.toJson<String>(folder),
      'sizeBytes': serializer.toJson<int>(sizeBytes),
      'url': serializer.toJson<String>(url),
      'fileName': serializer.toJson<String>(fileName),
      'bitrate': serializer.toJson<int>(bitrate),
      'sampleRate': serializer.toJson<int>(sampleRate),
      'replayGainDb': serializer.toJson<double>(replayGainDb),
      'mbids': serializer.toJson<String?>(mbids),
      'rawJson': serializer.toJson<String?>(rawJson),
    };
  }

  TrackRow copyWith({
    String? id,
    String? title,
    String? artistText,
    String? albumText,
    String? albumArtist,
    String? composer,
    String? genre,
    int? year,
    int? trackNo,
    int? discNo,
    int? durationMs,
    String? uri,
    String? path,
    int? modifiedMs,
    String? format,
    int? bpm,
    String? source,
    bool? available,
    int? ordinal,
    String? titleNorm,
    String? sortTitle,
    String? artPath,
    String? folder,
    int? sizeBytes,
    String? url,
    String? fileName,
    int? bitrate,
    int? sampleRate,
    double? replayGainDb,
    Value<String?> mbids = const Value.absent(),
    Value<String?> rawJson = const Value.absent(),
  }) => TrackRow(
    id: id ?? this.id,
    title: title ?? this.title,
    artistText: artistText ?? this.artistText,
    albumText: albumText ?? this.albumText,
    albumArtist: albumArtist ?? this.albumArtist,
    composer: composer ?? this.composer,
    genre: genre ?? this.genre,
    year: year ?? this.year,
    trackNo: trackNo ?? this.trackNo,
    discNo: discNo ?? this.discNo,
    durationMs: durationMs ?? this.durationMs,
    uri: uri ?? this.uri,
    path: path ?? this.path,
    modifiedMs: modifiedMs ?? this.modifiedMs,
    format: format ?? this.format,
    bpm: bpm ?? this.bpm,
    source: source ?? this.source,
    available: available ?? this.available,
    ordinal: ordinal ?? this.ordinal,
    titleNorm: titleNorm ?? this.titleNorm,
    sortTitle: sortTitle ?? this.sortTitle,
    artPath: artPath ?? this.artPath,
    folder: folder ?? this.folder,
    sizeBytes: sizeBytes ?? this.sizeBytes,
    url: url ?? this.url,
    fileName: fileName ?? this.fileName,
    bitrate: bitrate ?? this.bitrate,
    sampleRate: sampleRate ?? this.sampleRate,
    replayGainDb: replayGainDb ?? this.replayGainDb,
    mbids: mbids.present ? mbids.value : this.mbids,
    rawJson: rawJson.present ? rawJson.value : this.rawJson,
  );
  TrackRow copyWithCompanion(TracksCompanion data) {
    return TrackRow(
      id: data.id.present ? data.id.value : this.id,
      title: data.title.present ? data.title.value : this.title,
      artistText: data.artistText.present
          ? data.artistText.value
          : this.artistText,
      albumText: data.albumText.present ? data.albumText.value : this.albumText,
      albumArtist: data.albumArtist.present
          ? data.albumArtist.value
          : this.albumArtist,
      composer: data.composer.present ? data.composer.value : this.composer,
      genre: data.genre.present ? data.genre.value : this.genre,
      year: data.year.present ? data.year.value : this.year,
      trackNo: data.trackNo.present ? data.trackNo.value : this.trackNo,
      discNo: data.discNo.present ? data.discNo.value : this.discNo,
      durationMs: data.durationMs.present
          ? data.durationMs.value
          : this.durationMs,
      uri: data.uri.present ? data.uri.value : this.uri,
      path: data.path.present ? data.path.value : this.path,
      modifiedMs: data.modifiedMs.present
          ? data.modifiedMs.value
          : this.modifiedMs,
      format: data.format.present ? data.format.value : this.format,
      bpm: data.bpm.present ? data.bpm.value : this.bpm,
      source: data.source.present ? data.source.value : this.source,
      available: data.available.present ? data.available.value : this.available,
      ordinal: data.ordinal.present ? data.ordinal.value : this.ordinal,
      titleNorm: data.titleNorm.present ? data.titleNorm.value : this.titleNorm,
      sortTitle: data.sortTitle.present ? data.sortTitle.value : this.sortTitle,
      artPath: data.artPath.present ? data.artPath.value : this.artPath,
      folder: data.folder.present ? data.folder.value : this.folder,
      sizeBytes: data.sizeBytes.present ? data.sizeBytes.value : this.sizeBytes,
      url: data.url.present ? data.url.value : this.url,
      fileName: data.fileName.present ? data.fileName.value : this.fileName,
      bitrate: data.bitrate.present ? data.bitrate.value : this.bitrate,
      sampleRate: data.sampleRate.present
          ? data.sampleRate.value
          : this.sampleRate,
      replayGainDb: data.replayGainDb.present
          ? data.replayGainDb.value
          : this.replayGainDb,
      mbids: data.mbids.present ? data.mbids.value : this.mbids,
      rawJson: data.rawJson.present ? data.rawJson.value : this.rawJson,
    );
  }

  @override
  String toString() {
    return (StringBuffer('TrackRow(')
          ..write('id: $id, ')
          ..write('title: $title, ')
          ..write('artistText: $artistText, ')
          ..write('albumText: $albumText, ')
          ..write('albumArtist: $albumArtist, ')
          ..write('composer: $composer, ')
          ..write('genre: $genre, ')
          ..write('year: $year, ')
          ..write('trackNo: $trackNo, ')
          ..write('discNo: $discNo, ')
          ..write('durationMs: $durationMs, ')
          ..write('uri: $uri, ')
          ..write('path: $path, ')
          ..write('modifiedMs: $modifiedMs, ')
          ..write('format: $format, ')
          ..write('bpm: $bpm, ')
          ..write('source: $source, ')
          ..write('available: $available, ')
          ..write('ordinal: $ordinal, ')
          ..write('titleNorm: $titleNorm, ')
          ..write('sortTitle: $sortTitle, ')
          ..write('artPath: $artPath, ')
          ..write('folder: $folder, ')
          ..write('sizeBytes: $sizeBytes, ')
          ..write('url: $url, ')
          ..write('fileName: $fileName, ')
          ..write('bitrate: $bitrate, ')
          ..write('sampleRate: $sampleRate, ')
          ..write('replayGainDb: $replayGainDb, ')
          ..write('mbids: $mbids, ')
          ..write('rawJson: $rawJson')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hashAll([
    id,
    title,
    artistText,
    albumText,
    albumArtist,
    composer,
    genre,
    year,
    trackNo,
    discNo,
    durationMs,
    uri,
    path,
    modifiedMs,
    format,
    bpm,
    source,
    available,
    ordinal,
    titleNorm,
    sortTitle,
    artPath,
    folder,
    sizeBytes,
    url,
    fileName,
    bitrate,
    sampleRate,
    replayGainDb,
    mbids,
    rawJson,
  ]);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is TrackRow &&
          other.id == this.id &&
          other.title == this.title &&
          other.artistText == this.artistText &&
          other.albumText == this.albumText &&
          other.albumArtist == this.albumArtist &&
          other.composer == this.composer &&
          other.genre == this.genre &&
          other.year == this.year &&
          other.trackNo == this.trackNo &&
          other.discNo == this.discNo &&
          other.durationMs == this.durationMs &&
          other.uri == this.uri &&
          other.path == this.path &&
          other.modifiedMs == this.modifiedMs &&
          other.format == this.format &&
          other.bpm == this.bpm &&
          other.source == this.source &&
          other.available == this.available &&
          other.ordinal == this.ordinal &&
          other.titleNorm == this.titleNorm &&
          other.sortTitle == this.sortTitle &&
          other.artPath == this.artPath &&
          other.folder == this.folder &&
          other.sizeBytes == this.sizeBytes &&
          other.url == this.url &&
          other.fileName == this.fileName &&
          other.bitrate == this.bitrate &&
          other.sampleRate == this.sampleRate &&
          other.replayGainDb == this.replayGainDb &&
          other.mbids == this.mbids &&
          other.rawJson == this.rawJson);
}

class TracksCompanion extends UpdateCompanion<TrackRow> {
  final Value<String> id;
  final Value<String> title;
  final Value<String> artistText;
  final Value<String> albumText;
  final Value<String> albumArtist;
  final Value<String> composer;
  final Value<String> genre;
  final Value<int> year;
  final Value<int> trackNo;
  final Value<int> discNo;
  final Value<int> durationMs;
  final Value<String> uri;
  final Value<String> path;
  final Value<int> modifiedMs;
  final Value<String> format;
  final Value<int> bpm;
  final Value<String> source;
  final Value<bool> available;
  final Value<int> ordinal;
  final Value<String> titleNorm;
  final Value<String> sortTitle;
  final Value<String> artPath;
  final Value<String> folder;
  final Value<int> sizeBytes;
  final Value<String> url;
  final Value<String> fileName;
  final Value<int> bitrate;
  final Value<int> sampleRate;
  final Value<double> replayGainDb;
  final Value<String?> mbids;
  final Value<String?> rawJson;
  final Value<int> rowid;
  const TracksCompanion({
    this.id = const Value.absent(),
    this.title = const Value.absent(),
    this.artistText = const Value.absent(),
    this.albumText = const Value.absent(),
    this.albumArtist = const Value.absent(),
    this.composer = const Value.absent(),
    this.genre = const Value.absent(),
    this.year = const Value.absent(),
    this.trackNo = const Value.absent(),
    this.discNo = const Value.absent(),
    this.durationMs = const Value.absent(),
    this.uri = const Value.absent(),
    this.path = const Value.absent(),
    this.modifiedMs = const Value.absent(),
    this.format = const Value.absent(),
    this.bpm = const Value.absent(),
    this.source = const Value.absent(),
    this.available = const Value.absent(),
    this.ordinal = const Value.absent(),
    this.titleNorm = const Value.absent(),
    this.sortTitle = const Value.absent(),
    this.artPath = const Value.absent(),
    this.folder = const Value.absent(),
    this.sizeBytes = const Value.absent(),
    this.url = const Value.absent(),
    this.fileName = const Value.absent(),
    this.bitrate = const Value.absent(),
    this.sampleRate = const Value.absent(),
    this.replayGainDb = const Value.absent(),
    this.mbids = const Value.absent(),
    this.rawJson = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  TracksCompanion.insert({
    required String id,
    required String title,
    this.artistText = const Value.absent(),
    this.albumText = const Value.absent(),
    this.albumArtist = const Value.absent(),
    this.composer = const Value.absent(),
    this.genre = const Value.absent(),
    this.year = const Value.absent(),
    this.trackNo = const Value.absent(),
    this.discNo = const Value.absent(),
    this.durationMs = const Value.absent(),
    this.uri = const Value.absent(),
    this.path = const Value.absent(),
    this.modifiedMs = const Value.absent(),
    this.format = const Value.absent(),
    this.bpm = const Value.absent(),
    required String source,
    this.available = const Value.absent(),
    this.ordinal = const Value.absent(),
    required String titleNorm,
    required String sortTitle,
    this.artPath = const Value.absent(),
    this.folder = const Value.absent(),
    this.sizeBytes = const Value.absent(),
    this.url = const Value.absent(),
    this.fileName = const Value.absent(),
    this.bitrate = const Value.absent(),
    this.sampleRate = const Value.absent(),
    this.replayGainDb = const Value.absent(),
    this.mbids = const Value.absent(),
    this.rawJson = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       title = Value(title),
       source = Value(source),
       titleNorm = Value(titleNorm),
       sortTitle = Value(sortTitle);
  static Insertable<TrackRow> custom({
    Expression<String>? id,
    Expression<String>? title,
    Expression<String>? artistText,
    Expression<String>? albumText,
    Expression<String>? albumArtist,
    Expression<String>? composer,
    Expression<String>? genre,
    Expression<int>? year,
    Expression<int>? trackNo,
    Expression<int>? discNo,
    Expression<int>? durationMs,
    Expression<String>? uri,
    Expression<String>? path,
    Expression<int>? modifiedMs,
    Expression<String>? format,
    Expression<int>? bpm,
    Expression<String>? source,
    Expression<bool>? available,
    Expression<int>? ordinal,
    Expression<String>? titleNorm,
    Expression<String>? sortTitle,
    Expression<String>? artPath,
    Expression<String>? folder,
    Expression<int>? sizeBytes,
    Expression<String>? url,
    Expression<String>? fileName,
    Expression<int>? bitrate,
    Expression<int>? sampleRate,
    Expression<double>? replayGainDb,
    Expression<String>? mbids,
    Expression<String>? rawJson,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (title != null) 'title': title,
      if (artistText != null) 'artist_text': artistText,
      if (albumText != null) 'album_text': albumText,
      if (albumArtist != null) 'album_artist': albumArtist,
      if (composer != null) 'composer': composer,
      if (genre != null) 'genre': genre,
      if (year != null) 'year': year,
      if (trackNo != null) 'track_no': trackNo,
      if (discNo != null) 'disc_no': discNo,
      if (durationMs != null) 'duration_ms': durationMs,
      if (uri != null) 'uri': uri,
      if (path != null) 'path': path,
      if (modifiedMs != null) 'modified_ms': modifiedMs,
      if (format != null) 'format': format,
      if (bpm != null) 'bpm': bpm,
      if (source != null) 'source': source,
      if (available != null) 'available': available,
      if (ordinal != null) 'ordinal': ordinal,
      if (titleNorm != null) 'title_norm': titleNorm,
      if (sortTitle != null) 'sort_title': sortTitle,
      if (artPath != null) 'art_path': artPath,
      if (folder != null) 'folder': folder,
      if (sizeBytes != null) 'size_bytes': sizeBytes,
      if (url != null) 'url': url,
      if (fileName != null) 'file_name': fileName,
      if (bitrate != null) 'bitrate': bitrate,
      if (sampleRate != null) 'sample_rate': sampleRate,
      if (replayGainDb != null) 'replay_gain_db': replayGainDb,
      if (mbids != null) 'mbids': mbids,
      if (rawJson != null) 'raw_json': rawJson,
      if (rowid != null) 'rowid': rowid,
    });
  }

  TracksCompanion copyWith({
    Value<String>? id,
    Value<String>? title,
    Value<String>? artistText,
    Value<String>? albumText,
    Value<String>? albumArtist,
    Value<String>? composer,
    Value<String>? genre,
    Value<int>? year,
    Value<int>? trackNo,
    Value<int>? discNo,
    Value<int>? durationMs,
    Value<String>? uri,
    Value<String>? path,
    Value<int>? modifiedMs,
    Value<String>? format,
    Value<int>? bpm,
    Value<String>? source,
    Value<bool>? available,
    Value<int>? ordinal,
    Value<String>? titleNorm,
    Value<String>? sortTitle,
    Value<String>? artPath,
    Value<String>? folder,
    Value<int>? sizeBytes,
    Value<String>? url,
    Value<String>? fileName,
    Value<int>? bitrate,
    Value<int>? sampleRate,
    Value<double>? replayGainDb,
    Value<String?>? mbids,
    Value<String?>? rawJson,
    Value<int>? rowid,
  }) {
    return TracksCompanion(
      id: id ?? this.id,
      title: title ?? this.title,
      artistText: artistText ?? this.artistText,
      albumText: albumText ?? this.albumText,
      albumArtist: albumArtist ?? this.albumArtist,
      composer: composer ?? this.composer,
      genre: genre ?? this.genre,
      year: year ?? this.year,
      trackNo: trackNo ?? this.trackNo,
      discNo: discNo ?? this.discNo,
      durationMs: durationMs ?? this.durationMs,
      uri: uri ?? this.uri,
      path: path ?? this.path,
      modifiedMs: modifiedMs ?? this.modifiedMs,
      format: format ?? this.format,
      bpm: bpm ?? this.bpm,
      source: source ?? this.source,
      available: available ?? this.available,
      ordinal: ordinal ?? this.ordinal,
      titleNorm: titleNorm ?? this.titleNorm,
      sortTitle: sortTitle ?? this.sortTitle,
      artPath: artPath ?? this.artPath,
      folder: folder ?? this.folder,
      sizeBytes: sizeBytes ?? this.sizeBytes,
      url: url ?? this.url,
      fileName: fileName ?? this.fileName,
      bitrate: bitrate ?? this.bitrate,
      sampleRate: sampleRate ?? this.sampleRate,
      replayGainDb: replayGainDb ?? this.replayGainDb,
      mbids: mbids ?? this.mbids,
      rawJson: rawJson ?? this.rawJson,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (title.present) {
      map['title'] = Variable<String>(title.value);
    }
    if (artistText.present) {
      map['artist_text'] = Variable<String>(artistText.value);
    }
    if (albumText.present) {
      map['album_text'] = Variable<String>(albumText.value);
    }
    if (albumArtist.present) {
      map['album_artist'] = Variable<String>(albumArtist.value);
    }
    if (composer.present) {
      map['composer'] = Variable<String>(composer.value);
    }
    if (genre.present) {
      map['genre'] = Variable<String>(genre.value);
    }
    if (year.present) {
      map['year'] = Variable<int>(year.value);
    }
    if (trackNo.present) {
      map['track_no'] = Variable<int>(trackNo.value);
    }
    if (discNo.present) {
      map['disc_no'] = Variable<int>(discNo.value);
    }
    if (durationMs.present) {
      map['duration_ms'] = Variable<int>(durationMs.value);
    }
    if (uri.present) {
      map['uri'] = Variable<String>(uri.value);
    }
    if (path.present) {
      map['path'] = Variable<String>(path.value);
    }
    if (modifiedMs.present) {
      map['modified_ms'] = Variable<int>(modifiedMs.value);
    }
    if (format.present) {
      map['format'] = Variable<String>(format.value);
    }
    if (bpm.present) {
      map['bpm'] = Variable<int>(bpm.value);
    }
    if (source.present) {
      map['source'] = Variable<String>(source.value);
    }
    if (available.present) {
      map['available'] = Variable<bool>(available.value);
    }
    if (ordinal.present) {
      map['ordinal'] = Variable<int>(ordinal.value);
    }
    if (titleNorm.present) {
      map['title_norm'] = Variable<String>(titleNorm.value);
    }
    if (sortTitle.present) {
      map['sort_title'] = Variable<String>(sortTitle.value);
    }
    if (artPath.present) {
      map['art_path'] = Variable<String>(artPath.value);
    }
    if (folder.present) {
      map['folder'] = Variable<String>(folder.value);
    }
    if (sizeBytes.present) {
      map['size_bytes'] = Variable<int>(sizeBytes.value);
    }
    if (url.present) {
      map['url'] = Variable<String>(url.value);
    }
    if (fileName.present) {
      map['file_name'] = Variable<String>(fileName.value);
    }
    if (bitrate.present) {
      map['bitrate'] = Variable<int>(bitrate.value);
    }
    if (sampleRate.present) {
      map['sample_rate'] = Variable<int>(sampleRate.value);
    }
    if (replayGainDb.present) {
      map['replay_gain_db'] = Variable<double>(replayGainDb.value);
    }
    if (mbids.present) {
      map['mbids'] = Variable<String>(mbids.value);
    }
    if (rawJson.present) {
      map['raw_json'] = Variable<String>(rawJson.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('TracksCompanion(')
          ..write('id: $id, ')
          ..write('title: $title, ')
          ..write('artistText: $artistText, ')
          ..write('albumText: $albumText, ')
          ..write('albumArtist: $albumArtist, ')
          ..write('composer: $composer, ')
          ..write('genre: $genre, ')
          ..write('year: $year, ')
          ..write('trackNo: $trackNo, ')
          ..write('discNo: $discNo, ')
          ..write('durationMs: $durationMs, ')
          ..write('uri: $uri, ')
          ..write('path: $path, ')
          ..write('modifiedMs: $modifiedMs, ')
          ..write('format: $format, ')
          ..write('bpm: $bpm, ')
          ..write('source: $source, ')
          ..write('available: $available, ')
          ..write('ordinal: $ordinal, ')
          ..write('titleNorm: $titleNorm, ')
          ..write('sortTitle: $sortTitle, ')
          ..write('artPath: $artPath, ')
          ..write('folder: $folder, ')
          ..write('sizeBytes: $sizeBytes, ')
          ..write('url: $url, ')
          ..write('fileName: $fileName, ')
          ..write('bitrate: $bitrate, ')
          ..write('sampleRate: $sampleRate, ')
          ..write('replayGainDb: $replayGainDb, ')
          ..write('mbids: $mbids, ')
          ..write('rawJson: $rawJson, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $ListsTable extends Lists with TableInfo<$ListsTable, PlaylistRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $ListsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _nameMeta = const VerificationMeta('name');
  @override
  late final GeneratedColumn<String> name = GeneratedColumn<String>(
    'name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways('COLLATE NOCASE'),
  );
  @override
  List<GeneratedColumn> get $columns => [name];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'lists';
  @override
  VerificationContext validateIntegrity(
    Insertable<PlaylistRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('name')) {
      context.handle(
        _nameMeta,
        name.isAcceptableOrUnknown(data['name']!, _nameMeta),
      );
    } else if (isInserting) {
      context.missing(_nameMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {name};
  @override
  PlaylistRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return PlaylistRow(
      name: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}name'],
      )!,
    );
  }

  @override
  $ListsTable createAlias(String alias) {
    return $ListsTable(attachedDatabase, alias);
  }
}

class PlaylistRow extends DataClass implements Insertable<PlaylistRow> {
  /// `COLLATE NOCASE` matches the legacy schema, where playlist names
  /// are unique case-insensitively.
  final String name;
  const PlaylistRow({required this.name});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['name'] = Variable<String>(name);
    return map;
  }

  ListsCompanion toCompanion(bool nullToAbsent) {
    return ListsCompanion(name: Value(name));
  }

  factory PlaylistRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return PlaylistRow(name: serializer.fromJson<String>(json['name']));
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{'name': serializer.toJson<String>(name)};
  }

  PlaylistRow copyWith({String? name}) => PlaylistRow(name: name ?? this.name);
  PlaylistRow copyWithCompanion(ListsCompanion data) {
    return PlaylistRow(name: data.name.present ? data.name.value : this.name);
  }

  @override
  String toString() {
    return (StringBuffer('PlaylistRow(')
          ..write('name: $name')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => name.hashCode;
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is PlaylistRow && other.name == this.name);
}

class ListsCompanion extends UpdateCompanion<PlaylistRow> {
  final Value<String> name;
  final Value<int> rowid;
  const ListsCompanion({
    this.name = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  ListsCompanion.insert({
    required String name,
    this.rowid = const Value.absent(),
  }) : name = Value(name);
  static Insertable<PlaylistRow> custom({
    Expression<String>? name,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (name != null) 'name': name,
      if (rowid != null) 'rowid': rowid,
    });
  }

  ListsCompanion copyWith({Value<String>? name, Value<int>? rowid}) {
    return ListsCompanion(name: name ?? this.name, rowid: rowid ?? this.rowid);
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (name.present) {
      map['name'] = Variable<String>(name.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('ListsCompanion(')
          ..write('name: $name, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $ListEntriesTable extends ListEntries
    with TableInfo<$ListEntriesTable, ListEntryRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $ListEntriesTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _listNameMeta = const VerificationMeta(
    'listName',
  );
  @override
  late final GeneratedColumn<String> listName = GeneratedColumn<String>(
    'list_name',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'COLLATE NOCASE REFERENCES lists (name) ON DELETE CASCADE',
    ),
  );
  static const VerificationMeta _trackIdMeta = const VerificationMeta(
    'trackId',
  );
  @override
  late final GeneratedColumn<String> trackId = GeneratedColumn<String>(
    'track_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'REFERENCES tracks (id) ON DELETE CASCADE',
    ),
  );
  static const VerificationMeta _positionMeta = const VerificationMeta(
    'position',
  );
  @override
  late final GeneratedColumn<int> position = GeneratedColumn<int>(
    'position',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [listName, trackId, position];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'list_entries';
  @override
  VerificationContext validateIntegrity(
    Insertable<ListEntryRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('list_name')) {
      context.handle(
        _listNameMeta,
        listName.isAcceptableOrUnknown(data['list_name']!, _listNameMeta),
      );
    } else if (isInserting) {
      context.missing(_listNameMeta);
    }
    if (data.containsKey('track_id')) {
      context.handle(
        _trackIdMeta,
        trackId.isAcceptableOrUnknown(data['track_id']!, _trackIdMeta),
      );
    } else if (isInserting) {
      context.missing(_trackIdMeta);
    }
    if (data.containsKey('position')) {
      context.handle(
        _positionMeta,
        position.isAcceptableOrUnknown(data['position']!, _positionMeta),
      );
    } else if (isInserting) {
      context.missing(_positionMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {listName, trackId};
  @override
  ListEntryRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return ListEntryRow(
      listName: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}list_name'],
      )!,
      trackId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}track_id'],
      )!,
      position: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}position'],
      )!,
    );
  }

  @override
  $ListEntriesTable createAlias(String alias) {
    return $ListEntriesTable(attachedDatabase, alias);
  }
}

class ListEntryRow extends DataClass implements Insertable<ListEntryRow> {
  final String listName;
  final String trackId;
  final int position;
  const ListEntryRow({
    required this.listName,
    required this.trackId,
    required this.position,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['list_name'] = Variable<String>(listName);
    map['track_id'] = Variable<String>(trackId);
    map['position'] = Variable<int>(position);
    return map;
  }

  ListEntriesCompanion toCompanion(bool nullToAbsent) {
    return ListEntriesCompanion(
      listName: Value(listName),
      trackId: Value(trackId),
      position: Value(position),
    );
  }

  factory ListEntryRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return ListEntryRow(
      listName: serializer.fromJson<String>(json['listName']),
      trackId: serializer.fromJson<String>(json['trackId']),
      position: serializer.fromJson<int>(json['position']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'listName': serializer.toJson<String>(listName),
      'trackId': serializer.toJson<String>(trackId),
      'position': serializer.toJson<int>(position),
    };
  }

  ListEntryRow copyWith({String? listName, String? trackId, int? position}) =>
      ListEntryRow(
        listName: listName ?? this.listName,
        trackId: trackId ?? this.trackId,
        position: position ?? this.position,
      );
  ListEntryRow copyWithCompanion(ListEntriesCompanion data) {
    return ListEntryRow(
      listName: data.listName.present ? data.listName.value : this.listName,
      trackId: data.trackId.present ? data.trackId.value : this.trackId,
      position: data.position.present ? data.position.value : this.position,
    );
  }

  @override
  String toString() {
    return (StringBuffer('ListEntryRow(')
          ..write('listName: $listName, ')
          ..write('trackId: $trackId, ')
          ..write('position: $position')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(listName, trackId, position);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ListEntryRow &&
          other.listName == this.listName &&
          other.trackId == this.trackId &&
          other.position == this.position);
}

class ListEntriesCompanion extends UpdateCompanion<ListEntryRow> {
  final Value<String> listName;
  final Value<String> trackId;
  final Value<int> position;
  final Value<int> rowid;
  const ListEntriesCompanion({
    this.listName = const Value.absent(),
    this.trackId = const Value.absent(),
    this.position = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  ListEntriesCompanion.insert({
    required String listName,
    required String trackId,
    required int position,
    this.rowid = const Value.absent(),
  }) : listName = Value(listName),
       trackId = Value(trackId),
       position = Value(position);
  static Insertable<ListEntryRow> custom({
    Expression<String>? listName,
    Expression<String>? trackId,
    Expression<int>? position,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (listName != null) 'list_name': listName,
      if (trackId != null) 'track_id': trackId,
      if (position != null) 'position': position,
      if (rowid != null) 'rowid': rowid,
    });
  }

  ListEntriesCompanion copyWith({
    Value<String>? listName,
    Value<String>? trackId,
    Value<int>? position,
    Value<int>? rowid,
  }) {
    return ListEntriesCompanion(
      listName: listName ?? this.listName,
      trackId: trackId ?? this.trackId,
      position: position ?? this.position,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (listName.present) {
      map['list_name'] = Variable<String>(listName.value);
    }
    if (trackId.present) {
      map['track_id'] = Variable<String>(trackId.value);
    }
    if (position.present) {
      map['position'] = Variable<int>(position.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('ListEntriesCompanion(')
          ..write('listName: $listName, ')
          ..write('trackId: $trackId, ')
          ..write('position: $position, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $ListensTable extends Listens with TableInfo<$ListensTable, ListenRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $ListensTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<int> id = GeneratedColumn<int>(
    'id',
    aliasedName,
    false,
    hasAutoIncrement: true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'PRIMARY KEY AUTOINCREMENT',
    ),
  );
  static const VerificationMeta _trackIdMeta = const VerificationMeta(
    'trackId',
  );
  @override
  late final GeneratedColumn<String> trackId = GeneratedColumn<String>(
    'track_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _stampMeta = const VerificationMeta('stamp');
  @override
  late final GeneratedColumn<int> stamp = GeneratedColumn<int>(
    'stamp',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _secondsMeta = const VerificationMeta(
    'seconds',
  );
  @override
  late final GeneratedColumn<int> seconds = GeneratedColumn<int>(
    'seconds',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [id, trackId, stamp, seconds];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'listens';
  @override
  VerificationContext validateIntegrity(
    Insertable<ListenRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    }
    if (data.containsKey('track_id')) {
      context.handle(
        _trackIdMeta,
        trackId.isAcceptableOrUnknown(data['track_id']!, _trackIdMeta),
      );
    } else if (isInserting) {
      context.missing(_trackIdMeta);
    }
    if (data.containsKey('stamp')) {
      context.handle(
        _stampMeta,
        stamp.isAcceptableOrUnknown(data['stamp']!, _stampMeta),
      );
    } else if (isInserting) {
      context.missing(_stampMeta);
    }
    if (data.containsKey('seconds')) {
      context.handle(
        _secondsMeta,
        seconds.isAcceptableOrUnknown(data['seconds']!, _secondsMeta),
      );
    } else if (isInserting) {
      context.missing(_secondsMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  ListenRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return ListenRow(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}id'],
      )!,
      trackId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}track_id'],
      )!,
      stamp: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}stamp'],
      )!,
      seconds: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}seconds'],
      )!,
    );
  }

  @override
  $ListensTable createAlias(String alias) {
    return $ListensTable(attachedDatabase, alias);
  }
}

class ListenRow extends DataClass implements Insertable<ListenRow> {
  /// Surrogate key preserving the legacy row's rowid on import, which is
  /// what makes re-running the importer idempotent for this table (the
  /// legacy `listens` table has no primary key of its own).
  final int id;
  final String trackId;
  final int stamp;
  final int seconds;
  const ListenRow({
    required this.id,
    required this.trackId,
    required this.stamp,
    required this.seconds,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<int>(id);
    map['track_id'] = Variable<String>(trackId);
    map['stamp'] = Variable<int>(stamp);
    map['seconds'] = Variable<int>(seconds);
    return map;
  }

  ListensCompanion toCompanion(bool nullToAbsent) {
    return ListensCompanion(
      id: Value(id),
      trackId: Value(trackId),
      stamp: Value(stamp),
      seconds: Value(seconds),
    );
  }

  factory ListenRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return ListenRow(
      id: serializer.fromJson<int>(json['id']),
      trackId: serializer.fromJson<String>(json['trackId']),
      stamp: serializer.fromJson<int>(json['stamp']),
      seconds: serializer.fromJson<int>(json['seconds']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<int>(id),
      'trackId': serializer.toJson<String>(trackId),
      'stamp': serializer.toJson<int>(stamp),
      'seconds': serializer.toJson<int>(seconds),
    };
  }

  ListenRow copyWith({int? id, String? trackId, int? stamp, int? seconds}) =>
      ListenRow(
        id: id ?? this.id,
        trackId: trackId ?? this.trackId,
        stamp: stamp ?? this.stamp,
        seconds: seconds ?? this.seconds,
      );
  ListenRow copyWithCompanion(ListensCompanion data) {
    return ListenRow(
      id: data.id.present ? data.id.value : this.id,
      trackId: data.trackId.present ? data.trackId.value : this.trackId,
      stamp: data.stamp.present ? data.stamp.value : this.stamp,
      seconds: data.seconds.present ? data.seconds.value : this.seconds,
    );
  }

  @override
  String toString() {
    return (StringBuffer('ListenRow(')
          ..write('id: $id, ')
          ..write('trackId: $trackId, ')
          ..write('stamp: $stamp, ')
          ..write('seconds: $seconds')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, trackId, stamp, seconds);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ListenRow &&
          other.id == this.id &&
          other.trackId == this.trackId &&
          other.stamp == this.stamp &&
          other.seconds == this.seconds);
}

class ListensCompanion extends UpdateCompanion<ListenRow> {
  final Value<int> id;
  final Value<String> trackId;
  final Value<int> stamp;
  final Value<int> seconds;
  const ListensCompanion({
    this.id = const Value.absent(),
    this.trackId = const Value.absent(),
    this.stamp = const Value.absent(),
    this.seconds = const Value.absent(),
  });
  ListensCompanion.insert({
    this.id = const Value.absent(),
    required String trackId,
    required int stamp,
    required int seconds,
  }) : trackId = Value(trackId),
       stamp = Value(stamp),
       seconds = Value(seconds);
  static Insertable<ListenRow> custom({
    Expression<int>? id,
    Expression<String>? trackId,
    Expression<int>? stamp,
    Expression<int>? seconds,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (trackId != null) 'track_id': trackId,
      if (stamp != null) 'stamp': stamp,
      if (seconds != null) 'seconds': seconds,
    });
  }

  ListensCompanion copyWith({
    Value<int>? id,
    Value<String>? trackId,
    Value<int>? stamp,
    Value<int>? seconds,
  }) {
    return ListensCompanion(
      id: id ?? this.id,
      trackId: trackId ?? this.trackId,
      stamp: stamp ?? this.stamp,
      seconds: seconds ?? this.seconds,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<int>(id.value);
    }
    if (trackId.present) {
      map['track_id'] = Variable<String>(trackId.value);
    }
    if (stamp.present) {
      map['stamp'] = Variable<int>(stamp.value);
    }
    if (seconds.present) {
      map['seconds'] = Variable<int>(seconds.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('ListensCompanion(')
          ..write('id: $id, ')
          ..write('trackId: $trackId, ')
          ..write('stamp: $stamp, ')
          ..write('seconds: $seconds')
          ..write(')'))
        .toString();
  }
}

class $LyricsTable extends Lyrics with TableInfo<$LyricsTable, LyricRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $LyricsTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _trackIdMeta = const VerificationMeta(
    'trackId',
  );
  @override
  late final GeneratedColumn<String> trackId = GeneratedColumn<String>(
    'track_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _bodyMeta = const VerificationMeta('body');
  @override
  late final GeneratedColumn<String> body = GeneratedColumn<String>(
    'body',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _sourceMeta = const VerificationMeta('source');
  @override
  late final GeneratedColumn<String> source = GeneratedColumn<String>(
    'source',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _fetchedAtMeta = const VerificationMeta(
    'fetchedAt',
  );
  @override
  late final GeneratedColumn<int> fetchedAt = GeneratedColumn<int>(
    'fetched_at',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [trackId, body, source, fetchedAt];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'lyrics';
  @override
  VerificationContext validateIntegrity(
    Insertable<LyricRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('track_id')) {
      context.handle(
        _trackIdMeta,
        trackId.isAcceptableOrUnknown(data['track_id']!, _trackIdMeta),
      );
    } else if (isInserting) {
      context.missing(_trackIdMeta);
    }
    if (data.containsKey('body')) {
      context.handle(
        _bodyMeta,
        body.isAcceptableOrUnknown(data['body']!, _bodyMeta),
      );
    } else if (isInserting) {
      context.missing(_bodyMeta);
    }
    if (data.containsKey('source')) {
      context.handle(
        _sourceMeta,
        source.isAcceptableOrUnknown(data['source']!, _sourceMeta),
      );
    }
    if (data.containsKey('fetched_at')) {
      context.handle(
        _fetchedAtMeta,
        fetchedAt.isAcceptableOrUnknown(data['fetched_at']!, _fetchedAtMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {trackId};
  @override
  LyricRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return LyricRow(
      trackId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}track_id'],
      )!,
      body: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}body'],
      )!,
      source: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}source'],
      ),
      fetchedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}fetched_at'],
      ),
    );
  }

  @override
  $LyricsTable createAlias(String alias) {
    return $LyricsTable(attachedDatabase, alias);
  }
}

class LyricRow extends DataClass implements Insertable<LyricRow> {
  final String trackId;

  /// Legacy `lyric.body`; `source`/`fetchedAt` are null for rows that
  /// originated in the sqflite schema (they had no such columns).
  final String body;
  final String? source;
  final int? fetchedAt;
  const LyricRow({
    required this.trackId,
    required this.body,
    this.source,
    this.fetchedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['track_id'] = Variable<String>(trackId);
    map['body'] = Variable<String>(body);
    if (!nullToAbsent || source != null) {
      map['source'] = Variable<String>(source);
    }
    if (!nullToAbsent || fetchedAt != null) {
      map['fetched_at'] = Variable<int>(fetchedAt);
    }
    return map;
  }

  LyricsCompanion toCompanion(bool nullToAbsent) {
    return LyricsCompanion(
      trackId: Value(trackId),
      body: Value(body),
      source: source == null && nullToAbsent
          ? const Value.absent()
          : Value(source),
      fetchedAt: fetchedAt == null && nullToAbsent
          ? const Value.absent()
          : Value(fetchedAt),
    );
  }

  factory LyricRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return LyricRow(
      trackId: serializer.fromJson<String>(json['trackId']),
      body: serializer.fromJson<String>(json['body']),
      source: serializer.fromJson<String?>(json['source']),
      fetchedAt: serializer.fromJson<int?>(json['fetchedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'trackId': serializer.toJson<String>(trackId),
      'body': serializer.toJson<String>(body),
      'source': serializer.toJson<String?>(source),
      'fetchedAt': serializer.toJson<int?>(fetchedAt),
    };
  }

  LyricRow copyWith({
    String? trackId,
    String? body,
    Value<String?> source = const Value.absent(),
    Value<int?> fetchedAt = const Value.absent(),
  }) => LyricRow(
    trackId: trackId ?? this.trackId,
    body: body ?? this.body,
    source: source.present ? source.value : this.source,
    fetchedAt: fetchedAt.present ? fetchedAt.value : this.fetchedAt,
  );
  LyricRow copyWithCompanion(LyricsCompanion data) {
    return LyricRow(
      trackId: data.trackId.present ? data.trackId.value : this.trackId,
      body: data.body.present ? data.body.value : this.body,
      source: data.source.present ? data.source.value : this.source,
      fetchedAt: data.fetchedAt.present ? data.fetchedAt.value : this.fetchedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('LyricRow(')
          ..write('trackId: $trackId, ')
          ..write('body: $body, ')
          ..write('source: $source, ')
          ..write('fetchedAt: $fetchedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(trackId, body, source, fetchedAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is LyricRow &&
          other.trackId == this.trackId &&
          other.body == this.body &&
          other.source == this.source &&
          other.fetchedAt == this.fetchedAt);
}

class LyricsCompanion extends UpdateCompanion<LyricRow> {
  final Value<String> trackId;
  final Value<String> body;
  final Value<String?> source;
  final Value<int?> fetchedAt;
  final Value<int> rowid;
  const LyricsCompanion({
    this.trackId = const Value.absent(),
    this.body = const Value.absent(),
    this.source = const Value.absent(),
    this.fetchedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  LyricsCompanion.insert({
    required String trackId,
    required String body,
    this.source = const Value.absent(),
    this.fetchedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : trackId = Value(trackId),
       body = Value(body);
  static Insertable<LyricRow> custom({
    Expression<String>? trackId,
    Expression<String>? body,
    Expression<String>? source,
    Expression<int>? fetchedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (trackId != null) 'track_id': trackId,
      if (body != null) 'body': body,
      if (source != null) 'source': source,
      if (fetchedAt != null) 'fetched_at': fetchedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  LyricsCompanion copyWith({
    Value<String>? trackId,
    Value<String>? body,
    Value<String?>? source,
    Value<int?>? fetchedAt,
    Value<int>? rowid,
  }) {
    return LyricsCompanion(
      trackId: trackId ?? this.trackId,
      body: body ?? this.body,
      source: source ?? this.source,
      fetchedAt: fetchedAt ?? this.fetchedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (trackId.present) {
      map['track_id'] = Variable<String>(trackId.value);
    }
    if (body.present) {
      map['body'] = Variable<String>(body.value);
    }
    if (source.present) {
      map['source'] = Variable<String>(source.value);
    }
    if (fetchedAt.present) {
      map['fetched_at'] = Variable<int>(fetchedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('LyricsCompanion(')
          ..write('trackId: $trackId, ')
          ..write('body: $body, ')
          ..write('source: $source, ')
          ..write('fetchedAt: $fetchedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $BookmarksTable extends Bookmarks
    with TableInfo<$BookmarksTable, BookmarkRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $BookmarksTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<int> id = GeneratedColumn<int>(
    'id',
    aliasedName,
    false,
    hasAutoIncrement: true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'PRIMARY KEY AUTOINCREMENT',
    ),
  );
  static const VerificationMeta _trackIdMeta = const VerificationMeta(
    'trackId',
  );
  @override
  late final GeneratedColumn<String> trackId = GeneratedColumn<String>(
    'track_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _msMeta = const VerificationMeta('ms');
  @override
  late final GeneratedColumn<int> ms = GeneratedColumn<int>(
    'ms',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [id, trackId, ms];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'bookmarks';
  @override
  VerificationContext validateIntegrity(
    Insertable<BookmarkRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    }
    if (data.containsKey('track_id')) {
      context.handle(
        _trackIdMeta,
        trackId.isAcceptableOrUnknown(data['track_id']!, _trackIdMeta),
      );
    } else if (isInserting) {
      context.missing(_trackIdMeta);
    }
    if (data.containsKey('ms')) {
      context.handle(_msMeta, ms.isAcceptableOrUnknown(data['ms']!, _msMeta));
    } else if (isInserting) {
      context.missing(_msMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  BookmarkRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return BookmarkRow(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}id'],
      )!,
      trackId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}track_id'],
      )!,
      ms: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}ms'],
      )!,
    );
  }

  @override
  $BookmarksTable createAlias(String alias) {
    return $BookmarksTable(attachedDatabase, alias);
  }
}

class BookmarkRow extends DataClass implements Insertable<BookmarkRow> {
  final int id;
  final String trackId;
  final int ms;
  const BookmarkRow({
    required this.id,
    required this.trackId,
    required this.ms,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<int>(id);
    map['track_id'] = Variable<String>(trackId);
    map['ms'] = Variable<int>(ms);
    return map;
  }

  BookmarksCompanion toCompanion(bool nullToAbsent) {
    return BookmarksCompanion(
      id: Value(id),
      trackId: Value(trackId),
      ms: Value(ms),
    );
  }

  factory BookmarkRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return BookmarkRow(
      id: serializer.fromJson<int>(json['id']),
      trackId: serializer.fromJson<String>(json['trackId']),
      ms: serializer.fromJson<int>(json['ms']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<int>(id),
      'trackId': serializer.toJson<String>(trackId),
      'ms': serializer.toJson<int>(ms),
    };
  }

  BookmarkRow copyWith({int? id, String? trackId, int? ms}) => BookmarkRow(
    id: id ?? this.id,
    trackId: trackId ?? this.trackId,
    ms: ms ?? this.ms,
  );
  BookmarkRow copyWithCompanion(BookmarksCompanion data) {
    return BookmarkRow(
      id: data.id.present ? data.id.value : this.id,
      trackId: data.trackId.present ? data.trackId.value : this.trackId,
      ms: data.ms.present ? data.ms.value : this.ms,
    );
  }

  @override
  String toString() {
    return (StringBuffer('BookmarkRow(')
          ..write('id: $id, ')
          ..write('trackId: $trackId, ')
          ..write('ms: $ms')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, trackId, ms);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is BookmarkRow &&
          other.id == this.id &&
          other.trackId == this.trackId &&
          other.ms == this.ms);
}

class BookmarksCompanion extends UpdateCompanion<BookmarkRow> {
  final Value<int> id;
  final Value<String> trackId;
  final Value<int> ms;
  const BookmarksCompanion({
    this.id = const Value.absent(),
    this.trackId = const Value.absent(),
    this.ms = const Value.absent(),
  });
  BookmarksCompanion.insert({
    this.id = const Value.absent(),
    required String trackId,
    required int ms,
  }) : trackId = Value(trackId),
       ms = Value(ms);
  static Insertable<BookmarkRow> custom({
    Expression<int>? id,
    Expression<String>? trackId,
    Expression<int>? ms,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (trackId != null) 'track_id': trackId,
      if (ms != null) 'ms': ms,
    });
  }

  BookmarksCompanion copyWith({
    Value<int>? id,
    Value<String>? trackId,
    Value<int>? ms,
  }) {
    return BookmarksCompanion(
      id: id ?? this.id,
      trackId: trackId ?? this.trackId,
      ms: ms ?? this.ms,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<int>(id.value);
    }
    if (trackId.present) {
      map['track_id'] = Variable<String>(trackId.value);
    }
    if (ms.present) {
      map['ms'] = Variable<int>(ms.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('BookmarksCompanion(')
          ..write('id: $id, ')
          ..write('trackId: $trackId, ')
          ..write('ms: $ms')
          ..write(')'))
        .toString();
  }
}

abstract class _$AppDatabase extends GeneratedDatabase {
  _$AppDatabase(QueryExecutor e) : super(e);
  $AppDatabaseManager get managers => $AppDatabaseManager(this);
  late final $TracksTable tracks = $TracksTable(this);
  late final $ListsTable lists = $ListsTable(this);
  late final $ListEntriesTable listEntries = $ListEntriesTable(this);
  late final $ListensTable listens = $ListensTable(this);
  late final $LyricsTable lyrics = $LyricsTable(this);
  late final $BookmarksTable bookmarks = $BookmarksTable(this);
  late final Index tracksAvailableOrdinal = Index(
    'tracks_available_ordinal',
    'CREATE INDEX tracks_available_ordinal ON tracks (available, ordinal)',
  );
  late final Index tracksSortTitle = Index(
    'tracks_sort_title',
    'CREATE INDEX tracks_sort_title ON tracks (sort_title)',
  );
  late final Index tracksTitleNorm = Index(
    'tracks_title_norm',
    'CREATE INDEX tracks_title_norm ON tracks (title_norm)',
  );
  late final Index listEntriesListPosition = Index(
    'list_entries_list_position',
    'CREATE INDEX list_entries_list_position ON list_entries (list_name, position)',
  );
  late final Index listensTrackStamp = Index(
    'listens_track_stamp',
    'CREATE INDEX listens_track_stamp ON listens (track_id, stamp DESC)',
  );
  late final Index bookmarksTrackMs = Index(
    'bookmarks_track_ms',
    'CREATE INDEX bookmarks_track_ms ON bookmarks (track_id, ms)',
  );
  @override
  Iterable<TableInfo<Table, Object?>> get allTables =>
      allSchemaEntities.whereType<TableInfo<Table, Object?>>();
  @override
  List<DatabaseSchemaEntity> get allSchemaEntities => [
    tracks,
    lists,
    listEntries,
    listens,
    lyrics,
    bookmarks,
    tracksAvailableOrdinal,
    tracksSortTitle,
    tracksTitleNorm,
    listEntriesListPosition,
    listensTrackStamp,
    bookmarksTrackMs,
  ];
  @override
  StreamQueryUpdateRules get streamUpdateRules => const StreamQueryUpdateRules([
    WritePropagation(
      on: TableUpdateQuery.onTableName(
        'lists',
        limitUpdateKind: UpdateKind.delete,
      ),
      result: [TableUpdate('list_entries', kind: UpdateKind.delete)],
    ),
    WritePropagation(
      on: TableUpdateQuery.onTableName(
        'tracks',
        limitUpdateKind: UpdateKind.delete,
      ),
      result: [TableUpdate('list_entries', kind: UpdateKind.delete)],
    ),
  ]);
}

typedef $$TracksTableCreateCompanionBuilder = TracksCompanion Function({
  required String id,
  required String title,
  Value<String> artistText,
  Value<String> albumText,
  Value<String> albumArtist,
  Value<String> composer,
  Value<String> genre,
  Value<int> year,
  Value<int> trackNo,
  Value<int> discNo,
  Value<int> durationMs,
  Value<String> uri,
  Value<String> path,
  Value<int> modifiedMs,
  Value<String> format,
  Value<int> bpm,
  required String source,
  Value<bool> available,
  Value<int> ordinal,
  required String titleNorm,
  required String sortTitle,
  Value<String> artPath,
  Value<String> folder,
  Value<int> sizeBytes,
  Value<String> url,
  Value<String> fileName,
  Value<int> bitrate,
  Value<int> sampleRate,
  Value<double> replayGainDb,
  Value<String?> mbids,
  Value<String?> rawJson,
  Value<int> rowid,
});
typedef $$TracksTableUpdateCompanionBuilder = TracksCompanion Function({
  Value<String> id,
  Value<String> title,
  Value<String> artistText,
  Value<String> albumText,
  Value<String> albumArtist,
  Value<String> composer,
  Value<String> genre,
  Value<int> year,
  Value<int> trackNo,
  Value<int> discNo,
  Value<int> durationMs,
  Value<String> uri,
  Value<String> path,
  Value<int> modifiedMs,
  Value<String> format,
  Value<int> bpm,
  Value<String> source,
  Value<bool> available,
  Value<int> ordinal,
  Value<String> titleNorm,
  Value<String> sortTitle,
  Value<String> artPath,
  Value<String> folder,
  Value<int> sizeBytes,
  Value<String> url,
  Value<String> fileName,
  Value<int> bitrate,
  Value<int> sampleRate,
  Value<double> replayGainDb,
  Value<String?> mbids,
  Value<String?> rawJson,
  Value<int> rowid,
});

final class $$TracksTableReferences
    extends BaseReferences<_$AppDatabase, $TracksTable, TrackRow> {
  $$TracksTableReferences(super.$_db, super.$_table, super.$_typedResult);

  static MultiTypedResultKey<$ListEntriesTable, List<ListEntryRow>>
  _listEntriesRefsTable(_$AppDatabase db) => MultiTypedResultKey.fromTable(
    db.listEntries,
    aliasName: 'tracks__id__list_entries__track_id',
  );

  $$ListEntriesTableProcessedTableManager get listEntriesRefs {
    final manager = $$ListEntriesTableTableManager(
      $_db,
      $_db.listEntries,
    ).filter((f) => f.trackId.id.sqlEquals($_itemColumn<String>('id')!));

    final cache = $_typedResult.readTableOrNull(_listEntriesRefsTable($_db));
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: cache),
    );
  }
}

class $$TracksTableFilterComposer
    extends Composer<_$AppDatabase, $TracksTable> {
  $$TracksTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get title => $composableBuilder(
    column: $table.title,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get artistText => $composableBuilder(
    column: $table.artistText,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get albumText => $composableBuilder(
    column: $table.albumText,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get albumArtist => $composableBuilder(
    column: $table.albumArtist,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get composer => $composableBuilder(
    column: $table.composer,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get genre => $composableBuilder(
    column: $table.genre,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get year => $composableBuilder(
    column: $table.year,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get trackNo => $composableBuilder(
    column: $table.trackNo,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get discNo => $composableBuilder(
    column: $table.discNo,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get durationMs => $composableBuilder(
    column: $table.durationMs,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get uri => $composableBuilder(
    column: $table.uri,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get path => $composableBuilder(
    column: $table.path,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get modifiedMs => $composableBuilder(
    column: $table.modifiedMs,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get format => $composableBuilder(
    column: $table.format,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get bpm => $composableBuilder(
    column: $table.bpm,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get source => $composableBuilder(
    column: $table.source,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get available => $composableBuilder(
    column: $table.available,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get ordinal => $composableBuilder(
    column: $table.ordinal,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get titleNorm => $composableBuilder(
    column: $table.titleNorm,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get sortTitle => $composableBuilder(
    column: $table.sortTitle,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get artPath => $composableBuilder(
    column: $table.artPath,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get folder => $composableBuilder(
    column: $table.folder,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get sizeBytes => $composableBuilder(
    column: $table.sizeBytes,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get url => $composableBuilder(
    column: $table.url,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get fileName => $composableBuilder(
    column: $table.fileName,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get bitrate => $composableBuilder(
    column: $table.bitrate,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get sampleRate => $composableBuilder(
    column: $table.sampleRate,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<double> get replayGainDb => $composableBuilder(
    column: $table.replayGainDb,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get mbids => $composableBuilder(
    column: $table.mbids,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get rawJson => $composableBuilder(
    column: $table.rawJson,
    builder: (column) => ColumnFilters(column),
  );

  Expression<bool> listEntriesRefs(
    Expression<bool> Function($$ListEntriesTableFilterComposer f) f,
  ) {
    final $$ListEntriesTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.listEntries,
      getReferencedColumn: (t) => t.trackId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$ListEntriesTableFilterComposer(
            $db: $db,
            $table: $db.listEntries,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $$TracksTableOrderingComposer
    extends Composer<_$AppDatabase, $TracksTable> {
  $$TracksTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get title => $composableBuilder(
    column: $table.title,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get artistText => $composableBuilder(
    column: $table.artistText,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get albumText => $composableBuilder(
    column: $table.albumText,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get albumArtist => $composableBuilder(
    column: $table.albumArtist,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get composer => $composableBuilder(
    column: $table.composer,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get genre => $composableBuilder(
    column: $table.genre,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get year => $composableBuilder(
    column: $table.year,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get trackNo => $composableBuilder(
    column: $table.trackNo,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get discNo => $composableBuilder(
    column: $table.discNo,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get durationMs => $composableBuilder(
    column: $table.durationMs,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get uri => $composableBuilder(
    column: $table.uri,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get path => $composableBuilder(
    column: $table.path,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get modifiedMs => $composableBuilder(
    column: $table.modifiedMs,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get format => $composableBuilder(
    column: $table.format,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get bpm => $composableBuilder(
    column: $table.bpm,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get source => $composableBuilder(
    column: $table.source,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get available => $composableBuilder(
    column: $table.available,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get ordinal => $composableBuilder(
    column: $table.ordinal,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get titleNorm => $composableBuilder(
    column: $table.titleNorm,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get sortTitle => $composableBuilder(
    column: $table.sortTitle,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get artPath => $composableBuilder(
    column: $table.artPath,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get folder => $composableBuilder(
    column: $table.folder,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get sizeBytes => $composableBuilder(
    column: $table.sizeBytes,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get url => $composableBuilder(
    column: $table.url,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get fileName => $composableBuilder(
    column: $table.fileName,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get bitrate => $composableBuilder(
    column: $table.bitrate,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get sampleRate => $composableBuilder(
    column: $table.sampleRate,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<double> get replayGainDb => $composableBuilder(
    column: $table.replayGainDb,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get mbids => $composableBuilder(
    column: $table.mbids,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get rawJson => $composableBuilder(
    column: $table.rawJson,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$TracksTableAnnotationComposer
    extends Composer<_$AppDatabase, $TracksTable> {
  $$TracksTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get title =>
      $composableBuilder(column: $table.title, builder: (column) => column);

  GeneratedColumn<String> get artistText => $composableBuilder(
    column: $table.artistText,
    builder: (column) => column,
  );

  GeneratedColumn<String> get albumText =>
      $composableBuilder(column: $table.albumText, builder: (column) => column);

  GeneratedColumn<String> get albumArtist => $composableBuilder(
    column: $table.albumArtist,
    builder: (column) => column,
  );

  GeneratedColumn<String> get composer =>
      $composableBuilder(column: $table.composer, builder: (column) => column);

  GeneratedColumn<String> get genre =>
      $composableBuilder(column: $table.genre, builder: (column) => column);

  GeneratedColumn<int> get year =>
      $composableBuilder(column: $table.year, builder: (column) => column);

  GeneratedColumn<int> get trackNo =>
      $composableBuilder(column: $table.trackNo, builder: (column) => column);

  GeneratedColumn<int> get discNo =>
      $composableBuilder(column: $table.discNo, builder: (column) => column);

  GeneratedColumn<int> get durationMs => $composableBuilder(
    column: $table.durationMs,
    builder: (column) => column,
  );

  GeneratedColumn<String> get uri =>
      $composableBuilder(column: $table.uri, builder: (column) => column);

  GeneratedColumn<String> get path =>
      $composableBuilder(column: $table.path, builder: (column) => column);

  GeneratedColumn<int> get modifiedMs => $composableBuilder(
    column: $table.modifiedMs,
    builder: (column) => column,
  );

  GeneratedColumn<String> get format =>
      $composableBuilder(column: $table.format, builder: (column) => column);

  GeneratedColumn<int> get bpm =>
      $composableBuilder(column: $table.bpm, builder: (column) => column);

  GeneratedColumn<String> get source =>
      $composableBuilder(column: $table.source, builder: (column) => column);

  GeneratedColumn<bool> get available =>
      $composableBuilder(column: $table.available, builder: (column) => column);

  GeneratedColumn<int> get ordinal =>
      $composableBuilder(column: $table.ordinal, builder: (column) => column);

  GeneratedColumn<String> get titleNorm =>
      $composableBuilder(column: $table.titleNorm, builder: (column) => column);

  GeneratedColumn<String> get sortTitle =>
      $composableBuilder(column: $table.sortTitle, builder: (column) => column);

  GeneratedColumn<String> get artPath =>
      $composableBuilder(column: $table.artPath, builder: (column) => column);

  GeneratedColumn<String> get folder =>
      $composableBuilder(column: $table.folder, builder: (column) => column);

  GeneratedColumn<int> get sizeBytes =>
      $composableBuilder(column: $table.sizeBytes, builder: (column) => column);

  GeneratedColumn<String> get url =>
      $composableBuilder(column: $table.url, builder: (column) => column);

  GeneratedColumn<String> get fileName =>
      $composableBuilder(column: $table.fileName, builder: (column) => column);

  GeneratedColumn<int> get bitrate =>
      $composableBuilder(column: $table.bitrate, builder: (column) => column);

  GeneratedColumn<int> get sampleRate => $composableBuilder(
    column: $table.sampleRate,
    builder: (column) => column,
  );

  GeneratedColumn<double> get replayGainDb => $composableBuilder(
    column: $table.replayGainDb,
    builder: (column) => column,
  );

  GeneratedColumn<String> get mbids =>
      $composableBuilder(column: $table.mbids, builder: (column) => column);

  GeneratedColumn<String> get rawJson =>
      $composableBuilder(column: $table.rawJson, builder: (column) => column);

  Expression<T> listEntriesRefs<T extends Object>(
    Expression<T> Function($$ListEntriesTableAnnotationComposer a) f,
  ) {
    final $$ListEntriesTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.id,
      referencedTable: $db.listEntries,
      getReferencedColumn: (t) => t.trackId,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$ListEntriesTableAnnotationComposer(
            $db: $db,
            $table: $db.listEntries,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $$TracksTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $TracksTable,
          TrackRow,
          $$TracksTableFilterComposer,
          $$TracksTableOrderingComposer,
          $$TracksTableAnnotationComposer,
          $$TracksTableCreateCompanionBuilder,
          $$TracksTableUpdateCompanionBuilder,
          (TrackRow, $$TracksTableReferences),
          TrackRow,
          PrefetchHooks Function({bool listEntriesRefs})
        > {
  $$TracksTableTableManager(_$AppDatabase db, $TracksTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$TracksTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$TracksTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$TracksTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> title = const Value.absent(),
                Value<String> artistText = const Value.absent(),
                Value<String> albumText = const Value.absent(),
                Value<String> albumArtist = const Value.absent(),
                Value<String> composer = const Value.absent(),
                Value<String> genre = const Value.absent(),
                Value<int> year = const Value.absent(),
                Value<int> trackNo = const Value.absent(),
                Value<int> discNo = const Value.absent(),
                Value<int> durationMs = const Value.absent(),
                Value<String> uri = const Value.absent(),
                Value<String> path = const Value.absent(),
                Value<int> modifiedMs = const Value.absent(),
                Value<String> format = const Value.absent(),
                Value<int> bpm = const Value.absent(),
                Value<String> source = const Value.absent(),
                Value<bool> available = const Value.absent(),
                Value<int> ordinal = const Value.absent(),
                Value<String> titleNorm = const Value.absent(),
                Value<String> sortTitle = const Value.absent(),
                Value<String> artPath = const Value.absent(),
                Value<String> folder = const Value.absent(),
                Value<int> sizeBytes = const Value.absent(),
                Value<String> url = const Value.absent(),
                Value<String> fileName = const Value.absent(),
                Value<int> bitrate = const Value.absent(),
                Value<int> sampleRate = const Value.absent(),
                Value<double> replayGainDb = const Value.absent(),
                Value<String?> mbids = const Value.absent(),
                Value<String?> rawJson = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => TracksCompanion(
                id: id,
                title: title,
                artistText: artistText,
                albumText: albumText,
                albumArtist: albumArtist,
                composer: composer,
                genre: genre,
                year: year,
                trackNo: trackNo,
                discNo: discNo,
                durationMs: durationMs,
                uri: uri,
                path: path,
                modifiedMs: modifiedMs,
                format: format,
                bpm: bpm,
                source: source,
                available: available,
                ordinal: ordinal,
                titleNorm: titleNorm,
                sortTitle: sortTitle,
                artPath: artPath,
                folder: folder,
                sizeBytes: sizeBytes,
                url: url,
                fileName: fileName,
                bitrate: bitrate,
                sampleRate: sampleRate,
                replayGainDb: replayGainDb,
                mbids: mbids,
                rawJson: rawJson,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String title,
                Value<String> artistText = const Value.absent(),
                Value<String> albumText = const Value.absent(),
                Value<String> albumArtist = const Value.absent(),
                Value<String> composer = const Value.absent(),
                Value<String> genre = const Value.absent(),
                Value<int> year = const Value.absent(),
                Value<int> trackNo = const Value.absent(),
                Value<int> discNo = const Value.absent(),
                Value<int> durationMs = const Value.absent(),
                Value<String> uri = const Value.absent(),
                Value<String> path = const Value.absent(),
                Value<int> modifiedMs = const Value.absent(),
                Value<String> format = const Value.absent(),
                Value<int> bpm = const Value.absent(),
                required String source,
                Value<bool> available = const Value.absent(),
                Value<int> ordinal = const Value.absent(),
                required String titleNorm,
                required String sortTitle,
                Value<String> artPath = const Value.absent(),
                Value<String> folder = const Value.absent(),
                Value<int> sizeBytes = const Value.absent(),
                Value<String> url = const Value.absent(),
                Value<String> fileName = const Value.absent(),
                Value<int> bitrate = const Value.absent(),
                Value<int> sampleRate = const Value.absent(),
                Value<double> replayGainDb = const Value.absent(),
                Value<String?> mbids = const Value.absent(),
                Value<String?> rawJson = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => TracksCompanion.insert(
                id: id,
                title: title,
                artistText: artistText,
                albumText: albumText,
                albumArtist: albumArtist,
                composer: composer,
                genre: genre,
                year: year,
                trackNo: trackNo,
                discNo: discNo,
                durationMs: durationMs,
                uri: uri,
                path: path,
                modifiedMs: modifiedMs,
                format: format,
                bpm: bpm,
                source: source,
                available: available,
                ordinal: ordinal,
                titleNorm: titleNorm,
                sortTitle: sortTitle,
                artPath: artPath,
                folder: folder,
                sizeBytes: sizeBytes,
                url: url,
                fileName: fileName,
                bitrate: bitrate,
                sampleRate: sampleRate,
                replayGainDb: replayGainDb,
                mbids: mbids,
                rawJson: rawJson,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$TracksTable, TrackRow>(table),
                  $$TracksTableReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: ({listEntriesRefs = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [if (listEntriesRefs) db.listEntries],
              addJoins: null,
              getPrefetchedDataCallback: (items) async {
                return [
                  if (listEntriesRefs)
                    await $_getPrefetchedDataByColumns<
                      TrackRow,
                      $TracksTable,
                      ListEntryRow,
                      $ListEntriesTable
                    >(
                      currentTable: table,
                      referencedTable: $$TracksTableReferences
                          ._listEntriesRefsTable(db),
                      managerFromTypedResult: (p0) => $$TracksTableReferences(
                        db,
                        table,
                        p0,
                      ).listEntriesRefs,
                      currentColumn: 'id',
                      referencedColumn: 'track_id',
                      typedResults: items,
                    ),
                ];
              },
            );
          },
        ),
      );
}

typedef $$TracksTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $TracksTable,
      TrackRow,
      $$TracksTableFilterComposer,
      $$TracksTableOrderingComposer,
      $$TracksTableAnnotationComposer,
      $$TracksTableCreateCompanionBuilder,
      $$TracksTableUpdateCompanionBuilder,
      (TrackRow, $$TracksTableReferences),
      TrackRow,
      PrefetchHooks Function({bool listEntriesRefs})
    >;
typedef $$ListsTableCreateCompanionBuilder = ListsCompanion Function({
  required String name,
  Value<int> rowid,
});
typedef $$ListsTableUpdateCompanionBuilder = ListsCompanion Function({
  Value<String> name,
  Value<int> rowid,
});

final class $$ListsTableReferences
    extends BaseReferences<_$AppDatabase, $ListsTable, PlaylistRow> {
  $$ListsTableReferences(super.$_db, super.$_table, super.$_typedResult);

  static MultiTypedResultKey<$ListEntriesTable, List<ListEntryRow>>
  _listEntriesRefsTable(_$AppDatabase db) => MultiTypedResultKey.fromTable(
    db.listEntries,
    aliasName: 'lists__name__list_entries__list_name',
  );

  $$ListEntriesTableProcessedTableManager get listEntriesRefs {
    final manager = $$ListEntriesTableTableManager(
      $_db,
      $_db.listEntries,
    ).filter((f) => f.listName.name.sqlEquals($_itemColumn<String>('name')!));

    final cache = $_typedResult.readTableOrNull(_listEntriesRefsTable($_db));
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: cache),
    );
  }
}

class $$ListsTableFilterComposer extends Composer<_$AppDatabase, $ListsTable> {
  $$ListsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnFilters(column),
  );

  Expression<bool> listEntriesRefs(
    Expression<bool> Function($$ListEntriesTableFilterComposer f) f,
  ) {
    final $$ListEntriesTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.name,
      referencedTable: $db.listEntries,
      getReferencedColumn: (t) => t.listName,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$ListEntriesTableFilterComposer(
            $db: $db,
            $table: $db.listEntries,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $$ListsTableOrderingComposer
    extends Composer<_$AppDatabase, $ListsTable> {
  $$ListsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get name => $composableBuilder(
    column: $table.name,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$ListsTableAnnotationComposer
    extends Composer<_$AppDatabase, $ListsTable> {
  $$ListsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get name =>
      $composableBuilder(column: $table.name, builder: (column) => column);

  Expression<T> listEntriesRefs<T extends Object>(
    Expression<T> Function($$ListEntriesTableAnnotationComposer a) f,
  ) {
    final $$ListEntriesTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.name,
      referencedTable: $db.listEntries,
      getReferencedColumn: (t) => t.listName,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$ListEntriesTableAnnotationComposer(
            $db: $db,
            $table: $db.listEntries,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return f(composer);
  }
}

class $$ListsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $ListsTable,
          PlaylistRow,
          $$ListsTableFilterComposer,
          $$ListsTableOrderingComposer,
          $$ListsTableAnnotationComposer,
          $$ListsTableCreateCompanionBuilder,
          $$ListsTableUpdateCompanionBuilder,
          (PlaylistRow, $$ListsTableReferences),
          PlaylistRow,
          PrefetchHooks Function({bool listEntriesRefs})
        > {
  $$ListsTableTableManager(_$AppDatabase db, $ListsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$ListsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$ListsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$ListsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback: ({
            Value<String> name = const Value.absent(),
            Value<int> rowid = const Value.absent(),
          }) => ListsCompanion(name: name, rowid: rowid),
          createCompanionCallback: ({
            required String name,
            Value<int> rowid = const Value.absent(),
          }) => ListsCompanion.insert(name: name, rowid: rowid),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$ListsTable, PlaylistRow>(table),
                  $$ListsTableReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: ({listEntriesRefs = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [if (listEntriesRefs) db.listEntries],
              addJoins: null,
              getPrefetchedDataCallback: (items) async {
                return [
                  if (listEntriesRefs)
                    await $_getPrefetchedDataByColumns<
                      PlaylistRow,
                      $ListsTable,
                      ListEntryRow,
                      $ListEntriesTable
                    >(
                      currentTable: table,
                      referencedTable: $$ListsTableReferences
                          ._listEntriesRefsTable(db),
                      managerFromTypedResult: (p0) =>
                          $$ListsTableReferences(db, table, p0).listEntriesRefs,
                      currentColumn: 'name',
                      referencedColumn: 'list_name',
                      typedResults: items,
                    ),
                ];
              },
            );
          },
        ),
      );
}

typedef $$ListsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $ListsTable,
      PlaylistRow,
      $$ListsTableFilterComposer,
      $$ListsTableOrderingComposer,
      $$ListsTableAnnotationComposer,
      $$ListsTableCreateCompanionBuilder,
      $$ListsTableUpdateCompanionBuilder,
      (PlaylistRow, $$ListsTableReferences),
      PlaylistRow,
      PrefetchHooks Function({bool listEntriesRefs})
    >;
typedef $$ListEntriesTableCreateCompanionBuilder =
    ListEntriesCompanion Function({
      required String listName,
      required String trackId,
      required int position,
      Value<int> rowid,
    });
typedef $$ListEntriesTableUpdateCompanionBuilder =
    ListEntriesCompanion Function({
      Value<String> listName,
      Value<String> trackId,
      Value<int> position,
      Value<int> rowid,
    });

final class $$ListEntriesTableReferences
    extends BaseReferences<_$AppDatabase, $ListEntriesTable, ListEntryRow> {
  $$ListEntriesTableReferences(super.$_db, super.$_table, super.$_typedResult);

  static $ListsTable _listNameTable(_$AppDatabase db) =>
      db.lists.createAlias('list_entries__list_name__lists__name');

  $$ListsTableProcessedTableManager get listName {
    final $_column = $_itemColumn<String>('list_name')!;

    final manager = $$ListsTableTableManager(
      $_db,
      $_db.lists,
    ).filter((f) => f.name.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_listNameTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: [item]),
    );
  }

  static $TracksTable _trackIdTable(_$AppDatabase db) =>
      db.tracks.createAlias('list_entries__track_id__tracks__id');

  $$TracksTableProcessedTableManager get trackId {
    final $_column = $_itemColumn<String>('track_id')!;

    final manager = $$TracksTableTableManager(
      $_db,
      $_db.tracks,
    ).filter((f) => f.id.sqlEquals($_column));
    final item = $_typedResult.readTableOrNull(_trackIdTable($_db));
    if (item == null) return manager;
    return ProcessedTableManager(
      manager.$state.copyWith(prefetchedData: [item]),
    );
  }
}

class $$ListEntriesTableFilterComposer
    extends Composer<_$AppDatabase, $ListEntriesTable> {
  $$ListEntriesTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get position => $composableBuilder(
    column: $table.position,
    builder: (column) => ColumnFilters(column),
  );

  $$ListsTableFilterComposer get listName {
    final $$ListsTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.listName,
      referencedTable: $db.lists,
      getReferencedColumn: (t) => t.name,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$ListsTableFilterComposer(
            $db: $db,
            $table: $db.lists,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  $$TracksTableFilterComposer get trackId {
    final $$TracksTableFilterComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.trackId,
      referencedTable: $db.tracks,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$TracksTableFilterComposer(
            $db: $db,
            $table: $db.tracks,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$ListEntriesTableOrderingComposer
    extends Composer<_$AppDatabase, $ListEntriesTable> {
  $$ListEntriesTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get position => $composableBuilder(
    column: $table.position,
    builder: (column) => ColumnOrderings(column),
  );

  $$ListsTableOrderingComposer get listName {
    final $$ListsTableOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.listName,
      referencedTable: $db.lists,
      getReferencedColumn: (t) => t.name,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$ListsTableOrderingComposer(
            $db: $db,
            $table: $db.lists,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  $$TracksTableOrderingComposer get trackId {
    final $$TracksTableOrderingComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.trackId,
      referencedTable: $db.tracks,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$TracksTableOrderingComposer(
            $db: $db,
            $table: $db.tracks,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$ListEntriesTableAnnotationComposer
    extends Composer<_$AppDatabase, $ListEntriesTable> {
  $$ListEntriesTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get position =>
      $composableBuilder(column: $table.position, builder: (column) => column);

  $$ListsTableAnnotationComposer get listName {
    final $$ListsTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.listName,
      referencedTable: $db.lists,
      getReferencedColumn: (t) => t.name,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$ListsTableAnnotationComposer(
            $db: $db,
            $table: $db.lists,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }

  $$TracksTableAnnotationComposer get trackId {
    final $$TracksTableAnnotationComposer composer = $composerBuilder(
      composer: this,
      getCurrentColumn: (t) => t.trackId,
      referencedTable: $db.tracks,
      getReferencedColumn: (t) => t.id,
      builder:
          (
            joinBuilder, {
            $addJoinBuilderToRootComposer,
            $removeJoinBuilderFromRootComposer,
          }) => $$TracksTableAnnotationComposer(
            $db: $db,
            $table: $db.tracks,
            $addJoinBuilderToRootComposer: $addJoinBuilderToRootComposer,
            joinBuilder: joinBuilder,
            $removeJoinBuilderFromRootComposer:
                $removeJoinBuilderFromRootComposer,
          ),
    );
    return composer;
  }
}

class $$ListEntriesTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $ListEntriesTable,
          ListEntryRow,
          $$ListEntriesTableFilterComposer,
          $$ListEntriesTableOrderingComposer,
          $$ListEntriesTableAnnotationComposer,
          $$ListEntriesTableCreateCompanionBuilder,
          $$ListEntriesTableUpdateCompanionBuilder,
          (ListEntryRow, $$ListEntriesTableReferences),
          ListEntryRow,
          PrefetchHooks Function({bool listName, bool trackId})
        > {
  $$ListEntriesTableTableManager(_$AppDatabase db, $ListEntriesTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$ListEntriesTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$ListEntriesTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$ListEntriesTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> listName = const Value.absent(),
                Value<String> trackId = const Value.absent(),
                Value<int> position = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => ListEntriesCompanion(
                listName: listName,
                trackId: trackId,
                position: position,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String listName,
                required String trackId,
                required int position,
                Value<int> rowid = const Value.absent(),
              }) => ListEntriesCompanion.insert(
                listName: listName,
                trackId: trackId,
                position: position,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$ListEntriesTable, ListEntryRow>(table),
                  $$ListEntriesTableReferences(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: ({listName = false, trackId = false}) {
            return PrefetchHooks(
              db: db,
              explicitlyWatchedTables: [],
              addJoins:
                  <
                    T extends TableManagerState<
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic,
                      dynamic
                    >
                  >(state) {
                    if (listName) {
                      state = state.withJoin(
                        currentTable: table,
                        currentColumn: table.listName,
                        referencedTable: $$ListEntriesTableReferences
                            ._listNameTable(db),
                        referencedColumn: $$ListEntriesTableReferences
                            ._listNameTable(db)
                            .name,
                      ) as T;
                    }
                    if (trackId) {
                      state = state.withJoin(
                        currentTable: table,
                        currentColumn: table.trackId,
                        referencedTable: $$ListEntriesTableReferences
                            ._trackIdTable(db),
                        referencedColumn: $$ListEntriesTableReferences
                            ._trackIdTable(db)
                            .id,
                      ) as T;
                    }

                    return state;
                  },
              getPrefetchedDataCallback: (items) async {
                return [];
              },
            );
          },
        ),
      );
}

typedef $$ListEntriesTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $ListEntriesTable,
      ListEntryRow,
      $$ListEntriesTableFilterComposer,
      $$ListEntriesTableOrderingComposer,
      $$ListEntriesTableAnnotationComposer,
      $$ListEntriesTableCreateCompanionBuilder,
      $$ListEntriesTableUpdateCompanionBuilder,
      (ListEntryRow, $$ListEntriesTableReferences),
      ListEntryRow,
      PrefetchHooks Function({bool listName, bool trackId})
    >;
typedef $$ListensTableCreateCompanionBuilder = ListensCompanion Function({
  Value<int> id,
  required String trackId,
  required int stamp,
  required int seconds,
});
typedef $$ListensTableUpdateCompanionBuilder = ListensCompanion Function({
  Value<int> id,
  Value<String> trackId,
  Value<int> stamp,
  Value<int> seconds,
});

class $$ListensTableFilterComposer
    extends Composer<_$AppDatabase, $ListensTable> {
  $$ListensTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get trackId => $composableBuilder(
    column: $table.trackId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get stamp => $composableBuilder(
    column: $table.stamp,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get seconds => $composableBuilder(
    column: $table.seconds,
    builder: (column) => ColumnFilters(column),
  );
}

class $$ListensTableOrderingComposer
    extends Composer<_$AppDatabase, $ListensTable> {
  $$ListensTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get trackId => $composableBuilder(
    column: $table.trackId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get stamp => $composableBuilder(
    column: $table.stamp,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get seconds => $composableBuilder(
    column: $table.seconds,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$ListensTableAnnotationComposer
    extends Composer<_$AppDatabase, $ListensTable> {
  $$ListensTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get trackId =>
      $composableBuilder(column: $table.trackId, builder: (column) => column);

  GeneratedColumn<int> get stamp =>
      $composableBuilder(column: $table.stamp, builder: (column) => column);

  GeneratedColumn<int> get seconds =>
      $composableBuilder(column: $table.seconds, builder: (column) => column);
}

class $$ListensTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $ListensTable,
          ListenRow,
          $$ListensTableFilterComposer,
          $$ListensTableOrderingComposer,
          $$ListensTableAnnotationComposer,
          $$ListensTableCreateCompanionBuilder,
          $$ListensTableUpdateCompanionBuilder,
          (ListenRow, BaseReferences<_$AppDatabase, $ListensTable, ListenRow>),
          ListenRow,
          PrefetchHooks Function()
        > {
  $$ListensTableTableManager(_$AppDatabase db, $ListensTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$ListensTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$ListensTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$ListensTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                Value<String> trackId = const Value.absent(),
                Value<int> stamp = const Value.absent(),
                Value<int> seconds = const Value.absent(),
              }) => ListensCompanion(
                id: id,
                trackId: trackId,
                stamp: stamp,
                seconds: seconds,
              ),
          createCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                required String trackId,
                required int stamp,
                required int seconds,
              }) => ListensCompanion.insert(
                id: id,
                trackId: trackId,
                stamp: stamp,
                seconds: seconds,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$ListensTable, ListenRow>(table),
                  BaseReferences<_$AppDatabase, $ListensTable, ListenRow>(
                    db,
                    table,
                    e,
                  ),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$ListensTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $ListensTable,
      ListenRow,
      $$ListensTableFilterComposer,
      $$ListensTableOrderingComposer,
      $$ListensTableAnnotationComposer,
      $$ListensTableCreateCompanionBuilder,
      $$ListensTableUpdateCompanionBuilder,
      (ListenRow, BaseReferences<_$AppDatabase, $ListensTable, ListenRow>),
      ListenRow,
      PrefetchHooks Function()
    >;
typedef $$LyricsTableCreateCompanionBuilder = LyricsCompanion Function({
  required String trackId,
  required String body,
  Value<String?> source,
  Value<int?> fetchedAt,
  Value<int> rowid,
});
typedef $$LyricsTableUpdateCompanionBuilder = LyricsCompanion Function({
  Value<String> trackId,
  Value<String> body,
  Value<String?> source,
  Value<int?> fetchedAt,
  Value<int> rowid,
});

class $$LyricsTableFilterComposer
    extends Composer<_$AppDatabase, $LyricsTable> {
  $$LyricsTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get trackId => $composableBuilder(
    column: $table.trackId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get body => $composableBuilder(
    column: $table.body,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get source => $composableBuilder(
    column: $table.source,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get fetchedAt => $composableBuilder(
    column: $table.fetchedAt,
    builder: (column) => ColumnFilters(column),
  );
}

class $$LyricsTableOrderingComposer
    extends Composer<_$AppDatabase, $LyricsTable> {
  $$LyricsTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get trackId => $composableBuilder(
    column: $table.trackId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get body => $composableBuilder(
    column: $table.body,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get source => $composableBuilder(
    column: $table.source,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get fetchedAt => $composableBuilder(
    column: $table.fetchedAt,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$LyricsTableAnnotationComposer
    extends Composer<_$AppDatabase, $LyricsTable> {
  $$LyricsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get trackId =>
      $composableBuilder(column: $table.trackId, builder: (column) => column);

  GeneratedColumn<String> get body =>
      $composableBuilder(column: $table.body, builder: (column) => column);

  GeneratedColumn<String> get source =>
      $composableBuilder(column: $table.source, builder: (column) => column);

  GeneratedColumn<int> get fetchedAt =>
      $composableBuilder(column: $table.fetchedAt, builder: (column) => column);
}

class $$LyricsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $LyricsTable,
          LyricRow,
          $$LyricsTableFilterComposer,
          $$LyricsTableOrderingComposer,
          $$LyricsTableAnnotationComposer,
          $$LyricsTableCreateCompanionBuilder,
          $$LyricsTableUpdateCompanionBuilder,
          (LyricRow, BaseReferences<_$AppDatabase, $LyricsTable, LyricRow>),
          LyricRow,
          PrefetchHooks Function()
        > {
  $$LyricsTableTableManager(_$AppDatabase db, $LyricsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$LyricsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$LyricsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$LyricsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> trackId = const Value.absent(),
                Value<String> body = const Value.absent(),
                Value<String?> source = const Value.absent(),
                Value<int?> fetchedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => LyricsCompanion(
                trackId: trackId,
                body: body,
                source: source,
                fetchedAt: fetchedAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String trackId,
                required String body,
                Value<String?> source = const Value.absent(),
                Value<int?> fetchedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => LyricsCompanion.insert(
                trackId: trackId,
                body: body,
                source: source,
                fetchedAt: fetchedAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$LyricsTable, LyricRow>(table),
                  BaseReferences<_$AppDatabase, $LyricsTable, LyricRow>(
                    db,
                    table,
                    e,
                  ),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$LyricsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $LyricsTable,
      LyricRow,
      $$LyricsTableFilterComposer,
      $$LyricsTableOrderingComposer,
      $$LyricsTableAnnotationComposer,
      $$LyricsTableCreateCompanionBuilder,
      $$LyricsTableUpdateCompanionBuilder,
      (LyricRow, BaseReferences<_$AppDatabase, $LyricsTable, LyricRow>),
      LyricRow,
      PrefetchHooks Function()
    >;
typedef $$BookmarksTableCreateCompanionBuilder = BookmarksCompanion Function({
  Value<int> id,
  required String trackId,
  required int ms,
});
typedef $$BookmarksTableUpdateCompanionBuilder = BookmarksCompanion Function({
  Value<int> id,
  Value<String> trackId,
  Value<int> ms,
});

class $$BookmarksTableFilterComposer
    extends Composer<_$AppDatabase, $BookmarksTable> {
  $$BookmarksTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get trackId => $composableBuilder(
    column: $table.trackId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get ms => $composableBuilder(
    column: $table.ms,
    builder: (column) => ColumnFilters(column),
  );
}

class $$BookmarksTableOrderingComposer
    extends Composer<_$AppDatabase, $BookmarksTable> {
  $$BookmarksTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get trackId => $composableBuilder(
    column: $table.trackId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get ms => $composableBuilder(
    column: $table.ms,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$BookmarksTableAnnotationComposer
    extends Composer<_$AppDatabase, $BookmarksTable> {
  $$BookmarksTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get trackId =>
      $composableBuilder(column: $table.trackId, builder: (column) => column);

  GeneratedColumn<int> get ms =>
      $composableBuilder(column: $table.ms, builder: (column) => column);
}

class $$BookmarksTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $BookmarksTable,
          BookmarkRow,
          $$BookmarksTableFilterComposer,
          $$BookmarksTableOrderingComposer,
          $$BookmarksTableAnnotationComposer,
          $$BookmarksTableCreateCompanionBuilder,
          $$BookmarksTableUpdateCompanionBuilder,
          (
            BookmarkRow,
            BaseReferences<_$AppDatabase, $BookmarksTable, BookmarkRow>,
          ),
          BookmarkRow,
          PrefetchHooks Function()
        > {
  $$BookmarksTableTableManager(_$AppDatabase db, $BookmarksTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$BookmarksTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$BookmarksTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$BookmarksTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback: ({
            Value<int> id = const Value.absent(),
            Value<String> trackId = const Value.absent(),
            Value<int> ms = const Value.absent(),
          }) => BookmarksCompanion(id: id, trackId: trackId, ms: ms),
          createCompanionCallback: ({
            Value<int> id = const Value.absent(),
            required String trackId,
            required int ms,
          }) => BookmarksCompanion.insert(id: id, trackId: trackId, ms: ms),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$BookmarksTable, BookmarkRow>(table),
                  BaseReferences<_$AppDatabase, $BookmarksTable, BookmarkRow>(
                    db,
                    table,
                    e,
                  ),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$BookmarksTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $BookmarksTable,
      BookmarkRow,
      $$BookmarksTableFilterComposer,
      $$BookmarksTableOrderingComposer,
      $$BookmarksTableAnnotationComposer,
      $$BookmarksTableCreateCompanionBuilder,
      $$BookmarksTableUpdateCompanionBuilder,
      (
        BookmarkRow,
        BaseReferences<_$AppDatabase, $BookmarksTable, BookmarkRow>,
      ),
      BookmarkRow,
      PrefetchHooks Function()
    >;

class $AppDatabaseManager {
  final _$AppDatabase _db;
  $AppDatabaseManager(this._db);
  $$TracksTableTableManager get tracks =>
      $$TracksTableTableManager(_db, _db.tracks);
  $$ListsTableTableManager get lists =>
      $$ListsTableTableManager(_db, _db.lists);
  $$ListEntriesTableTableManager get listEntries =>
      $$ListEntriesTableTableManager(_db, _db.listEntries);
  $$ListensTableTableManager get listens =>
      $$ListensTableTableManager(_db, _db.listens);
  $$LyricsTableTableManager get lyrics =>
      $$LyricsTableTableManager(_db, _db.lyrics);
  $$BookmarksTableTableManager get bookmarks =>
      $$BookmarksTableTableManager(_db, _db.bookmarks);
}
