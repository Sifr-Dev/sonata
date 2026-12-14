// Wave 10 animated covers: the Flamingo-style local convention in
// lib/domain/animated_art.dart. Pure candidate building is tested
// with invented paths (no filesystem); existence resolution is tested
// against real files in a temp directory.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sonata/domain/animated_art.dart';
import 'package:sonata/domain/track.dart';

Track _device({
  String album = 'My Album',
  String path = '',
  String folder = '',
  String id = 'content://media/external/audio/media/1',
}) => Track(
  id: id,
  title: 'Song One',
  artist: 'Artist One',
  album: album,
  path: path,
  folder: folder,
);

void main() {
  group('sanitizeAlbumFileName', () {
    test('trims and collapses whitespace runs to single spaces', () {
      expect(
        sanitizeAlbumFileName('  Dark Side   of  the Moon  '),
        'Dark Side of the Moon',
      );
      expect(sanitizeAlbumFileName('a\tb\nc  d'), 'a b c d');
    });

    test('path separators and illegal chars become dashes', () {
      expect(sanitizeAlbumFileName('AC/DC'), 'AC-DC');
      expect(
        sanitizeAlbumFileName(r'a/b\c:d*e?f"g<h>i|j'),
        'a-b-c-d-e-f-g-h-i-j',
      );
      expect(sanitizeAlbumFileName('AC/DC: Live?'), 'AC-DC- Live');
      expect(sanitizeAlbumFileName('Live: Remastered?'), 'Live- Remastered');
    });

    test('dash runs collapse and edge dashes/dots are stripped', () {
      expect(sanitizeAlbumFileName('a//b::c'), 'a-b-c');
      expect(sanitizeAlbumFileName('..hidden..'), 'hidden');
      expect(sanitizeAlbumFileName('-already-dashed-'), 'already-dashed');
    });

    test('control characters become dashes', () {
      final withControl = 'a${String.fromCharCode(1)}b';
      expect(sanitizeAlbumFileName(withControl), 'a-b');
    });

    test('unicode letters are preserved', () {
      expect(sanitizeAlbumFileName('Café del Mar'), 'Café del Mar');
      expect(sanitizeAlbumFileName('أغاني الحب'), 'أغاني الحب');
      expect(sanitizeAlbumFileName('Björk — Homogenic'), 'Björk — Homogenic');
    });

    test('empty, blank, separator-only and dot-only albums yield empty', () {
      expect(sanitizeAlbumFileName(''), '');
      expect(sanitizeAlbumFileName('   '), '');
      expect(sanitizeAlbumFileName('///'), '');
      expect(sanitizeAlbumFileName('...'), '');
      expect(sanitizeAlbumFileName('..'), '');
      expect(sanitizeAlbumFileName(' \t '), '');
    });

    test('caps at 80 runes without splitting surrogate pairs', () {
      final long = sanitizeAlbumFileName('a' * 100);
      expect(long, 'a' * 80);
      final emoji = sanitizeAlbumFileName('🎵' * 100);
      expect(emoji.runes.length, 80);
      // The cap may land on a space; that is re-trimmed.
      final landedOnSpace = sanitizeAlbumFileName('${'a' * 79} ${'b' * 20}');
      expect(landedOnSpace, 'a' * 79);
    });
  });

  group('animatedCoverCandidates', () {
    test('landscape order: square, tall, then folder cover', () {
      final track = _device(
        path: '/music/album/song.mp3',
        folder: '/music/album',
      );
      expect(animatedCoverCandidates(track), [
        '/music/album/anim/My Album.mp4',
        '/music/album/anim/My Album.tall.mp4',
        '/music/album/anim/cover.mp4',
      ]);
    });

    test('portrait preference swaps square and tall', () {
      final track = _device(
        path: '/music/album/song.mp3',
        folder: '/music/album',
      );
      expect(animatedCoverCandidates(track, portrait: true), [
        '/music/album/anim/My Album.tall.mp4',
        '/music/album/anim/My Album.mp4',
        '/music/album/anim/cover.mp4',
      ]);
    });

    test('album candidates live beside the file, cover in the folder', () {
      final track = _device(
        path: '/music/album/cd1/song.mp3',
        folder: '/music/album',
      );
      expect(animatedCoverCandidates(track), [
        '/music/album/cd1/anim/My Album.mp4',
        '/music/album/cd1/anim/My Album.tall.mp4',
        // Generic cover beside the track file outranks the folder one
        // (scanned tracks carry only a bare folder NAME, so a
        // folder-relative candidate would miss on device).
        '/music/album/cd1/anim/cover.mp4',
        '/music/album/anim/cover.mp4',
      ]);
    });

    test('album name is sanitized into the file name', () {
      final track = _device(
        album: 'AC/DC: Live?',
        path: '/music/album/song.mp3',
        folder: '/music/album',
      );
      expect(
        animatedCoverCandidates(track).first,
        '/music/album/anim/AC-DC- Live.mp4',
      );
    });

    test('folder is the fallback directory when path has none', () {
      // Empty path (content://-only rows carry no dataPath).
      expect(animatedCoverCandidates(_device(folder: '/music/album')), [
        '/music/album/anim/My Album.mp4',
        '/music/album/anim/My Album.tall.mp4',
        '/music/album/anim/cover.mp4',
      ]);
      // A content:// path is a URI, not a directory: ignore it.
      expect(
        animatedCoverCandidates(
          _device(
            path: 'content://media/external/audio/media/1',
            folder: '/music/album',
          ),
        ).first,
        '/music/album/anim/My Album.mp4',
      );
      // A bare file name has no directory either.
      expect(
        animatedCoverCandidates(
          _device(path: 'song.mp3', folder: '/music/album'),
        ).first,
        '/music/album/anim/My Album.mp4',
      );
    });

    test('trailing slash on the folder does not double up', () {
      final track = _device(
        path: '/music/album/song.mp3',
        folder: '/music/album/',
      );
      expect(
        animatedCoverCandidates(track).last,
        '/music/album/anim/cover.mp4',
      );
    });

    test('empty album keeps only the album-independent folder cover', () {
      final track = _device(
        album: '',
        path: '/music/album/song.mp3',
        folder: '/music/album',
      );
      expect(animatedCoverCandidates(track), ['/music/album/anim/cover.mp4']);
      // ...and the generic cover is found beside the file even with
      // no folder metadata at all.
      final noFolder = _device(album: '  ', path: '/music/album/song.mp3');
      expect(animatedCoverCandidates(noFolder), [
        '/music/album/anim/cover.mp4',
      ]);
      // Only with neither path nor folder is there nothing to offer.
      expect(animatedCoverCandidates(_device(album: '')), isEmpty);
    });

    test('non-device tracks never produce candidates', () {
      final youtube = Track(
        id: 'youtube:abc123',
        title: 'Song',
        album: 'My Album',
        path: '/music/album/song.mp3',
        folder: '/music/album',
      );
      expect(animatedCoverCandidates(youtube), isEmpty);
      expect(animatedCoverPathFor(youtube, portrait: true), isNull);
    });

    test('duplicate candidates are de-duplicated', () {
      // Album named "cover" in its own folder: anim/cover.mp4 would
      // otherwise appear as both candidate 1 and candidate 3.
      final track = _device(
        album: 'cover',
        path: '/music/album/song.mp3',
        folder: '/music/album',
      );
      expect(animatedCoverCandidates(track), [
        '/music/album/anim/cover.mp4',
        '/music/album/anim/cover.tall.mp4',
      ]);
    });

    test('root-level files resolve under /anim', () {
      final track = _device(album: 'X', path: '/song.mp3', folder: '/');
      expect(animatedCoverCandidates(track), [
        '/anim/X.mp4',
        '/anim/X.tall.mp4',
        '/anim/cover.mp4',
      ]);
    });
  });

  group('animatedCoverPathFor (temp dir fixtures)', () {
    late Directory tmp;
    late String albumDir;

    Track tempTrack({String album = 'My Album'}) =>
        _device(album: album, path: '$albumDir/song.mp3', folder: albumDir);

    String createAnimFile(String name) {
      final file = File('$albumDir/anim/$name');
      file.parent.createSync(recursive: true);
      file.writeAsStringSync('not really a video');
      return file.path;
    }

    setUp(() {
      tmp = Directory.systemTemp.createTempSync('sonata_anim_test_');
      albumDir = '${tmp.path}/album';
    });

    tearDown(() {
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    });

    test('none exist → null in both orientations', () {
      expect(animatedCoverPathFor(tempTrack(), portrait: false), isNull);
      expect(animatedCoverPathFor(tempTrack(), portrait: true), isNull);
    });

    test('picks the first existing candidate in order', () {
      final square = createAnimFile('My Album.mp4');
      final tall = createAnimFile('My Album.tall.mp4');
      final cover = createAnimFile('cover.mp4');
      expect(square, isNot(tall));
      expect(square, isNot(cover));
      // Landscape prefers square, portrait prefers tall; both beat
      // the generic folder cover.
      expect(animatedCoverPathFor(tempTrack(), portrait: false), square);
      expect(animatedCoverPathFor(tempTrack(), portrait: true), tall);
    });

    test('falls through missing preferred candidates', () {
      final tall = createAnimFile('My Album.tall.mp4');
      expect(animatedCoverPathFor(tempTrack(), portrait: false), tall);
    });

    test('folder cover is the last resort', () {
      final cover = createAnimFile('cover.mp4');
      expect(animatedCoverPathFor(tempTrack(), portrait: false), cover);
      expect(animatedCoverPathFor(tempTrack(), portrait: true), cover);
    });

    test('empty album resolves to the folder cover only', () {
      final cover = createAnimFile('cover.mp4');
      expect(
        animatedCoverPathFor(tempTrack(album: ''), portrait: false),
        cover,
      );
      expect(
        animatedCoverPathFor(tempTrack(album: '///'), portrait: true),
        cover,
      );
    });

    test('empty album with no cover file → null', () {
      expect(
        animatedCoverPathFor(tempTrack(album: ''), portrait: false),
        isNull,
      );
    });

    test('sanitized album name is used for the on-disk lookup', () {
      final file = createAnimFile('AC-DC- Live.mp4');
      expect(
        animatedCoverPathFor(tempTrack(album: 'AC/DC: Live?'), portrait: false),
        file,
      );
    });
  });
}
