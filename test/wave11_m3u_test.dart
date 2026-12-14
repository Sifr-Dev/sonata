import 'package:flutter_test/flutter_test.dart';
import 'package:sonata/data/import/m3u.dart';
import 'package:sonata/domain/track.dart';

Track _device(String path, String title, String artist) => Track(
  id: 'content://media/external/audio/media/$path',
  title: title,
  artist: artist,
  album: 'Album',
  ms: 180000,
  url: path,
);

void main() {
  group('parseM3u', () {
    test('parses EXTINF metadata, groups, and PLAYLIST title', () {
      const content = '''
#EXTM3U
#PLAYLIST:Evening Mix
#EXTINF:183,Oliver Tree - Life Goes On
/storage/emulated/0/Music/oliver_tree/life_goes_on.mp3
#EXTGRP:Chill
#EXTINF:202 group-title="Focus",The Weeknd - Blinding Lights
/storage/emulated/0/Music/weeknd/blinding_lights.mp3
#EXTINF:-1,24/7 Radio Stream
https://example.com/stream.mp3
''';
      final playlist = parseM3u(content);
      expect(playlist.title, 'Evening Mix');
      expect(playlist.entries, hasLength(3));

      final first = playlist.entries[0];
      expect(first.durationMs, 183000);
      expect(first.artistTitle.artist, 'Oliver Tree');
      expect(first.artistTitle.title, 'Life Goes On');
      expect(first.isStream, isFalse);

      final second = playlist.entries[1];
      expect(second.group, 'Focus');
      expect(second.artistTitle.artist, 'The Weeknd');

      final third = playlist.entries[2];
      expect(third.durationMs, isNull);
      expect(third.group, 'Chill');
      expect(third.isStream, isTrue);
    });

    test('tolerates BOM, CRLF, blank lines, and bare entries', () {
      final playlist = parseM3u(
        '\uFEFF#EXTM3U\r\n\r\nfile:///sdcard/a.mp3\r\n#EXTINF:10,No Artist\n\nb.mp3\n',
      );
      expect(playlist.entries, hasLength(2));
      expect(playlist.entries[0].location, 'file:///sdcard/a.mp3');
      expect(playlist.entries[0].title, isNull);
      expect(playlist.entries[1].durationMs, 10000);
      expect(playlist.entries[1].artistTitle.artist, isNull);
      expect(playlist.entries[1].artistTitle.title, 'No Artist');
    });

    test('quoted attribute commas do not split the title', () {
      final playlist = parseM3u(
        '#EXTM3U\n#EXTINF:100 tvg-id="a,b" group-title="x,y",Real Title\n/song.mp3\n',
      );
      final entry = playlist.entries.single;
      expect(entry.title, 'Real Title');
      expect(entry.group, 'x,y');
    });
  });

  group('resolveM3uEntries', () {
    final library = [
      _device(
        '/storage/emulated/0/Music/life_goes_on.mp3',
        'Life Goes On',
        'Oliver Tree',
      ),
      _device(
        '/storage/emulated/0/Music/blinding_lights.flac',
        'Blinding Lights',
        'The Weeknd',
      ),
      _device(
        '/storage/emulated/0/Music/other.mp3',
        'Something Else',
        'Another Artist',
      ),
    ];

    test('matches by exact path, basename, then title/artist', () {
      final playlist = parseM3u('''
#EXTM3U
#EXTINF:183,Oliver Tree - Life Goes On
/storage/emulated/0/Music/life_goes_on.mp3
#EXTINF:202,The Weeknd - Blinding Lights
D:/rips/blinding_lights.flac
#EXTINF:100,Another Artist - Something Else
/nowhere/moved.mp3
''');
      final resolved = resolveM3uEntries(playlist.entries, library);
      expect(resolved.skipped, 0);
      expect(resolved.tracks.map((t) => t.title), [
        'Life Goes On',
        'Blinding Lights',
        'Something Else',
      ]);
    });

    test('unmatched streams become radio tracks, locals are skipped', () {
      final playlist = parseM3u('''
#EXTM3U
#EXTINF:-1,Jazz FM - Late Night Jazz
https://radio.example.com/jazz.mp3
#EXTINF:10,Gone Artist - Gone Song
/storage/gone.mp3
''');
      final resolved = resolveM3uEntries(playlist.entries, library);
      expect(resolved.skipped, 1);
      expect(resolved.tracks, hasLength(1));
      final stream = resolved.tracks.single;
      expect(stream.source, TrackSource.radio);
      expect(stream.title, 'Late Night Jazz');
      expect(stream.artist, 'Jazz FM');
      expect(stream.url, 'https://radio.example.com/jazz.mp3');
    });

    test('empty playlist resolves empty', () {
      final resolved = resolveM3uEntries(const [], library);
      expect(resolved.tracks, isEmpty);
      expect(resolved.skipped, 0);
    });
  });

  group('m3uPlaylistName', () {
    test('prefers PLAYLIST title, falls back to file base name', () {
      expect(m3uPlaylistName('mix.m3u8', 'Evening'), 'Evening');
      expect(
        m3uPlaylistName('/sdcard/Download/road trip.m3u', null),
        'road trip',
      );
      expect(m3uPlaylistName('', null), 'Imported playlist');
    });
  });
}
