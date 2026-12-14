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
    requiredDuringInsert: false,
    defaultValue: const Constant(''),
  );
  static const VerificationMeta _artistMeta = const VerificationMeta('artist');
  @override
  late final GeneratedColumn<String> artist = GeneratedColumn<String>(
    'artist',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant(''),
  );
  static const VerificationMeta _albumMeta = const VerificationMeta('album');
  @override
  late final GeneratedColumn<String> album = GeneratedColumn<String>(
    'album',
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
  static const VerificationMeta _msMeta = const VerificationMeta('ms');
  @override
  late final GeneratedColumn<int> ms = GeneratedColumn<int>(
    'ms',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _artMeta = const VerificationMeta('art');
  @override
  late final GeneratedColumn<String> art = GeneratedColumn<String>(
    'art',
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
  static const VerificationMeta _numberMeta = const VerificationMeta('number');
  @override
  late final GeneratedColumn<int> number = GeneratedColumn<int>(
    'number',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _discMeta = const VerificationMeta('disc');
  @override
  late final GeneratedColumn<int> disc = GeneratedColumn<int>(
    'disc',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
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
  static const VerificationMeta _fileMeta = const VerificationMeta('file');
  @override
  late final GeneratedColumn<String> file = GeneratedColumn<String>(
    'file',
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
  static const VerificationMeta _ratingMeta = const VerificationMeta('rating');
  @override
  late final GeneratedColumn<int> rating = GeneratedColumn<int>(
    'rating',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    $customConstraints:
        'CHECK (rating IS NULL OR (rating >= 0 AND rating <= 100))',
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
    defaultValue: const Constant(true),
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
  static const VerificationMeta _artistNormMeta = const VerificationMeta(
    'artistNorm',
  );
  @override
  late final GeneratedColumn<String> artistNorm = GeneratedColumn<String>(
    'artist_norm',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant(''),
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
    requiredDuringInsert: false,
    defaultValue: const Constant(''),
  );
  static const VerificationMeta _albumNormMeta = const VerificationMeta(
    'albumNorm',
  );
  @override
  late final GeneratedColumn<String> albumNorm = GeneratedColumn<String>(
    'album_norm',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant(''),
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    title,
    artist,
    album,
    albumArtist,
    composer,
    genre,
    ms,
    art,
    folder,
    format,
    year,
    number,
    disc,
    modifiedMs,
    sizeBytes,
    url,
    file,
    path,
    bpm,
    bitrate,
    sampleRate,
    replayGainDb,
    rating,
    mbids,
    available,
    ordinal,
    artistNorm,
    titleNorm,
    albumNorm,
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
    }
    if (data.containsKey('artist')) {
      context.handle(
        _artistMeta,
        artist.isAcceptableOrUnknown(data['artist']!, _artistMeta),
      );
    }
    if (data.containsKey('album')) {
      context.handle(
        _albumMeta,
        album.isAcceptableOrUnknown(data['album']!, _albumMeta),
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
    if (data.containsKey('ms')) {
      context.handle(_msMeta, ms.isAcceptableOrUnknown(data['ms']!, _msMeta));
    }
    if (data.containsKey('art')) {
      context.handle(
        _artMeta,
        art.isAcceptableOrUnknown(data['art']!, _artMeta),
      );
    }
    if (data.containsKey('folder')) {
      context.handle(
        _folderMeta,
        folder.isAcceptableOrUnknown(data['folder']!, _folderMeta),
      );
    }
    if (data.containsKey('format')) {
      context.handle(
        _formatMeta,
        format.isAcceptableOrUnknown(data['format']!, _formatMeta),
      );
    }
    if (data.containsKey('year')) {
      context.handle(
        _yearMeta,
        year.isAcceptableOrUnknown(data['year']!, _yearMeta),
      );
    }
    if (data.containsKey('number')) {
      context.handle(
        _numberMeta,
        number.isAcceptableOrUnknown(data['number']!, _numberMeta),
      );
    }
    if (data.containsKey('disc')) {
      context.handle(
        _discMeta,
        disc.isAcceptableOrUnknown(data['disc']!, _discMeta),
      );
    }
    if (data.containsKey('modified_ms')) {
      context.handle(
        _modifiedMsMeta,
        modifiedMs.isAcceptableOrUnknown(data['modified_ms']!, _modifiedMsMeta),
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
    if (data.containsKey('file')) {
      context.handle(
        _fileMeta,
        file.isAcceptableOrUnknown(data['file']!, _fileMeta),
      );
    }
    if (data.containsKey('path')) {
      context.handle(
        _pathMeta,
        path.isAcceptableOrUnknown(data['path']!, _pathMeta),
      );
    }
    if (data.containsKey('bpm')) {
      context.handle(
        _bpmMeta,
        bpm.isAcceptableOrUnknown(data['bpm']!, _bpmMeta),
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
    if (data.containsKey('rating')) {
      context.handle(
        _ratingMeta,
        rating.isAcceptableOrUnknown(data['rating']!, _ratingMeta),
      );
    }
    if (data.containsKey('mbids')) {
      context.handle(
        _mbidsMeta,
        mbids.isAcceptableOrUnknown(data['mbids']!, _mbidsMeta),
      );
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
    if (data.containsKey('artist_norm')) {
      context.handle(
        _artistNormMeta,
        artistNorm.isAcceptableOrUnknown(data['artist_norm']!, _artistNormMeta),
      );
    }
    if (data.containsKey('title_norm')) {
      context.handle(
        _titleNormMeta,
        titleNorm.isAcceptableOrUnknown(data['title_norm']!, _titleNormMeta),
      );
    }
    if (data.containsKey('album_norm')) {
      context.handle(
        _albumNormMeta,
        albumNorm.isAcceptableOrUnknown(data['album_norm']!, _albumNormMeta),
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
      artist: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}artist'],
      )!,
      album: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}album'],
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
      ms: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}ms'],
      )!,
      art: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}art'],
      )!,
      folder: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}folder'],
      )!,
      format: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}format'],
      )!,
      year: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}year'],
      )!,
      number: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}number'],
      )!,
      disc: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}disc'],
      )!,
      modifiedMs: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}modified_ms'],
      )!,
      sizeBytes: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}size_bytes'],
      )!,
      url: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}url'],
      )!,
      file: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}file'],
      )!,
      path: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}path'],
      )!,
      bpm: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}bpm'],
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
      rating: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}rating'],
      ),
      mbids: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}mbids'],
      ),
      available: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}available'],
      )!,
      ordinal: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}ordinal'],
      )!,
      artistNorm: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}artist_norm'],
      )!,
      titleNorm: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}title_norm'],
      )!,
      albumNorm: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}album_norm'],
      )!,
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
  final String artist;
  final String album;
  final String albumArtist;
  final String composer;
  final String genre;
  final int ms;
  final String art;
  final String folder;
  final String format;
  final int year;
  final int number;
  final int disc;
  final int modifiedMs;
  final int sizeBytes;
  final String url;
  final String file;
  final String path;
  final int bpm;
  final int bitrate;
  final int sampleRate;
  final double replayGainDb;
  final int? rating;
  final String? mbids;

  /// Library membership/scan bookkeeping (not part of domain Track):
  /// unavailable rows are retained (playlists/stats may reference them)
  /// but hidden from the available library.
  final bool available;

  /// Position within the available library (scan order).
  final int ordinal;

  /// Sort keys: [sortTitleFor] of artist / title / album respectively.
  final String artistNorm;
  final String titleNorm;
  final String albumNorm;
  const TrackRow({
    required this.id,
    required this.title,
    required this.artist,
    required this.album,
    required this.albumArtist,
    required this.composer,
    required this.genre,
    required this.ms,
    required this.art,
    required this.folder,
    required this.format,
    required this.year,
    required this.number,
    required this.disc,
    required this.modifiedMs,
    required this.sizeBytes,
    required this.url,
    required this.file,
    required this.path,
    required this.bpm,
    required this.bitrate,
    required this.sampleRate,
    required this.replayGainDb,
    this.rating,
    this.mbids,
    required this.available,
    required this.ordinal,
    required this.artistNorm,
    required this.titleNorm,
    required this.albumNorm,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['title'] = Variable<String>(title);
    map['artist'] = Variable<String>(artist);
    map['album'] = Variable<String>(album);
    map['album_artist'] = Variable<String>(albumArtist);
    map['composer'] = Variable<String>(composer);
    map['genre'] = Variable<String>(genre);
    map['ms'] = Variable<int>(ms);
    map['art'] = Variable<String>(art);
    map['folder'] = Variable<String>(folder);
    map['format'] = Variable<String>(format);
    map['year'] = Variable<int>(year);
    map['number'] = Variable<int>(number);
    map['disc'] = Variable<int>(disc);
    map['modified_ms'] = Variable<int>(modifiedMs);
    map['size_bytes'] = Variable<int>(sizeBytes);
    map['url'] = Variable<String>(url);
    map['file'] = Variable<String>(file);
    map['path'] = Variable<String>(path);
    map['bpm'] = Variable<int>(bpm);
    map['bitrate'] = Variable<int>(bitrate);
    map['sample_rate'] = Variable<int>(sampleRate);
    map['replay_gain_db'] = Variable<double>(replayGainDb);
    if (!nullToAbsent || rating != null) {
      map['rating'] = Variable<int>(rating);
    }
    if (!nullToAbsent || mbids != null) {
      map['mbids'] = Variable<String>(mbids);
    }
    map['available'] = Variable<bool>(available);
    map['ordinal'] = Variable<int>(ordinal);
    map['artist_norm'] = Variable<String>(artistNorm);
    map['title_norm'] = Variable<String>(titleNorm);
    map['album_norm'] = Variable<String>(albumNorm);
    return map;
  }

  TracksCompanion toCompanion(bool nullToAbsent) {
    return TracksCompanion(
      id: Value(id),
      title: Value(title),
      artist: Value(artist),
      album: Value(album),
      albumArtist: Value(albumArtist),
      composer: Value(composer),
      genre: Value(genre),
      ms: Value(ms),
      art: Value(art),
      folder: Value(folder),
      format: Value(format),
      year: Value(year),
      number: Value(number),
      disc: Value(disc),
      modifiedMs: Value(modifiedMs),
      sizeBytes: Value(sizeBytes),
      url: Value(url),
      file: Value(file),
      path: Value(path),
      bpm: Value(bpm),
      bitrate: Value(bitrate),
      sampleRate: Value(sampleRate),
      replayGainDb: Value(replayGainDb),
      rating: rating == null && nullToAbsent
          ? const Value.absent()
          : Value(rating),
      mbids: mbids == null && nullToAbsent
          ? const Value.absent()
          : Value(mbids),
      available: Value(available),
      ordinal: Value(ordinal),
      artistNorm: Value(artistNorm),
      titleNorm: Value(titleNorm),
      albumNorm: Value(albumNorm),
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
      artist: serializer.fromJson<String>(json['artist']),
      album: serializer.fromJson<String>(json['album']),
      albumArtist: serializer.fromJson<String>(json['albumArtist']),
      composer: serializer.fromJson<String>(json['composer']),
      genre: serializer.fromJson<String>(json['genre']),
      ms: serializer.fromJson<int>(json['ms']),
      art: serializer.fromJson<String>(json['art']),
      folder: serializer.fromJson<String>(json['folder']),
      format: serializer.fromJson<String>(json['format']),
      year: serializer.fromJson<int>(json['year']),
      number: serializer.fromJson<int>(json['number']),
      disc: serializer.fromJson<int>(json['disc']),
      modifiedMs: serializer.fromJson<int>(json['modifiedMs']),
      sizeBytes: serializer.fromJson<int>(json['sizeBytes']),
      url: serializer.fromJson<String>(json['url']),
      file: serializer.fromJson<String>(json['file']),
      path: serializer.fromJson<String>(json['path']),
      bpm: serializer.fromJson<int>(json['bpm']),
      bitrate: serializer.fromJson<int>(json['bitrate']),
      sampleRate: serializer.fromJson<int>(json['sampleRate']),
      replayGainDb: serializer.fromJson<double>(json['replayGainDb']),
      rating: serializer.fromJson<int?>(json['rating']),
      mbids: serializer.fromJson<String?>(json['mbids']),
      available: serializer.fromJson<bool>(json['available']),
      ordinal: serializer.fromJson<int>(json['ordinal']),
      artistNorm: serializer.fromJson<String>(json['artistNorm']),
      titleNorm: serializer.fromJson<String>(json['titleNorm']),
      albumNorm: serializer.fromJson<String>(json['albumNorm']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'title': serializer.toJson<String>(title),
      'artist': serializer.toJson<String>(artist),
      'album': serializer.toJson<String>(album),
      'albumArtist': serializer.toJson<String>(albumArtist),
      'composer': serializer.toJson<String>(composer),
      'genre': serializer.toJson<String>(genre),
      'ms': serializer.toJson<int>(ms),
      'art': serializer.toJson<String>(art),
      'folder': serializer.toJson<String>(folder),
      'format': serializer.toJson<String>(format),
      'year': serializer.toJson<int>(year),
      'number': serializer.toJson<int>(number),
      'disc': serializer.toJson<int>(disc),
      'modifiedMs': serializer.toJson<int>(modifiedMs),
      'sizeBytes': serializer.toJson<int>(sizeBytes),
      'url': serializer.toJson<String>(url),
      'file': serializer.toJson<String>(file),
      'path': serializer.toJson<String>(path),
      'bpm': serializer.toJson<int>(bpm),
      'bitrate': serializer.toJson<int>(bitrate),
      'sampleRate': serializer.toJson<int>(sampleRate),
      'replayGainDb': serializer.toJson<double>(replayGainDb),
      'rating': serializer.toJson<int?>(rating),
      'mbids': serializer.toJson<String?>(mbids),
      'available': serializer.toJson<bool>(available),
      'ordinal': serializer.toJson<int>(ordinal),
      'artistNorm': serializer.toJson<String>(artistNorm),
      'titleNorm': serializer.toJson<String>(titleNorm),
      'albumNorm': serializer.toJson<String>(albumNorm),
    };
  }

  TrackRow copyWith({
    String? id,
    String? title,
    String? artist,
    String? album,
    String? albumArtist,
    String? composer,
    String? genre,
    int? ms,
    String? art,
    String? folder,
    String? format,
    int? year,
    int? number,
    int? disc,
    int? modifiedMs,
    int? sizeBytes,
    String? url,
    String? file,
    String? path,
    int? bpm,
    int? bitrate,
    int? sampleRate,
    double? replayGainDb,
    Value<int?> rating = const Value.absent(),
    Value<String?> mbids = const Value.absent(),
    bool? available,
    int? ordinal,
    String? artistNorm,
    String? titleNorm,
    String? albumNorm,
  }) => TrackRow(
    id: id ?? this.id,
    title: title ?? this.title,
    artist: artist ?? this.artist,
    album: album ?? this.album,
    albumArtist: albumArtist ?? this.albumArtist,
    composer: composer ?? this.composer,
    genre: genre ?? this.genre,
    ms: ms ?? this.ms,
    art: art ?? this.art,
    folder: folder ?? this.folder,
    format: format ?? this.format,
    year: year ?? this.year,
    number: number ?? this.number,
    disc: disc ?? this.disc,
    modifiedMs: modifiedMs ?? this.modifiedMs,
    sizeBytes: sizeBytes ?? this.sizeBytes,
    url: url ?? this.url,
    file: file ?? this.file,
    path: path ?? this.path,
    bpm: bpm ?? this.bpm,
    bitrate: bitrate ?? this.bitrate,
    sampleRate: sampleRate ?? this.sampleRate,
    replayGainDb: replayGainDb ?? this.replayGainDb,
    rating: rating.present ? rating.value : this.rating,
    mbids: mbids.present ? mbids.value : this.mbids,
    available: available ?? this.available,
    ordinal: ordinal ?? this.ordinal,
    artistNorm: artistNorm ?? this.artistNorm,
    titleNorm: titleNorm ?? this.titleNorm,
    albumNorm: albumNorm ?? this.albumNorm,
  );
  TrackRow copyWithCompanion(TracksCompanion data) {
    return TrackRow(
      id: data.id.present ? data.id.value : this.id,
      title: data.title.present ? data.title.value : this.title,
      artist: data.artist.present ? data.artist.value : this.artist,
      album: data.album.present ? data.album.value : this.album,
      albumArtist: data.albumArtist.present
          ? data.albumArtist.value
          : this.albumArtist,
      composer: data.composer.present ? data.composer.value : this.composer,
      genre: data.genre.present ? data.genre.value : this.genre,
      ms: data.ms.present ? data.ms.value : this.ms,
      art: data.art.present ? data.art.value : this.art,
      folder: data.folder.present ? data.folder.value : this.folder,
      format: data.format.present ? data.format.value : this.format,
      year: data.year.present ? data.year.value : this.year,
      number: data.number.present ? data.number.value : this.number,
      disc: data.disc.present ? data.disc.value : this.disc,
      modifiedMs: data.modifiedMs.present
          ? data.modifiedMs.value
          : this.modifiedMs,
      sizeBytes: data.sizeBytes.present ? data.sizeBytes.value : this.sizeBytes,
      url: data.url.present ? data.url.value : this.url,
      file: data.file.present ? data.file.value : this.file,
      path: data.path.present ? data.path.value : this.path,
      bpm: data.bpm.present ? data.bpm.value : this.bpm,
      bitrate: data.bitrate.present ? data.bitrate.value : this.bitrate,
      sampleRate: data.sampleRate.present
          ? data.sampleRate.value
          : this.sampleRate,
      replayGainDb: data.replayGainDb.present
          ? data.replayGainDb.value
          : this.replayGainDb,
      rating: data.rating.present ? data.rating.value : this.rating,
      mbids: data.mbids.present ? data.mbids.value : this.mbids,
      available: data.available.present ? data.available.value : this.available,
      ordinal: data.ordinal.present ? data.ordinal.value : this.ordinal,
      artistNorm: data.artistNorm.present
          ? data.artistNorm.value
          : this.artistNorm,
      titleNorm: data.titleNorm.present ? data.titleNorm.value : this.titleNorm,
      albumNorm: data.albumNorm.present ? data.albumNorm.value : this.albumNorm,
    );
  }

  @override
  String toString() {
    return (StringBuffer('TrackRow(')
          ..write('id: $id, ')
          ..write('title: $title, ')
          ..write('artist: $artist, ')
          ..write('album: $album, ')
          ..write('albumArtist: $albumArtist, ')
          ..write('composer: $composer, ')
          ..write('genre: $genre, ')
          ..write('ms: $ms, ')
          ..write('art: $art, ')
          ..write('folder: $folder, ')
          ..write('format: $format, ')
          ..write('year: $year, ')
          ..write('number: $number, ')
          ..write('disc: $disc, ')
          ..write('modifiedMs: $modifiedMs, ')
          ..write('sizeBytes: $sizeBytes, ')
          ..write('url: $url, ')
          ..write('file: $file, ')
          ..write('path: $path, ')
          ..write('bpm: $bpm, ')
          ..write('bitrate: $bitrate, ')
          ..write('sampleRate: $sampleRate, ')
          ..write('replayGainDb: $replayGainDb, ')
          ..write('rating: $rating, ')
          ..write('mbids: $mbids, ')
          ..write('available: $available, ')
          ..write('ordinal: $ordinal, ')
          ..write('artistNorm: $artistNorm, ')
          ..write('titleNorm: $titleNorm, ')
          ..write('albumNorm: $albumNorm')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hashAll([
    id,
    title,
    artist,
    album,
    albumArtist,
    composer,
    genre,
    ms,
    art,
    folder,
    format,
    year,
    number,
    disc,
    modifiedMs,
    sizeBytes,
    url,
    file,
    path,
    bpm,
    bitrate,
    sampleRate,
    replayGainDb,
    rating,
    mbids,
    available,
    ordinal,
    artistNorm,
    titleNorm,
    albumNorm,
  ]);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is TrackRow &&
          other.id == this.id &&
          other.title == this.title &&
          other.artist == this.artist &&
          other.album == this.album &&
          other.albumArtist == this.albumArtist &&
          other.composer == this.composer &&
          other.genre == this.genre &&
          other.ms == this.ms &&
          other.art == this.art &&
          other.folder == this.folder &&
          other.format == this.format &&
          other.year == this.year &&
          other.number == this.number &&
          other.disc == this.disc &&
          other.modifiedMs == this.modifiedMs &&
          other.sizeBytes == this.sizeBytes &&
          other.url == this.url &&
          other.file == this.file &&
          other.path == this.path &&
          other.bpm == this.bpm &&
          other.bitrate == this.bitrate &&
          other.sampleRate == this.sampleRate &&
          other.replayGainDb == this.replayGainDb &&
          other.rating == this.rating &&
          other.mbids == this.mbids &&
          other.available == this.available &&
          other.ordinal == this.ordinal &&
          other.artistNorm == this.artistNorm &&
          other.titleNorm == this.titleNorm &&
          other.albumNorm == this.albumNorm);
}

class TracksCompanion extends UpdateCompanion<TrackRow> {
  final Value<String> id;
  final Value<String> title;
  final Value<String> artist;
  final Value<String> album;
  final Value<String> albumArtist;
  final Value<String> composer;
  final Value<String> genre;
  final Value<int> ms;
  final Value<String> art;
  final Value<String> folder;
  final Value<String> format;
  final Value<int> year;
  final Value<int> number;
  final Value<int> disc;
  final Value<int> modifiedMs;
  final Value<int> sizeBytes;
  final Value<String> url;
  final Value<String> file;
  final Value<String> path;
  final Value<int> bpm;
  final Value<int> bitrate;
  final Value<int> sampleRate;
  final Value<double> replayGainDb;
  final Value<int?> rating;
  final Value<String?> mbids;
  final Value<bool> available;
  final Value<int> ordinal;
  final Value<String> artistNorm;
  final Value<String> titleNorm;
  final Value<String> albumNorm;
  final Value<int> rowid;
  const TracksCompanion({
    this.id = const Value.absent(),
    this.title = const Value.absent(),
    this.artist = const Value.absent(),
    this.album = const Value.absent(),
    this.albumArtist = const Value.absent(),
    this.composer = const Value.absent(),
    this.genre = const Value.absent(),
    this.ms = const Value.absent(),
    this.art = const Value.absent(),
    this.folder = const Value.absent(),
    this.format = const Value.absent(),
    this.year = const Value.absent(),
    this.number = const Value.absent(),
    this.disc = const Value.absent(),
    this.modifiedMs = const Value.absent(),
    this.sizeBytes = const Value.absent(),
    this.url = const Value.absent(),
    this.file = const Value.absent(),
    this.path = const Value.absent(),
    this.bpm = const Value.absent(),
    this.bitrate = const Value.absent(),
    this.sampleRate = const Value.absent(),
    this.replayGainDb = const Value.absent(),
    this.rating = const Value.absent(),
    this.mbids = const Value.absent(),
    this.available = const Value.absent(),
    this.ordinal = const Value.absent(),
    this.artistNorm = const Value.absent(),
    this.titleNorm = const Value.absent(),
    this.albumNorm = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  TracksCompanion.insert({
    required String id,
    this.title = const Value.absent(),
    this.artist = const Value.absent(),
    this.album = const Value.absent(),
    this.albumArtist = const Value.absent(),
    this.composer = const Value.absent(),
    this.genre = const Value.absent(),
    this.ms = const Value.absent(),
    this.art = const Value.absent(),
    this.folder = const Value.absent(),
    this.format = const Value.absent(),
    this.year = const Value.absent(),
    this.number = const Value.absent(),
    this.disc = const Value.absent(),
    this.modifiedMs = const Value.absent(),
    this.sizeBytes = const Value.absent(),
    this.url = const Value.absent(),
    this.file = const Value.absent(),
    this.path = const Value.absent(),
    this.bpm = const Value.absent(),
    this.bitrate = const Value.absent(),
    this.sampleRate = const Value.absent(),
    this.replayGainDb = const Value.absent(),
    this.rating = const Value.absent(),
    this.mbids = const Value.absent(),
    this.available = const Value.absent(),
    this.ordinal = const Value.absent(),
    this.artistNorm = const Value.absent(),
    this.titleNorm = const Value.absent(),
    this.albumNorm = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : id = Value(id);
  static Insertable<TrackRow> custom({
    Expression<String>? id,
    Expression<String>? title,
    Expression<String>? artist,
    Expression<String>? album,
    Expression<String>? albumArtist,
    Expression<String>? composer,
    Expression<String>? genre,
    Expression<int>? ms,
    Expression<String>? art,
    Expression<String>? folder,
    Expression<String>? format,
    Expression<int>? year,
    Expression<int>? number,
    Expression<int>? disc,
    Expression<int>? modifiedMs,
    Expression<int>? sizeBytes,
    Expression<String>? url,
    Expression<String>? file,
    Expression<String>? path,
    Expression<int>? bpm,
    Expression<int>? bitrate,
    Expression<int>? sampleRate,
    Expression<double>? replayGainDb,
    Expression<int>? rating,
    Expression<String>? mbids,
    Expression<bool>? available,
    Expression<int>? ordinal,
    Expression<String>? artistNorm,
    Expression<String>? titleNorm,
    Expression<String>? albumNorm,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (title != null) 'title': title,
      if (artist != null) 'artist': artist,
      if (album != null) 'album': album,
      if (albumArtist != null) 'album_artist': albumArtist,
      if (composer != null) 'composer': composer,
      if (genre != null) 'genre': genre,
      if (ms != null) 'ms': ms,
      if (art != null) 'art': art,
      if (folder != null) 'folder': folder,
      if (format != null) 'format': format,
      if (year != null) 'year': year,
      if (number != null) 'number': number,
      if (disc != null) 'disc': disc,
      if (modifiedMs != null) 'modified_ms': modifiedMs,
      if (sizeBytes != null) 'size_bytes': sizeBytes,
      if (url != null) 'url': url,
      if (file != null) 'file': file,
      if (path != null) 'path': path,
      if (bpm != null) 'bpm': bpm,
      if (bitrate != null) 'bitrate': bitrate,
      if (sampleRate != null) 'sample_rate': sampleRate,
      if (replayGainDb != null) 'replay_gain_db': replayGainDb,
      if (rating != null) 'rating': rating,
      if (mbids != null) 'mbids': mbids,
      if (available != null) 'available': available,
      if (ordinal != null) 'ordinal': ordinal,
      if (artistNorm != null) 'artist_norm': artistNorm,
      if (titleNorm != null) 'title_norm': titleNorm,
      if (albumNorm != null) 'album_norm': albumNorm,
      if (rowid != null) 'rowid': rowid,
    });
  }

  TracksCompanion copyWith({
    Value<String>? id,
    Value<String>? title,
    Value<String>? artist,
    Value<String>? album,
    Value<String>? albumArtist,
    Value<String>? composer,
    Value<String>? genre,
    Value<int>? ms,
    Value<String>? art,
    Value<String>? folder,
    Value<String>? format,
    Value<int>? year,
    Value<int>? number,
    Value<int>? disc,
    Value<int>? modifiedMs,
    Value<int>? sizeBytes,
    Value<String>? url,
    Value<String>? file,
    Value<String>? path,
    Value<int>? bpm,
    Value<int>? bitrate,
    Value<int>? sampleRate,
    Value<double>? replayGainDb,
    Value<int?>? rating,
    Value<String?>? mbids,
    Value<bool>? available,
    Value<int>? ordinal,
    Value<String>? artistNorm,
    Value<String>? titleNorm,
    Value<String>? albumNorm,
    Value<int>? rowid,
  }) {
    return TracksCompanion(
      id: id ?? this.id,
      title: title ?? this.title,
      artist: artist ?? this.artist,
      album: album ?? this.album,
      albumArtist: albumArtist ?? this.albumArtist,
      composer: composer ?? this.composer,
      genre: genre ?? this.genre,
      ms: ms ?? this.ms,
      art: art ?? this.art,
      folder: folder ?? this.folder,
      format: format ?? this.format,
      year: year ?? this.year,
      number: number ?? this.number,
      disc: disc ?? this.disc,
      modifiedMs: modifiedMs ?? this.modifiedMs,
      sizeBytes: sizeBytes ?? this.sizeBytes,
      url: url ?? this.url,
      file: file ?? this.file,
      path: path ?? this.path,
      bpm: bpm ?? this.bpm,
      bitrate: bitrate ?? this.bitrate,
      sampleRate: sampleRate ?? this.sampleRate,
      replayGainDb: replayGainDb ?? this.replayGainDb,
      rating: rating ?? this.rating,
      mbids: mbids ?? this.mbids,
      available: available ?? this.available,
      ordinal: ordinal ?? this.ordinal,
      artistNorm: artistNorm ?? this.artistNorm,
      titleNorm: titleNorm ?? this.titleNorm,
      albumNorm: albumNorm ?? this.albumNorm,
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
    if (artist.present) {
      map['artist'] = Variable<String>(artist.value);
    }
    if (album.present) {
      map['album'] = Variable<String>(album.value);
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
    if (ms.present) {
      map['ms'] = Variable<int>(ms.value);
    }
    if (art.present) {
      map['art'] = Variable<String>(art.value);
    }
    if (folder.present) {
      map['folder'] = Variable<String>(folder.value);
    }
    if (format.present) {
      map['format'] = Variable<String>(format.value);
    }
    if (year.present) {
      map['year'] = Variable<int>(year.value);
    }
    if (number.present) {
      map['number'] = Variable<int>(number.value);
    }
    if (disc.present) {
      map['disc'] = Variable<int>(disc.value);
    }
    if (modifiedMs.present) {
      map['modified_ms'] = Variable<int>(modifiedMs.value);
    }
    if (sizeBytes.present) {
      map['size_bytes'] = Variable<int>(sizeBytes.value);
    }
    if (url.present) {
      map['url'] = Variable<String>(url.value);
    }
    if (file.present) {
      map['file'] = Variable<String>(file.value);
    }
    if (path.present) {
      map['path'] = Variable<String>(path.value);
    }
    if (bpm.present) {
      map['bpm'] = Variable<int>(bpm.value);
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
    if (rating.present) {
      map['rating'] = Variable<int>(rating.value);
    }
    if (mbids.present) {
      map['mbids'] = Variable<String>(mbids.value);
    }
    if (available.present) {
      map['available'] = Variable<bool>(available.value);
    }
    if (ordinal.present) {
      map['ordinal'] = Variable<int>(ordinal.value);
    }
    if (artistNorm.present) {
      map['artist_norm'] = Variable<String>(artistNorm.value);
    }
    if (titleNorm.present) {
      map['title_norm'] = Variable<String>(titleNorm.value);
    }
    if (albumNorm.present) {
      map['album_norm'] = Variable<String>(albumNorm.value);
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
          ..write('artist: $artist, ')
          ..write('album: $album, ')
          ..write('albumArtist: $albumArtist, ')
          ..write('composer: $composer, ')
          ..write('genre: $genre, ')
          ..write('ms: $ms, ')
          ..write('art: $art, ')
          ..write('folder: $folder, ')
          ..write('format: $format, ')
          ..write('year: $year, ')
          ..write('number: $number, ')
          ..write('disc: $disc, ')
          ..write('modifiedMs: $modifiedMs, ')
          ..write('sizeBytes: $sizeBytes, ')
          ..write('url: $url, ')
          ..write('file: $file, ')
          ..write('path: $path, ')
          ..write('bpm: $bpm, ')
          ..write('bitrate: $bitrate, ')
          ..write('sampleRate: $sampleRate, ')
          ..write('replayGainDb: $replayGainDb, ')
          ..write('rating: $rating, ')
          ..write('mbids: $mbids, ')
          ..write('available: $available, ')
          ..write('ordinal: $ordinal, ')
          ..write('artistNorm: $artistNorm, ')
          ..write('titleNorm: $titleNorm, ')
          ..write('albumNorm: $albumNorm, ')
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
  /// Case-insensitive identity (COLLATE NOCASE): `Favs` and `favs` are
  /// the same list; first-inserted casing is retained.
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
    with TableInfo<$ListEntriesTable, PlaylistEntryRow> {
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
      'REFERENCES lists (name) ON DELETE CASCADE',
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
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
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
    Insertable<PlaylistEntryRow> instance, {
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
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {listName, trackId};
  @override
  PlaylistEntryRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return PlaylistEntryRow(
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

class PlaylistEntryRow extends DataClass
    implements Insertable<PlaylistEntryRow> {
  final String listName;
  final String trackId;
  final int position;
  const PlaylistEntryRow({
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

  factory PlaylistEntryRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return PlaylistEntryRow(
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

  PlaylistEntryRow copyWith({
    String? listName,
    String? trackId,
    int? position,
  }) => PlaylistEntryRow(
    listName: listName ?? this.listName,
    trackId: trackId ?? this.trackId,
    position: position ?? this.position,
  );
  PlaylistEntryRow copyWithCompanion(ListEntriesCompanion data) {
    return PlaylistEntryRow(
      listName: data.listName.present ? data.listName.value : this.listName,
      trackId: data.trackId.present ? data.trackId.value : this.trackId,
      position: data.position.present ? data.position.value : this.position,
    );
  }

  @override
  String toString() {
    return (StringBuffer('PlaylistEntryRow(')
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
      (other is PlaylistEntryRow &&
          other.listName == this.listName &&
          other.trackId == this.trackId &&
          other.position == this.position);
}

class ListEntriesCompanion extends UpdateCompanion<PlaylistEntryRow> {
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
    this.position = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : listName = Value(listName),
       trackId = Value(trackId);
  static Insertable<PlaylistEntryRow> custom({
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
    requiredDuringInsert: false,
    defaultValue: const Constant(''),
  );
  static const VerificationMeta _stampMeta = const VerificationMeta('stamp');
  @override
  late final GeneratedColumn<int> stamp = GeneratedColumn<int>(
    'stamp',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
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
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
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
    }
    if (data.containsKey('stamp')) {
      context.handle(
        _stampMeta,
        stamp.isAcceptableOrUnknown(data['stamp']!, _stampMeta),
      );
    }
    if (data.containsKey('seconds')) {
      context.handle(
        _secondsMeta,
        seconds.isAcceptableOrUnknown(data['seconds']!, _secondsMeta),
      );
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
    this.trackId = const Value.absent(),
    this.stamp = const Value.absent(),
    this.seconds = const Value.absent(),
  });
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

class $LyricsTable extends Lyrics with TableInfo<$LyricsTable, LyricsRow> {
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
    requiredDuringInsert: false,
    defaultValue: const Constant(''),
  );
  static const VerificationMeta _sourceMeta = const VerificationMeta('source');
  @override
  late final GeneratedColumn<String> source = GeneratedColumn<String>(
    'source',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant(''),
  );
  static const VerificationMeta _fetchedAtMeta = const VerificationMeta(
    'fetchedAt',
  );
  @override
  late final GeneratedColumn<int> fetchedAt = GeneratedColumn<int>(
    'fetched_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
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
    Insertable<LyricsRow> instance, {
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
  LyricsRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return LyricsRow(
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
      )!,
      fetchedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}fetched_at'],
      )!,
    );
  }

  @override
  $LyricsTable createAlias(String alias) {
    return $LyricsTable(attachedDatabase, alias);
  }
}

class LyricsRow extends DataClass implements Insertable<LyricsRow> {
  final String trackId;
  final String body;
  final String source;
  final int fetchedAt;
  const LyricsRow({
    required this.trackId,
    required this.body,
    required this.source,
    required this.fetchedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['track_id'] = Variable<String>(trackId);
    map['body'] = Variable<String>(body);
    map['source'] = Variable<String>(source);
    map['fetched_at'] = Variable<int>(fetchedAt);
    return map;
  }

  LyricsCompanion toCompanion(bool nullToAbsent) {
    return LyricsCompanion(
      trackId: Value(trackId),
      body: Value(body),
      source: Value(source),
      fetchedAt: Value(fetchedAt),
    );
  }

  factory LyricsRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return LyricsRow(
      trackId: serializer.fromJson<String>(json['trackId']),
      body: serializer.fromJson<String>(json['body']),
      source: serializer.fromJson<String>(json['source']),
      fetchedAt: serializer.fromJson<int>(json['fetchedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'trackId': serializer.toJson<String>(trackId),
      'body': serializer.toJson<String>(body),
      'source': serializer.toJson<String>(source),
      'fetchedAt': serializer.toJson<int>(fetchedAt),
    };
  }

  LyricsRow copyWith({
    String? trackId,
    String? body,
    String? source,
    int? fetchedAt,
  }) => LyricsRow(
    trackId: trackId ?? this.trackId,
    body: body ?? this.body,
    source: source ?? this.source,
    fetchedAt: fetchedAt ?? this.fetchedAt,
  );
  LyricsRow copyWithCompanion(LyricsCompanion data) {
    return LyricsRow(
      trackId: data.trackId.present ? data.trackId.value : this.trackId,
      body: data.body.present ? data.body.value : this.body,
      source: data.source.present ? data.source.value : this.source,
      fetchedAt: data.fetchedAt.present ? data.fetchedAt.value : this.fetchedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('LyricsRow(')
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
      (other is LyricsRow &&
          other.trackId == this.trackId &&
          other.body == this.body &&
          other.source == this.source &&
          other.fetchedAt == this.fetchedAt);
}

class LyricsCompanion extends UpdateCompanion<LyricsRow> {
  final Value<String> trackId;
  final Value<String> body;
  final Value<String> source;
  final Value<int> fetchedAt;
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
    this.body = const Value.absent(),
    this.source = const Value.absent(),
    this.fetchedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : trackId = Value(trackId);
  static Insertable<LyricsRow> custom({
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
    Value<String>? source,
    Value<int>? fetchedAt,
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
    requiredDuringInsert: false,
    defaultValue: const Constant(''),
  );
  static const VerificationMeta _msMeta = const VerificationMeta('ms');
  @override
  late final GeneratedColumn<int> ms = GeneratedColumn<int>(
    'ms',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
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
    }
    if (data.containsKey('ms')) {
      context.handle(_msMeta, ms.isAcceptableOrUnknown(data['ms']!, _msMeta));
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
    this.trackId = const Value.absent(),
    this.ms = const Value.absent(),
  });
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

class $TransitionsTable extends Transitions
    with TableInfo<$TransitionsTable, TransitionRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $TransitionsTable(this.attachedDatabase, [this._alias]);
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
  static const VerificationMeta _playlistMeta = const VerificationMeta(
    'playlist',
  );
  @override
  late final GeneratedColumn<String> playlist = GeneratedColumn<String>(
    'playlist',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _fromIdMeta = const VerificationMeta('fromId');
  @override
  late final GeneratedColumn<String> fromId = GeneratedColumn<String>(
    'from_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _toIdMeta = const VerificationMeta('toId');
  @override
  late final GeneratedColumn<String> toId = GeneratedColumn<String>(
    'to_id',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _modeMeta = const VerificationMeta('mode');
  @override
  late final GeneratedColumn<String> mode = GeneratedColumn<String>(
    'mode',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
    defaultValue: const Constant('crossfade'),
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
  static const VerificationMeta _curveInMeta = const VerificationMeta(
    'curveIn',
  );
  @override
  late final GeneratedColumn<String> curveIn = GeneratedColumn<String>(
    'curve_in',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _curveOutMeta = const VerificationMeta(
    'curveOut',
  );
  @override
  late final GeneratedColumn<String> curveOut = GeneratedColumn<String>(
    'curve_out',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [
    id,
    playlist,
    fromId,
    toId,
    mode,
    durationMs,
    curveIn,
    curveOut,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'transitions';
  @override
  VerificationContext validateIntegrity(
    Insertable<TransitionRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    }
    if (data.containsKey('playlist')) {
      context.handle(
        _playlistMeta,
        playlist.isAcceptableOrUnknown(data['playlist']!, _playlistMeta),
      );
    }
    if (data.containsKey('from_id')) {
      context.handle(
        _fromIdMeta,
        fromId.isAcceptableOrUnknown(data['from_id']!, _fromIdMeta),
      );
    }
    if (data.containsKey('to_id')) {
      context.handle(
        _toIdMeta,
        toId.isAcceptableOrUnknown(data['to_id']!, _toIdMeta),
      );
    }
    if (data.containsKey('mode')) {
      context.handle(
        _modeMeta,
        mode.isAcceptableOrUnknown(data['mode']!, _modeMeta),
      );
    }
    if (data.containsKey('duration_ms')) {
      context.handle(
        _durationMsMeta,
        durationMs.isAcceptableOrUnknown(data['duration_ms']!, _durationMsMeta),
      );
    }
    if (data.containsKey('curve_in')) {
      context.handle(
        _curveInMeta,
        curveIn.isAcceptableOrUnknown(data['curve_in']!, _curveInMeta),
      );
    }
    if (data.containsKey('curve_out')) {
      context.handle(
        _curveOutMeta,
        curveOut.isAcceptableOrUnknown(data['curve_out']!, _curveOutMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  List<Set<GeneratedColumn>> get uniqueKeys => [
    {playlist, fromId, toId},
  ];
  @override
  TransitionRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return TransitionRow(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}id'],
      )!,
      playlist: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}playlist'],
      ),
      fromId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}from_id'],
      ),
      toId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}to_id'],
      ),
      mode: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}mode'],
      )!,
      durationMs: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}duration_ms'],
      )!,
      curveIn: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}curve_in'],
      ),
      curveOut: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}curve_out'],
      ),
    );
  }

  @override
  $TransitionsTable createAlias(String alias) {
    return $TransitionsTable(attachedDatabase, alias);
  }
}

class TransitionRow extends DataClass implements Insertable<TransitionRow> {
  final int id;
  final String? playlist;
  final String? fromId;
  final String? toId;
  final String mode;
  final int durationMs;
  final String? curveIn;
  final String? curveOut;
  const TransitionRow({
    required this.id,
    this.playlist,
    this.fromId,
    this.toId,
    required this.mode,
    required this.durationMs,
    this.curveIn,
    this.curveOut,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<int>(id);
    if (!nullToAbsent || playlist != null) {
      map['playlist'] = Variable<String>(playlist);
    }
    if (!nullToAbsent || fromId != null) {
      map['from_id'] = Variable<String>(fromId);
    }
    if (!nullToAbsent || toId != null) {
      map['to_id'] = Variable<String>(toId);
    }
    map['mode'] = Variable<String>(mode);
    map['duration_ms'] = Variable<int>(durationMs);
    if (!nullToAbsent || curveIn != null) {
      map['curve_in'] = Variable<String>(curveIn);
    }
    if (!nullToAbsent || curveOut != null) {
      map['curve_out'] = Variable<String>(curveOut);
    }
    return map;
  }

  TransitionsCompanion toCompanion(bool nullToAbsent) {
    return TransitionsCompanion(
      id: Value(id),
      playlist: playlist == null && nullToAbsent
          ? const Value.absent()
          : Value(playlist),
      fromId: fromId == null && nullToAbsent
          ? const Value.absent()
          : Value(fromId),
      toId: toId == null && nullToAbsent ? const Value.absent() : Value(toId),
      mode: Value(mode),
      durationMs: Value(durationMs),
      curveIn: curveIn == null && nullToAbsent
          ? const Value.absent()
          : Value(curveIn),
      curveOut: curveOut == null && nullToAbsent
          ? const Value.absent()
          : Value(curveOut),
    );
  }

  factory TransitionRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return TransitionRow(
      id: serializer.fromJson<int>(json['id']),
      playlist: serializer.fromJson<String?>(json['playlist']),
      fromId: serializer.fromJson<String?>(json['fromId']),
      toId: serializer.fromJson<String?>(json['toId']),
      mode: serializer.fromJson<String>(json['mode']),
      durationMs: serializer.fromJson<int>(json['durationMs']),
      curveIn: serializer.fromJson<String?>(json['curveIn']),
      curveOut: serializer.fromJson<String?>(json['curveOut']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<int>(id),
      'playlist': serializer.toJson<String?>(playlist),
      'fromId': serializer.toJson<String?>(fromId),
      'toId': serializer.toJson<String?>(toId),
      'mode': serializer.toJson<String>(mode),
      'durationMs': serializer.toJson<int>(durationMs),
      'curveIn': serializer.toJson<String?>(curveIn),
      'curveOut': serializer.toJson<String?>(curveOut),
    };
  }

  TransitionRow copyWith({
    int? id,
    Value<String?> playlist = const Value.absent(),
    Value<String?> fromId = const Value.absent(),
    Value<String?> toId = const Value.absent(),
    String? mode,
    int? durationMs,
    Value<String?> curveIn = const Value.absent(),
    Value<String?> curveOut = const Value.absent(),
  }) => TransitionRow(
    id: id ?? this.id,
    playlist: playlist.present ? playlist.value : this.playlist,
    fromId: fromId.present ? fromId.value : this.fromId,
    toId: toId.present ? toId.value : this.toId,
    mode: mode ?? this.mode,
    durationMs: durationMs ?? this.durationMs,
    curveIn: curveIn.present ? curveIn.value : this.curveIn,
    curveOut: curveOut.present ? curveOut.value : this.curveOut,
  );
  TransitionRow copyWithCompanion(TransitionsCompanion data) {
    return TransitionRow(
      id: data.id.present ? data.id.value : this.id,
      playlist: data.playlist.present ? data.playlist.value : this.playlist,
      fromId: data.fromId.present ? data.fromId.value : this.fromId,
      toId: data.toId.present ? data.toId.value : this.toId,
      mode: data.mode.present ? data.mode.value : this.mode,
      durationMs: data.durationMs.present
          ? data.durationMs.value
          : this.durationMs,
      curveIn: data.curveIn.present ? data.curveIn.value : this.curveIn,
      curveOut: data.curveOut.present ? data.curveOut.value : this.curveOut,
    );
  }

  @override
  String toString() {
    return (StringBuffer('TransitionRow(')
          ..write('id: $id, ')
          ..write('playlist: $playlist, ')
          ..write('fromId: $fromId, ')
          ..write('toId: $toId, ')
          ..write('mode: $mode, ')
          ..write('durationMs: $durationMs, ')
          ..write('curveIn: $curveIn, ')
          ..write('curveOut: $curveOut')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    id,
    playlist,
    fromId,
    toId,
    mode,
    durationMs,
    curveIn,
    curveOut,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is TransitionRow &&
          other.id == this.id &&
          other.playlist == this.playlist &&
          other.fromId == this.fromId &&
          other.toId == this.toId &&
          other.mode == this.mode &&
          other.durationMs == this.durationMs &&
          other.curveIn == this.curveIn &&
          other.curveOut == this.curveOut);
}

class TransitionsCompanion extends UpdateCompanion<TransitionRow> {
  final Value<int> id;
  final Value<String?> playlist;
  final Value<String?> fromId;
  final Value<String?> toId;
  final Value<String> mode;
  final Value<int> durationMs;
  final Value<String?> curveIn;
  final Value<String?> curveOut;
  const TransitionsCompanion({
    this.id = const Value.absent(),
    this.playlist = const Value.absent(),
    this.fromId = const Value.absent(),
    this.toId = const Value.absent(),
    this.mode = const Value.absent(),
    this.durationMs = const Value.absent(),
    this.curveIn = const Value.absent(),
    this.curveOut = const Value.absent(),
  });
  TransitionsCompanion.insert({
    this.id = const Value.absent(),
    this.playlist = const Value.absent(),
    this.fromId = const Value.absent(),
    this.toId = const Value.absent(),
    this.mode = const Value.absent(),
    this.durationMs = const Value.absent(),
    this.curveIn = const Value.absent(),
    this.curveOut = const Value.absent(),
  });
  static Insertable<TransitionRow> custom({
    Expression<int>? id,
    Expression<String>? playlist,
    Expression<String>? fromId,
    Expression<String>? toId,
    Expression<String>? mode,
    Expression<int>? durationMs,
    Expression<String>? curveIn,
    Expression<String>? curveOut,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (playlist != null) 'playlist': playlist,
      if (fromId != null) 'from_id': fromId,
      if (toId != null) 'to_id': toId,
      if (mode != null) 'mode': mode,
      if (durationMs != null) 'duration_ms': durationMs,
      if (curveIn != null) 'curve_in': curveIn,
      if (curveOut != null) 'curve_out': curveOut,
    });
  }

  TransitionsCompanion copyWith({
    Value<int>? id,
    Value<String?>? playlist,
    Value<String?>? fromId,
    Value<String?>? toId,
    Value<String>? mode,
    Value<int>? durationMs,
    Value<String?>? curveIn,
    Value<String?>? curveOut,
  }) {
    return TransitionsCompanion(
      id: id ?? this.id,
      playlist: playlist ?? this.playlist,
      fromId: fromId ?? this.fromId,
      toId: toId ?? this.toId,
      mode: mode ?? this.mode,
      durationMs: durationMs ?? this.durationMs,
      curveIn: curveIn ?? this.curveIn,
      curveOut: curveOut ?? this.curveOut,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<int>(id.value);
    }
    if (playlist.present) {
      map['playlist'] = Variable<String>(playlist.value);
    }
    if (fromId.present) {
      map['from_id'] = Variable<String>(fromId.value);
    }
    if (toId.present) {
      map['to_id'] = Variable<String>(toId.value);
    }
    if (mode.present) {
      map['mode'] = Variable<String>(mode.value);
    }
    if (durationMs.present) {
      map['duration_ms'] = Variable<int>(durationMs.value);
    }
    if (curveIn.present) {
      map['curve_in'] = Variable<String>(curveIn.value);
    }
    if (curveOut.present) {
      map['curve_out'] = Variable<String>(curveOut.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('TransitionsCompanion(')
          ..write('id: $id, ')
          ..write('playlist: $playlist, ')
          ..write('fromId: $fromId, ')
          ..write('toId: $toId, ')
          ..write('mode: $mode, ')
          ..write('durationMs: $durationMs, ')
          ..write('curveIn: $curveIn, ')
          ..write('curveOut: $curveOut')
          ..write(')'))
        .toString();
  }
}

class $ColorMemoryTable extends ColorMemory
    with TableInfo<$ColorMemoryTable, ColorMemoryRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $ColorMemoryTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _albumKeyMeta = const VerificationMeta(
    'albumKey',
  );
  @override
  late final GeneratedColumn<String> albumKey = GeneratedColumn<String>(
    'album_key',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _seedArgbMeta = const VerificationMeta(
    'seedArgb',
  );
  @override
  late final GeneratedColumn<int> seedArgb = GeneratedColumn<int>(
    'seed_argb',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _updatedAtMeta = const VerificationMeta(
    'updatedAt',
  );
  @override
  late final GeneratedColumn<int> updatedAt = GeneratedColumn<int>(
    'updated_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  @override
  List<GeneratedColumn> get $columns => [albumKey, seedArgb, updatedAt];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'color_memory';
  @override
  VerificationContext validateIntegrity(
    Insertable<ColorMemoryRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('album_key')) {
      context.handle(
        _albumKeyMeta,
        albumKey.isAcceptableOrUnknown(data['album_key']!, _albumKeyMeta),
      );
    } else if (isInserting) {
      context.missing(_albumKeyMeta);
    }
    if (data.containsKey('seed_argb')) {
      context.handle(
        _seedArgbMeta,
        seedArgb.isAcceptableOrUnknown(data['seed_argb']!, _seedArgbMeta),
      );
    }
    if (data.containsKey('updated_at')) {
      context.handle(
        _updatedAtMeta,
        updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {albumKey};
  @override
  ColorMemoryRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return ColorMemoryRow(
      albumKey: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}album_key'],
      )!,
      seedArgb: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}seed_argb'],
      )!,
      updatedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}updated_at'],
      )!,
    );
  }

  @override
  $ColorMemoryTable createAlias(String alias) {
    return $ColorMemoryTable(attachedDatabase, alias);
  }
}

class ColorMemoryRow extends DataClass implements Insertable<ColorMemoryRow> {
  final String albumKey;
  final int seedArgb;
  final int updatedAt;
  const ColorMemoryRow({
    required this.albumKey,
    required this.seedArgb,
    required this.updatedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['album_key'] = Variable<String>(albumKey);
    map['seed_argb'] = Variable<int>(seedArgb);
    map['updated_at'] = Variable<int>(updatedAt);
    return map;
  }

  ColorMemoryCompanion toCompanion(bool nullToAbsent) {
    return ColorMemoryCompanion(
      albumKey: Value(albumKey),
      seedArgb: Value(seedArgb),
      updatedAt: Value(updatedAt),
    );
  }

  factory ColorMemoryRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return ColorMemoryRow(
      albumKey: serializer.fromJson<String>(json['albumKey']),
      seedArgb: serializer.fromJson<int>(json['seedArgb']),
      updatedAt: serializer.fromJson<int>(json['updatedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'albumKey': serializer.toJson<String>(albumKey),
      'seedArgb': serializer.toJson<int>(seedArgb),
      'updatedAt': serializer.toJson<int>(updatedAt),
    };
  }

  ColorMemoryRow copyWith({String? albumKey, int? seedArgb, int? updatedAt}) =>
      ColorMemoryRow(
        albumKey: albumKey ?? this.albumKey,
        seedArgb: seedArgb ?? this.seedArgb,
        updatedAt: updatedAt ?? this.updatedAt,
      );
  ColorMemoryRow copyWithCompanion(ColorMemoryCompanion data) {
    return ColorMemoryRow(
      albumKey: data.albumKey.present ? data.albumKey.value : this.albumKey,
      seedArgb: data.seedArgb.present ? data.seedArgb.value : this.seedArgb,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('ColorMemoryRow(')
          ..write('albumKey: $albumKey, ')
          ..write('seedArgb: $seedArgb, ')
          ..write('updatedAt: $updatedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(albumKey, seedArgb, updatedAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ColorMemoryRow &&
          other.albumKey == this.albumKey &&
          other.seedArgb == this.seedArgb &&
          other.updatedAt == this.updatedAt);
}

class ColorMemoryCompanion extends UpdateCompanion<ColorMemoryRow> {
  final Value<String> albumKey;
  final Value<int> seedArgb;
  final Value<int> updatedAt;
  final Value<int> rowid;
  const ColorMemoryCompanion({
    this.albumKey = const Value.absent(),
    this.seedArgb = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  ColorMemoryCompanion.insert({
    required String albumKey,
    this.seedArgb = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  }) : albumKey = Value(albumKey);
  static Insertable<ColorMemoryRow> custom({
    Expression<String>? albumKey,
    Expression<int>? seedArgb,
    Expression<int>? updatedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (albumKey != null) 'album_key': albumKey,
      if (seedArgb != null) 'seed_argb': seedArgb,
      if (updatedAt != null) 'updated_at': updatedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  ColorMemoryCompanion copyWith({
    Value<String>? albumKey,
    Value<int>? seedArgb,
    Value<int>? updatedAt,
    Value<int>? rowid,
  }) {
    return ColorMemoryCompanion(
      albumKey: albumKey ?? this.albumKey,
      seedArgb: seedArgb ?? this.seedArgb,
      updatedAt: updatedAt ?? this.updatedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (albumKey.present) {
      map['album_key'] = Variable<String>(albumKey.value);
    }
    if (seedArgb.present) {
      map['seed_argb'] = Variable<int>(seedArgb.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = Variable<int>(updatedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('ColorMemoryCompanion(')
          ..write('albumKey: $albumKey, ')
          ..write('seedArgb: $seedArgb, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('rowid: $rowid')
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
  late final $TransitionsTable transitions = $TransitionsTable(this);
  late final $ColorMemoryTable colorMemory = $ColorMemoryTable(this);
  late final Index idxTracksAvailableOrdinal = Index(
    'idx_tracks_available_ordinal',
    'CREATE INDEX idx_tracks_available_ordinal ON tracks (available, ordinal)',
  );
  late final Index idxTracksArtistTitle = Index(
    'idx_tracks_artist_title',
    'CREATE INDEX idx_tracks_artist_title ON tracks (artist_norm, title_norm)',
  );
  late final Index idxTracksAlbumDiscNumber = Index(
    'idx_tracks_album_disc_number',
    'CREATE INDEX idx_tracks_album_disc_number ON tracks (album_norm, disc, number)',
  );
  late final Index idxListEntriesListPos = Index(
    'idx_list_entries_list_pos',
    'CREATE INDEX idx_list_entries_list_pos ON list_entries (list_name, position)',
  );
  late final Index idxListensTrackStamp = Index(
    'idx_listens_track_stamp',
    'CREATE INDEX idx_listens_track_stamp ON listens (track_id, stamp DESC)',
  );
  late final Index idxBookmarksTrackMs = Index(
    'idx_bookmarks_track_ms',
    'CREATE INDEX idx_bookmarks_track_ms ON bookmarks (track_id, ms)',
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
    transitions,
    colorMemory,
    idxTracksAvailableOrdinal,
    idxTracksArtistTitle,
    idxTracksAlbumDiscNumber,
    idxListEntriesListPos,
    idxListensTrackStamp,
    idxBookmarksTrackMs,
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
  Value<String> title,
  Value<String> artist,
  Value<String> album,
  Value<String> albumArtist,
  Value<String> composer,
  Value<String> genre,
  Value<int> ms,
  Value<String> art,
  Value<String> folder,
  Value<String> format,
  Value<int> year,
  Value<int> number,
  Value<int> disc,
  Value<int> modifiedMs,
  Value<int> sizeBytes,
  Value<String> url,
  Value<String> file,
  Value<String> path,
  Value<int> bpm,
  Value<int> bitrate,
  Value<int> sampleRate,
  Value<double> replayGainDb,
  Value<int?> rating,
  Value<String?> mbids,
  Value<bool> available,
  Value<int> ordinal,
  Value<String> artistNorm,
  Value<String> titleNorm,
  Value<String> albumNorm,
  Value<int> rowid,
});
typedef $$TracksTableUpdateCompanionBuilder = TracksCompanion Function({
  Value<String> id,
  Value<String> title,
  Value<String> artist,
  Value<String> album,
  Value<String> albumArtist,
  Value<String> composer,
  Value<String> genre,
  Value<int> ms,
  Value<String> art,
  Value<String> folder,
  Value<String> format,
  Value<int> year,
  Value<int> number,
  Value<int> disc,
  Value<int> modifiedMs,
  Value<int> sizeBytes,
  Value<String> url,
  Value<String> file,
  Value<String> path,
  Value<int> bpm,
  Value<int> bitrate,
  Value<int> sampleRate,
  Value<double> replayGainDb,
  Value<int?> rating,
  Value<String?> mbids,
  Value<bool> available,
  Value<int> ordinal,
  Value<String> artistNorm,
  Value<String> titleNorm,
  Value<String> albumNorm,
  Value<int> rowid,
});

final class $$TracksTableReferences
    extends BaseReferences<_$AppDatabase, $TracksTable, TrackRow> {
  $$TracksTableReferences(super.$_db, super.$_table, super.$_typedResult);

  static MultiTypedResultKey<$ListEntriesTable, List<PlaylistEntryRow>>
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

  ColumnFilters<String> get artist => $composableBuilder(
    column: $table.artist,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get album => $composableBuilder(
    column: $table.album,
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

  ColumnFilters<int> get ms => $composableBuilder(
    column: $table.ms,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get art => $composableBuilder(
    column: $table.art,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get folder => $composableBuilder(
    column: $table.folder,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get format => $composableBuilder(
    column: $table.format,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get year => $composableBuilder(
    column: $table.year,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get number => $composableBuilder(
    column: $table.number,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get disc => $composableBuilder(
    column: $table.disc,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get modifiedMs => $composableBuilder(
    column: $table.modifiedMs,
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

  ColumnFilters<String> get file => $composableBuilder(
    column: $table.file,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get path => $composableBuilder(
    column: $table.path,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get bpm => $composableBuilder(
    column: $table.bpm,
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

  ColumnFilters<int> get rating => $composableBuilder(
    column: $table.rating,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get mbids => $composableBuilder(
    column: $table.mbids,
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

  ColumnFilters<String> get artistNorm => $composableBuilder(
    column: $table.artistNorm,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get titleNorm => $composableBuilder(
    column: $table.titleNorm,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get albumNorm => $composableBuilder(
    column: $table.albumNorm,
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

  ColumnOrderings<String> get artist => $composableBuilder(
    column: $table.artist,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get album => $composableBuilder(
    column: $table.album,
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

  ColumnOrderings<int> get ms => $composableBuilder(
    column: $table.ms,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get art => $composableBuilder(
    column: $table.art,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get folder => $composableBuilder(
    column: $table.folder,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get format => $composableBuilder(
    column: $table.format,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get year => $composableBuilder(
    column: $table.year,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get number => $composableBuilder(
    column: $table.number,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get disc => $composableBuilder(
    column: $table.disc,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get modifiedMs => $composableBuilder(
    column: $table.modifiedMs,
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

  ColumnOrderings<String> get file => $composableBuilder(
    column: $table.file,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get path => $composableBuilder(
    column: $table.path,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get bpm => $composableBuilder(
    column: $table.bpm,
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

  ColumnOrderings<int> get rating => $composableBuilder(
    column: $table.rating,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get mbids => $composableBuilder(
    column: $table.mbids,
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

  ColumnOrderings<String> get artistNorm => $composableBuilder(
    column: $table.artistNorm,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get titleNorm => $composableBuilder(
    column: $table.titleNorm,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get albumNorm => $composableBuilder(
    column: $table.albumNorm,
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

  GeneratedColumn<String> get artist =>
      $composableBuilder(column: $table.artist, builder: (column) => column);

  GeneratedColumn<String> get album =>
      $composableBuilder(column: $table.album, builder: (column) => column);

  GeneratedColumn<String> get albumArtist => $composableBuilder(
    column: $table.albumArtist,
    builder: (column) => column,
  );

  GeneratedColumn<String> get composer =>
      $composableBuilder(column: $table.composer, builder: (column) => column);

  GeneratedColumn<String> get genre =>
      $composableBuilder(column: $table.genre, builder: (column) => column);

  GeneratedColumn<int> get ms =>
      $composableBuilder(column: $table.ms, builder: (column) => column);

  GeneratedColumn<String> get art =>
      $composableBuilder(column: $table.art, builder: (column) => column);

  GeneratedColumn<String> get folder =>
      $composableBuilder(column: $table.folder, builder: (column) => column);

  GeneratedColumn<String> get format =>
      $composableBuilder(column: $table.format, builder: (column) => column);

  GeneratedColumn<int> get year =>
      $composableBuilder(column: $table.year, builder: (column) => column);

  GeneratedColumn<int> get number =>
      $composableBuilder(column: $table.number, builder: (column) => column);

  GeneratedColumn<int> get disc =>
      $composableBuilder(column: $table.disc, builder: (column) => column);

  GeneratedColumn<int> get modifiedMs => $composableBuilder(
    column: $table.modifiedMs,
    builder: (column) => column,
  );

  GeneratedColumn<int> get sizeBytes =>
      $composableBuilder(column: $table.sizeBytes, builder: (column) => column);

  GeneratedColumn<String> get url =>
      $composableBuilder(column: $table.url, builder: (column) => column);

  GeneratedColumn<String> get file =>
      $composableBuilder(column: $table.file, builder: (column) => column);

  GeneratedColumn<String> get path =>
      $composableBuilder(column: $table.path, builder: (column) => column);

  GeneratedColumn<int> get bpm =>
      $composableBuilder(column: $table.bpm, builder: (column) => column);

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

  GeneratedColumn<int> get rating =>
      $composableBuilder(column: $table.rating, builder: (column) => column);

  GeneratedColumn<String> get mbids =>
      $composableBuilder(column: $table.mbids, builder: (column) => column);

  GeneratedColumn<bool> get available =>
      $composableBuilder(column: $table.available, builder: (column) => column);

  GeneratedColumn<int> get ordinal =>
      $composableBuilder(column: $table.ordinal, builder: (column) => column);

  GeneratedColumn<String> get artistNorm => $composableBuilder(
    column: $table.artistNorm,
    builder: (column) => column,
  );

  GeneratedColumn<String> get titleNorm =>
      $composableBuilder(column: $table.titleNorm, builder: (column) => column);

  GeneratedColumn<String> get albumNorm =>
      $composableBuilder(column: $table.albumNorm, builder: (column) => column);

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
                Value<String> artist = const Value.absent(),
                Value<String> album = const Value.absent(),
                Value<String> albumArtist = const Value.absent(),
                Value<String> composer = const Value.absent(),
                Value<String> genre = const Value.absent(),
                Value<int> ms = const Value.absent(),
                Value<String> art = const Value.absent(),
                Value<String> folder = const Value.absent(),
                Value<String> format = const Value.absent(),
                Value<int> year = const Value.absent(),
                Value<int> number = const Value.absent(),
                Value<int> disc = const Value.absent(),
                Value<int> modifiedMs = const Value.absent(),
                Value<int> sizeBytes = const Value.absent(),
                Value<String> url = const Value.absent(),
                Value<String> file = const Value.absent(),
                Value<String> path = const Value.absent(),
                Value<int> bpm = const Value.absent(),
                Value<int> bitrate = const Value.absent(),
                Value<int> sampleRate = const Value.absent(),
                Value<double> replayGainDb = const Value.absent(),
                Value<int?> rating = const Value.absent(),
                Value<String?> mbids = const Value.absent(),
                Value<bool> available = const Value.absent(),
                Value<int> ordinal = const Value.absent(),
                Value<String> artistNorm = const Value.absent(),
                Value<String> titleNorm = const Value.absent(),
                Value<String> albumNorm = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => TracksCompanion(
                id: id,
                title: title,
                artist: artist,
                album: album,
                albumArtist: albumArtist,
                composer: composer,
                genre: genre,
                ms: ms,
                art: art,
                folder: folder,
                format: format,
                year: year,
                number: number,
                disc: disc,
                modifiedMs: modifiedMs,
                sizeBytes: sizeBytes,
                url: url,
                file: file,
                path: path,
                bpm: bpm,
                bitrate: bitrate,
                sampleRate: sampleRate,
                replayGainDb: replayGainDb,
                rating: rating,
                mbids: mbids,
                available: available,
                ordinal: ordinal,
                artistNorm: artistNorm,
                titleNorm: titleNorm,
                albumNorm: albumNorm,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                Value<String> title = const Value.absent(),
                Value<String> artist = const Value.absent(),
                Value<String> album = const Value.absent(),
                Value<String> albumArtist = const Value.absent(),
                Value<String> composer = const Value.absent(),
                Value<String> genre = const Value.absent(),
                Value<int> ms = const Value.absent(),
                Value<String> art = const Value.absent(),
                Value<String> folder = const Value.absent(),
                Value<String> format = const Value.absent(),
                Value<int> year = const Value.absent(),
                Value<int> number = const Value.absent(),
                Value<int> disc = const Value.absent(),
                Value<int> modifiedMs = const Value.absent(),
                Value<int> sizeBytes = const Value.absent(),
                Value<String> url = const Value.absent(),
                Value<String> file = const Value.absent(),
                Value<String> path = const Value.absent(),
                Value<int> bpm = const Value.absent(),
                Value<int> bitrate = const Value.absent(),
                Value<int> sampleRate = const Value.absent(),
                Value<double> replayGainDb = const Value.absent(),
                Value<int?> rating = const Value.absent(),
                Value<String?> mbids = const Value.absent(),
                Value<bool> available = const Value.absent(),
                Value<int> ordinal = const Value.absent(),
                Value<String> artistNorm = const Value.absent(),
                Value<String> titleNorm = const Value.absent(),
                Value<String> albumNorm = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => TracksCompanion.insert(
                id: id,
                title: title,
                artist: artist,
                album: album,
                albumArtist: albumArtist,
                composer: composer,
                genre: genre,
                ms: ms,
                art: art,
                folder: folder,
                format: format,
                year: year,
                number: number,
                disc: disc,
                modifiedMs: modifiedMs,
                sizeBytes: sizeBytes,
                url: url,
                file: file,
                path: path,
                bpm: bpm,
                bitrate: bitrate,
                sampleRate: sampleRate,
                replayGainDb: replayGainDb,
                rating: rating,
                mbids: mbids,
                available: available,
                ordinal: ordinal,
                artistNorm: artistNorm,
                titleNorm: titleNorm,
                albumNorm: albumNorm,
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
                      PlaylistEntryRow,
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

  static MultiTypedResultKey<$ListEntriesTable, List<PlaylistEntryRow>>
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
                      PlaylistEntryRow,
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
      Value<int> position,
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
    extends BaseReferences<_$AppDatabase, $ListEntriesTable, PlaylistEntryRow> {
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
          PlaylistEntryRow,
          $$ListEntriesTableFilterComposer,
          $$ListEntriesTableOrderingComposer,
          $$ListEntriesTableAnnotationComposer,
          $$ListEntriesTableCreateCompanionBuilder,
          $$ListEntriesTableUpdateCompanionBuilder,
          (PlaylistEntryRow, $$ListEntriesTableReferences),
          PlaylistEntryRow,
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
                Value<int> position = const Value.absent(),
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
                  e.readTable<$ListEntriesTable, PlaylistEntryRow>(table),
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
      PlaylistEntryRow,
      $$ListEntriesTableFilterComposer,
      $$ListEntriesTableOrderingComposer,
      $$ListEntriesTableAnnotationComposer,
      $$ListEntriesTableCreateCompanionBuilder,
      $$ListEntriesTableUpdateCompanionBuilder,
      (PlaylistEntryRow, $$ListEntriesTableReferences),
      PlaylistEntryRow,
      PrefetchHooks Function({bool listName, bool trackId})
    >;
typedef $$ListensTableCreateCompanionBuilder = ListensCompanion Function({
  Value<int> id,
  Value<String> trackId,
  Value<int> stamp,
  Value<int> seconds,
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
                Value<String> trackId = const Value.absent(),
                Value<int> stamp = const Value.absent(),
                Value<int> seconds = const Value.absent(),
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
  Value<String> body,
  Value<String> source,
  Value<int> fetchedAt,
  Value<int> rowid,
});
typedef $$LyricsTableUpdateCompanionBuilder = LyricsCompanion Function({
  Value<String> trackId,
  Value<String> body,
  Value<String> source,
  Value<int> fetchedAt,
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
          LyricsRow,
          $$LyricsTableFilterComposer,
          $$LyricsTableOrderingComposer,
          $$LyricsTableAnnotationComposer,
          $$LyricsTableCreateCompanionBuilder,
          $$LyricsTableUpdateCompanionBuilder,
          (LyricsRow, BaseReferences<_$AppDatabase, $LyricsTable, LyricsRow>),
          LyricsRow,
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
                Value<String> source = const Value.absent(),
                Value<int> fetchedAt = const Value.absent(),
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
                Value<String> body = const Value.absent(),
                Value<String> source = const Value.absent(),
                Value<int> fetchedAt = const Value.absent(),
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
                  e.readTable<$LyricsTable, LyricsRow>(table),
                  BaseReferences<_$AppDatabase, $LyricsTable, LyricsRow>(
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
      LyricsRow,
      $$LyricsTableFilterComposer,
      $$LyricsTableOrderingComposer,
      $$LyricsTableAnnotationComposer,
      $$LyricsTableCreateCompanionBuilder,
      $$LyricsTableUpdateCompanionBuilder,
      (LyricsRow, BaseReferences<_$AppDatabase, $LyricsTable, LyricsRow>),
      LyricsRow,
      PrefetchHooks Function()
    >;
typedef $$BookmarksTableCreateCompanionBuilder = BookmarksCompanion Function({
  Value<int> id,
  Value<String> trackId,
  Value<int> ms,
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
            Value<String> trackId = const Value.absent(),
            Value<int> ms = const Value.absent(),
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
typedef $$TransitionsTableCreateCompanionBuilder =
    TransitionsCompanion Function({
      Value<int> id,
      Value<String?> playlist,
      Value<String?> fromId,
      Value<String?> toId,
      Value<String> mode,
      Value<int> durationMs,
      Value<String?> curveIn,
      Value<String?> curveOut,
    });
typedef $$TransitionsTableUpdateCompanionBuilder =
    TransitionsCompanion Function({
      Value<int> id,
      Value<String?> playlist,
      Value<String?> fromId,
      Value<String?> toId,
      Value<String> mode,
      Value<int> durationMs,
      Value<String?> curveIn,
      Value<String?> curveOut,
    });

class $$TransitionsTableFilterComposer
    extends Composer<_$AppDatabase, $TransitionsTable> {
  $$TransitionsTableFilterComposer({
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

  ColumnFilters<String> get playlist => $composableBuilder(
    column: $table.playlist,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get fromId => $composableBuilder(
    column: $table.fromId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get toId => $composableBuilder(
    column: $table.toId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get mode => $composableBuilder(
    column: $table.mode,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get durationMs => $composableBuilder(
    column: $table.durationMs,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get curveIn => $composableBuilder(
    column: $table.curveIn,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get curveOut => $composableBuilder(
    column: $table.curveOut,
    builder: (column) => ColumnFilters(column),
  );
}

class $$TransitionsTableOrderingComposer
    extends Composer<_$AppDatabase, $TransitionsTable> {
  $$TransitionsTableOrderingComposer({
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

  ColumnOrderings<String> get playlist => $composableBuilder(
    column: $table.playlist,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get fromId => $composableBuilder(
    column: $table.fromId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get toId => $composableBuilder(
    column: $table.toId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get mode => $composableBuilder(
    column: $table.mode,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get durationMs => $composableBuilder(
    column: $table.durationMs,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get curveIn => $composableBuilder(
    column: $table.curveIn,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get curveOut => $composableBuilder(
    column: $table.curveOut,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$TransitionsTableAnnotationComposer
    extends Composer<_$AppDatabase, $TransitionsTable> {
  $$TransitionsTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get playlist =>
      $composableBuilder(column: $table.playlist, builder: (column) => column);

  GeneratedColumn<String> get fromId =>
      $composableBuilder(column: $table.fromId, builder: (column) => column);

  GeneratedColumn<String> get toId =>
      $composableBuilder(column: $table.toId, builder: (column) => column);

  GeneratedColumn<String> get mode =>
      $composableBuilder(column: $table.mode, builder: (column) => column);

  GeneratedColumn<int> get durationMs => $composableBuilder(
    column: $table.durationMs,
    builder: (column) => column,
  );

  GeneratedColumn<String> get curveIn =>
      $composableBuilder(column: $table.curveIn, builder: (column) => column);

  GeneratedColumn<String> get curveOut =>
      $composableBuilder(column: $table.curveOut, builder: (column) => column);
}

class $$TransitionsTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $TransitionsTable,
          TransitionRow,
          $$TransitionsTableFilterComposer,
          $$TransitionsTableOrderingComposer,
          $$TransitionsTableAnnotationComposer,
          $$TransitionsTableCreateCompanionBuilder,
          $$TransitionsTableUpdateCompanionBuilder,
          (
            TransitionRow,
            BaseReferences<_$AppDatabase, $TransitionsTable, TransitionRow>,
          ),
          TransitionRow,
          PrefetchHooks Function()
        > {
  $$TransitionsTableTableManager(_$AppDatabase db, $TransitionsTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$TransitionsTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$TransitionsTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$TransitionsTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                Value<String?> playlist = const Value.absent(),
                Value<String?> fromId = const Value.absent(),
                Value<String?> toId = const Value.absent(),
                Value<String> mode = const Value.absent(),
                Value<int> durationMs = const Value.absent(),
                Value<String?> curveIn = const Value.absent(),
                Value<String?> curveOut = const Value.absent(),
              }) => TransitionsCompanion(
                id: id,
                playlist: playlist,
                fromId: fromId,
                toId: toId,
                mode: mode,
                durationMs: durationMs,
                curveIn: curveIn,
                curveOut: curveOut,
              ),
          createCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                Value<String?> playlist = const Value.absent(),
                Value<String?> fromId = const Value.absent(),
                Value<String?> toId = const Value.absent(),
                Value<String> mode = const Value.absent(),
                Value<int> durationMs = const Value.absent(),
                Value<String?> curveIn = const Value.absent(),
                Value<String?> curveOut = const Value.absent(),
              }) => TransitionsCompanion.insert(
                id: id,
                playlist: playlist,
                fromId: fromId,
                toId: toId,
                mode: mode,
                durationMs: durationMs,
                curveIn: curveIn,
                curveOut: curveOut,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$TransitionsTable, TransitionRow>(table),
                  BaseReferences<
                    _$AppDatabase,
                    $TransitionsTable,
                    TransitionRow
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$TransitionsTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $TransitionsTable,
      TransitionRow,
      $$TransitionsTableFilterComposer,
      $$TransitionsTableOrderingComposer,
      $$TransitionsTableAnnotationComposer,
      $$TransitionsTableCreateCompanionBuilder,
      $$TransitionsTableUpdateCompanionBuilder,
      (
        TransitionRow,
        BaseReferences<_$AppDatabase, $TransitionsTable, TransitionRow>,
      ),
      TransitionRow,
      PrefetchHooks Function()
    >;
typedef $$ColorMemoryTableCreateCompanionBuilder =
    ColorMemoryCompanion Function({
      required String albumKey,
      Value<int> seedArgb,
      Value<int> updatedAt,
      Value<int> rowid,
    });
typedef $$ColorMemoryTableUpdateCompanionBuilder =
    ColorMemoryCompanion Function({
      Value<String> albumKey,
      Value<int> seedArgb,
      Value<int> updatedAt,
      Value<int> rowid,
    });

class $$ColorMemoryTableFilterComposer
    extends Composer<_$AppDatabase, $ColorMemoryTable> {
  $$ColorMemoryTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get albumKey => $composableBuilder(
    column: $table.albumKey,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get seedArgb => $composableBuilder(
    column: $table.seedArgb,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnFilters(column),
  );
}

class $$ColorMemoryTableOrderingComposer
    extends Composer<_$AppDatabase, $ColorMemoryTable> {
  $$ColorMemoryTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get albumKey => $composableBuilder(
    column: $table.albumKey,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get seedArgb => $composableBuilder(
    column: $table.seedArgb,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$ColorMemoryTableAnnotationComposer
    extends Composer<_$AppDatabase, $ColorMemoryTable> {
  $$ColorMemoryTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get albumKey =>
      $composableBuilder(column: $table.albumKey, builder: (column) => column);

  GeneratedColumn<int> get seedArgb =>
      $composableBuilder(column: $table.seedArgb, builder: (column) => column);

  GeneratedColumn<int> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => column);
}

class $$ColorMemoryTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $ColorMemoryTable,
          ColorMemoryRow,
          $$ColorMemoryTableFilterComposer,
          $$ColorMemoryTableOrderingComposer,
          $$ColorMemoryTableAnnotationComposer,
          $$ColorMemoryTableCreateCompanionBuilder,
          $$ColorMemoryTableUpdateCompanionBuilder,
          (
            ColorMemoryRow,
            BaseReferences<_$AppDatabase, $ColorMemoryTable, ColorMemoryRow>,
          ),
          ColorMemoryRow,
          PrefetchHooks Function()
        > {
  $$ColorMemoryTableTableManager(_$AppDatabase db, $ColorMemoryTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$ColorMemoryTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$ColorMemoryTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$ColorMemoryTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> albumKey = const Value.absent(),
                Value<int> seedArgb = const Value.absent(),
                Value<int> updatedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => ColorMemoryCompanion(
                albumKey: albumKey,
                seedArgb: seedArgb,
                updatedAt: updatedAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String albumKey,
                Value<int> seedArgb = const Value.absent(),
                Value<int> updatedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => ColorMemoryCompanion.insert(
                albumKey: albumKey,
                seedArgb: seedArgb,
                updatedAt: updatedAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$ColorMemoryTable, ColorMemoryRow>(table),
                  BaseReferences<
                    _$AppDatabase,
                    $ColorMemoryTable,
                    ColorMemoryRow
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$ColorMemoryTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $ColorMemoryTable,
      ColorMemoryRow,
      $$ColorMemoryTableFilterComposer,
      $$ColorMemoryTableOrderingComposer,
      $$ColorMemoryTableAnnotationComposer,
      $$ColorMemoryTableCreateCompanionBuilder,
      $$ColorMemoryTableUpdateCompanionBuilder,
      (
        ColorMemoryRow,
        BaseReferences<_$AppDatabase, $ColorMemoryTable, ColorMemoryRow>,
      ),
      ColorMemoryRow,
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
  $$TransitionsTableTableManager get transitions =>
      $$TransitionsTableTableManager(_db, _db.transitions);
  $$ColorMemoryTableTableManager get colorMemory =>
      $$ColorMemoryTableTableManager(_db, _db.colorMemory);
}
