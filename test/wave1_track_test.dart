import 'package:flutter_test/flutter_test.dart';
import 'package:sonata/domain/track.dart';

/// Every field populated, so any dropped field in `copyWith` shows up.
Track fullyPopulated() => const Track(
  'content://media/external/audio/media/42',
  'Nocturne in E-flat major',
  'Maria João Pires',
  album: 'Chopin: The Nocturnes',
  ms: 271000,
  art: 'https://example.com/art.jpg',
  folder: 'Music/Classical',
  format: 'FLAC',
  year: 1996,
  number: 2,
  modified: 1700000000000,
  size: 52428800,
  url: 'file:///storage/emulated/0/Music/track.flac',
  genre: 'Classical',
  file: '02 Nocturne.flac',
  path: '/storage/emulated/0/Music/02 Nocturne.flac',
  composer: 'Frédéric Chopin',
  bpm: 96,
  disc: 1,
  bitrate: 1411,
  sampleRate: 44100,
  replayGainDb: -6.5,
);

void main() {
  group('Track equality', () {
    test(
      'distinct instances with identical values are equal and hash alike',
      () {
        final a = fullyPopulated();
        // fromJson builds a fresh, non-canonical instance with the same values.
        final b = Track.fromJson(a.toJson());
        expect(identical(a, b), isFalse);
        expect(a, equals(b));
        expect(a.hashCode, equals(b.hashCode));
      },
    );

    test('a rebuilt track from JSON equals the original', () {
      final original = fullyPopulated();
      expect(Track.fromJson(original.toJson()), equals(original));
    });

    test('every field participates in equality and hashCode', () {
      final base = fullyPopulated();
      final variants = <String, Track>{
        'id': base.copyWith(id: 'content://media/external/audio/media/43'),
        'title': base.copyWith(title: 'Nocturne in D-flat major'),
        'artist': base.copyWith(artist: 'Arthur Rubinstein'),
        'album': base.copyWith(album: 'Nocturnes'),
        'ms': base.copyWith(ms: 1),
        'art': base.copyWith(art: ''),
        'folder': base.copyWith(folder: 'Other'),
        'format': base.copyWith(format: 'MPEG'),
        'year': base.copyWith(year: 0),
        'number': base.copyWith(number: 0),
        'modified': base.copyWith(modified: 0),
        'size': base.copyWith(size: 0),
        'url': base.copyWith(url: ''),
        'genre': base.copyWith(genre: ''),
        'file': base.copyWith(file: ''),
        'path': base.copyWith(path: ''),
        'composer': base.copyWith(composer: ''),
        'bpm': base.copyWith(bpm: 0),
        'disc': base.copyWith(disc: 0),
        'bitrate': base.copyWith(bitrate: 0),
        'sampleRate': base.copyWith(sampleRate: 0),
        'replayGainDb': base.copyWith(replayGainDb: 0),
      };
      expect(variants.keys, hasLength(22));
      for (final entry in variants.entries) {
        final variant = entry.value;
        expect(variant, isNot(equals(base)), reason: '${entry.key} ignored');
        expect(
          variant.hashCode,
          isNot(equals(base.hashCode)),
          reason: '${entry.key} ignored by hashCode',
        );
      }
    });

    test('a Track never equals a non-Track', () {
      final track = fullyPopulated();
      expect(track, isNot(equals(Object())));
      expect(track, isNot(equals(track.id)));
      expect(track, isNot(equals(track.toJson())));
      expect({track, fullyPopulated()}, hasLength(1));
    });
  });

  group('Track.copyWith', () {
    test('preserves untouched fields when only the title changes', () {
      final original = fullyPopulated();
      final edited = original.copyWith(title: 'Nocturne Op. 9 No. 2');

      expect(edited.title, 'Nocturne Op. 9 No. 2');
      expect(edited.id, original.id);
      expect(edited.artist, original.artist);
      expect(edited.album, original.album);
      expect(edited.ms, original.ms);
      expect(edited.art, original.art);
      expect(edited.folder, original.folder);
      expect(edited.format, original.format);
      expect(edited.year, original.year);
      expect(edited.number, original.number);
      expect(edited.modified, original.modified);
      expect(edited.size, original.size);
      expect(edited.url, original.url);
      expect(edited.genre, original.genre);

      // The fields the old 4-argument copyWith dropped.
      expect(edited.path, original.path);
      expect(edited.file, original.file);
      expect(edited.bitrate, original.bitrate);
      expect(edited.sampleRate, original.sampleRate);
      expect(edited.replayGainDb, original.replayGainDb);
      expect(edited.composer, original.composer);
      expect(edited.bpm, original.bpm);
      expect(edited.disc, original.disc);
    });

    test('round-trips through JSON without losing the enrichment fields', () {
      final original = fullyPopulated();
      final edited = original.copyWith(genre: 'Romantic');
      final restored = Track.fromJson(edited.toJson());
      expect(restored, equals(edited));
      expect(restored.path, original.path);
      expect(restored.file, original.file);
      expect(restored.bitrate, original.bitrate);
      expect(restored.sampleRate, original.sampleRate);
      expect(restored.replayGainDb, original.replayGainDb);
      expect(restored.composer, original.composer);
      expect(restored.bpm, original.bpm);
      expect(restored.disc, original.disc);
      expect(restored.source, Source.device);
    });

    test('replaces multiple fields at once and keeps the rest', () {
      final original = fullyPopulated();
      final edited = original.copyWith(
        title: 'T',
        artist: 'A',
        album: 'B',
        genre: 'C',
        year: 2001,
        composer: 'D',
        bpm: 120,
        disc: 2,
        number: 7,
      );
      expect(
        [
          edited.title,
          edited.artist,
          edited.album,
          edited.genre,
          edited.year,
          edited.composer,
          edited.bpm,
          edited.disc,
          edited.number,
        ],
        ['T', 'A', 'B', 'C', 2001, 'D', 120, 2, 7],
      );
      expect(edited.size, original.size);
      expect(edited.modified, original.modified);
      expect(edited.art, original.art);
      expect(edited.ms, original.ms);
      expect(edited.bitrate, original.bitrate);
      expect(edited.sampleRate, original.sampleRate);
      expect(edited.replayGainDb, original.replayGainDb);
    });

    test('no-op copyWith equals the original', () {
      final original = fullyPopulated();
      expect(original.copyWith(), equals(original));
      expect(original.copyWith().hashCode, original.hashCode);
    });

    test('zero and empty replacements are applied, not treated as absent', () {
      final original = fullyPopulated();
      final cleared = original.copyWith(
        year: 0,
        number: 0,
        bpm: 0,
        disc: 0,
        bitrate: 0,
        sampleRate: 0,
        replayGainDb: 0,
        album: '',
        genre: '',
      );
      expect(cleared.year, 0);
      expect(cleared.number, 0);
      expect(cleared.bpm, 0);
      expect(cleared.disc, 0);
      expect(cleared.bitrate, 0);
      expect(cleared.sampleRate, 0);
      expect(cleared.replayGainDb, 0);
      expect(cleared.album, '');
      expect(cleared.genre, '');
      expect(cleared.title, original.title);
      expect(cleared.path, original.path);
    });

    test('url substitution (conductor path) keeps all other fields', () {
      final original = fullyPopulated();
      final stream = original.copyWith(
        url: 'https://stream.example/track.flac',
      );
      expect(stream.url, 'https://stream.example/track.flac');
      expect(stream.path, original.path);
      expect(stream.file, original.file);
      expect(stream.bitrate, original.bitrate);
      expect(stream.composer, original.composer);
    });
  });

  group('Track JSON compatibility', () {
    test('toJson keeps the historical keys', () {
      expect(fullyPopulated().toJson().keys.toList(), [
        'id',
        'title',
        'artist',
        'album',
        'ms',
        'art',
        'folder',
        'format',
        'year',
        'number',
        'modified',
        'size',
        'url',
        'genre',
        'file',
        'path',
        'composer',
        'bpm',
        'disc',
        'bitrate',
        'sampleRate',
        'replayGainDb',
      ]);
    });

    test('fromJson tolerates rows written before enrichment existed', () {
      final legacy = <String, dynamic>{
        'id': 'audio:abc',
        'title': 'Song',
        'artist': 'Artist',
        'album': 'Album',
        'ms': 1000,
      };
      final track = Track.fromJson(legacy);
      expect(track.bitrate, 0);
      expect(track.sampleRate, 0);
      expect(track.replayGainDb, 0);
      expect(track.composer, '');
      expect(track.path, '');
      expect(track.file, '');
      expect(track.source, Source.audius);
      expect(Track.fromJson(track.toJson()), equals(track));
    });

    test('replayGainDb survives a JSON round trip as a double', () {
      final original = fullyPopulated().copyWith(replayGainDb: -3.25);
      final json = original.toJson();
      expect(json['replayGainDb'], isA<double>());
      final restored = Track.fromJson(json);
      expect(restored.replayGainDb, -3.25);
      expect(restored, equals(original));
    });
  });
}
