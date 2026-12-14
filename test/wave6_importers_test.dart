import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sonata/data/importers.dart';

Uint8List bytesOf(String s) => Uint8List.fromList(utf8.encode(s));

const spotifyHistoryJson = '''
[
  {"ts": "2024-02-14T21:03:00Z", "master_metadata_track_name": "Cuff It",
   "master_metadata_album_artist_name": "Beyoncé",
   "master_metadata_album_album_name": "Renaissance", "ms_played": 187000,
   "episode_show_name": null},
  {"ts": "2024-02-14T21:10:00Z", "master_metadata_track_name": "Anti-Hero",
   "master_metadata_album_artist_name": "Taylor Swift",
   "master_metadata_album_album_name": "Midnights", "ms_played": 200000,
   "episode_show_name": null},
  {"ts": "2024-02-14T21:20:00Z", "master_metadata_track_name": null,
   "episode_show_name": "Some Podcast", "episode_name": "Ep 1",
   "ms_played": 600000},
  {"ts": "2024-02-14T21:30:00Z", "master_metadata_track_name": null,
   "master_metadata_album_artist_name": null, "ms_played": 5000}
]
''';

const spotifyLikedJson = '''
{"tracks": [
  {"track": {"name": "As It Was", "artists": [{"name": "Harry Styles"}],
             "album": {"name": "Harry's House"}}},
  {"track": {"name": "Song (feat. Someone)", "artists": [{"name": "Beyoncé"}],
             "album": {"name": "X"}}},
  {"track": {"name": null, "artists": [{"name": "Nobody"}]}}
]}
''';

const listenBrainzJson = '''
{"payload": {"listens": [
  {"listened_at": 1707942180, "track_metadata": {
     "track_name": "Levitating", "artist_name": "Dua Lipa",
     "release_name": "Future Nostalgia"}},
  {"listened_at": 1707942300, "track_metadata": {
     "track_name": "Cover Me", "artist_name": "C artist",
     "release_name": "R", "duration": "3:34"}}
]}}
''';

const listenBrainzPlaylistJson = '''
{"playlist": {"title": "My Troi Mix", "track": [
  {"title": "First Song", "creator": "Artist One", "album": "Album A",
   "identifier": [{"identifier": "https://musicbrainz.org/recording/abc"}]},
  {"title": "Second Song", "creator": "Artist Two", "album": "Album B",
   "identifier": [{"identifier": "https://www.youtube.com/watch?v=dQw4w9WgXcQ"}]}
]}}
''';

const youtubeHistoryJson = '''
[
  {"title": "Watched Never Gonna Give You Up",
   "titleUrl": "https://www.youtube.com/watch?v=dQw4w9WgXcQ",
   "time": "2024-02-14T21:03:00.000Z",
   "subtitles": [{"name": "Rick Astley", "url": "https://www.youtube.com/channel/UCuAXFkgDxqtoum2" }]},
  {"title": "Searched for something", "time": "2024-02-14T21:04:00.000Z"},
  {"title": "Watched Deleted Video", "time": "2024-02-14T21:05:00.000Z"}
]
''';

const youtubeHistoryHtml = '''
<html><body>
<div class="outer-cell"><p class="header-cell">YouTube<br/></p></div>
<div class="content-cell"><a href="https://www.youtube.com/watch?v=dQw4w9WgXcQ">Never Gonna Give You Up</a><br/><a href="https://www.youtube.com/channel/UCuAXFkgDxqtoum2">Rick Astley</a><br/>14 Feb 2024, 21:03:07 UTC</div>
<div class="content-cell"><a href="https://music.youtube.com/watch?v=abc123XYZ_-">Tom &amp; Jerry Theme</a><br/><a href="https://www.youtube.com/@CartoonChannel">Cartoon Channel</a><br/>15 Feb 2024, 08:00:00 UTC</div>
</body></html>
''';

const lastFmHeaderless = '''
"Beyoncé","Renaissance","Cuff It","14 Feb 2024, 21:03",212
"Dua Lipa","Future Nostalgia","Levitating","15 Feb 2024, 09:15",203
''';

const lastFmHeaded = '''
artist,album,track,date,duration
Taylor Swift,Midnights,Anti-Hero,"14 Feb 2024, 21:03",3:20
Adele,25,Hello,2024-02-14 21:03:00,295
''';

const appleCsv = '''
Date,Title,Artist,Album,Duration
2024-02-14 21:03:00,Cuff It,Beyoncé,Renaissance,212
2024-02-15 09:15:00,Levitating,Dua Lipa,Future Nostalgia,203
''';

void main() {
  group('Spotify', () {
    test('history parses listens, skips episodes and null tracks', () {
      final plan = parseSpotifyHistory(spotifyHistoryJson);
      expect(plan.source, ImportKind.spotifyHistory);
      expect(plan.listens, hasLength(2));
      final first = plan.listens.first;
      expect(first.title, 'Cuff It');
      expect(first.artist, 'Beyoncé');
      expect(first.album, 'Renaissance');
      expect(first.playedSec, 187);
      expect(
        first.listenedAtMs,
        DateTime.utc(2024, 2, 14, 21, 3).millisecondsSinceEpoch,
      );
      expect(plan.listens[1].title, 'Anti-Hero');
    });

    test('liked songs become normalized keys', () {
      final plan = parseSpotifyLiked(spotifyLikedJson);
      expect(plan.source, ImportKind.spotifyLiked);
      expect(plan.likedKeys, {
        matchKey('Harry Styles', 'As It Was'),
        matchKey('Beyoncé', 'Song'),
      });
      expect(plan.listens, isEmpty);
    });
  });

  group('Last.fm', () {
    test('header-less rows with quoted commas and dates', () {
      final plan = parseLastFm(lastFmHeaderless);
      expect(plan.source, ImportKind.lastFm);
      expect(plan.listens, hasLength(2));
      final first = plan.listens.first;
      expect(first.artist, 'Beyoncé');
      expect(first.title, 'Cuff It');
      expect(first.durationSec, 212);
      expect(
        first.listenedAtMs,
        DateTime(2024, 2, 14, 21, 3).millisecondsSinceEpoch,
      );
    });

    test('headed rows, m:ss duration and ISO-ish date', () {
      final plan = parseLastFm(lastFmHeaded);
      expect(plan.listens, hasLength(2));
      expect(plan.listens[0].durationSec, 200);
      expect(plan.listens[1].title, 'Hello');
      expect(plan.listens[1].durationSec, 295);
      expect(
        plan.listens[1].listenedAtMs,
        DateTime.parse('2024-02-14 21:03:00').millisecondsSinceEpoch,
      );
    });
  });

  group('ListenBrainz', () {
    test('payload listens with epoch dates', () {
      final plan = parseListenBrainz(listenBrainzJson);
      expect(plan.source, ImportKind.listenBrainz);
      expect(plan.listens, hasLength(2));
      expect(plan.listens.first.title, 'Levitating');
      expect(plan.listens.first.album, 'Future Nostalgia');
      expect(plan.listens.first.listenedAtMs, 1707942180 * 1000);
      expect(plan.listens[1].durationSec, 214);
    });

    test('troi playlist with youtube identifier', () {
      final plan = parseListenBrainzPlaylist(listenBrainzPlaylistJson);
      expect(plan.source, ImportKind.listenBrainzPlaylist);
      expect(plan.playlists, hasLength(1));
      expect(plan.playlists.single.name, 'My Troi Mix');
      expect(plan.playlists.single.items, hasLength(2));
      expect(plan.playlists.single.items[0].artist, 'Artist One');
      expect(plan.playlists.single.items[0].videoId, isNull);
      expect(plan.playlists.single.items[1].videoId, 'dQw4w9WgXcQ');
    });
  });

  group('YouTube Takeout', () {
    test('JSON: Watched stripped, videoId + channel + time kept', () {
      final plan = parseYoutubeJson(youtubeHistoryJson);
      expect(plan.source, ImportKind.youtubeHistory);
      // Search entry (no watch URL, no "Watched") is skipped.
      expect(plan.listens, hasLength(2));
      final first = plan.listens.first;
      expect(first.title, 'Never Gonna Give You Up');
      expect(first.videoId, 'dQw4w9WgXcQ');
      expect(first.artist, 'Rick Astley');
      expect(
        first.listenedAtMs,
        DateTime.utc(2024, 2, 14, 21, 3).millisecondsSinceEpoch,
      );
      expect(plan.listens[1].title, 'Deleted Video');
      expect(plan.listens[1].videoId, isNull);
    });

    test('HTML: anchors, entities, channel and UTC dates', () {
      final plan = parseYoutubeHtml(youtubeHistoryHtml);
      expect(plan.listens, hasLength(2));
      final first = plan.listens.first;
      expect(first.videoId, 'dQw4w9WgXcQ');
      expect(first.title, 'Never Gonna Give You Up');
      expect(first.artist, 'Rick Astley');
      expect(
        first.listenedAtMs,
        DateTime(2024, 2, 14, 21, 3, 7).millisecondsSinceEpoch,
      );
      expect(plan.listens[1].title, 'Tom & Jerry Theme');
      expect(plan.listens[1].artist, 'Cartoon Channel');
      expect(plan.listens[1].videoId, 'abc123XYZ_-');
    });

    test('liked filename routes HTML to a playlist', () {
      final plan = parseImport(
        bytesOf(youtubeHistoryHtml),
        fileName: 'liked-videos.html',
      );
      expect(plan.source, ImportKind.youtubeLiked);
      expect(plan.listens, isEmpty);
      expect(plan.playlists.single.name, 'YouTube Liked');
      expect(plan.playlists.single.items, hasLength(2));
    });
  });

  group('Apple Music', () {
    test('probes headers by name', () {
      final plan = parseAppleMusic(appleCsv);
      expect(plan.source, ImportKind.appleMusic);
      expect(plan.listens, hasLength(2));
      expect(plan.listens.first.title, 'Cuff It');
      expect(plan.listens.first.artist, 'Beyoncé');
      expect(plan.listens.first.durationSec, 212);
      expect(
        plan.listens.first.listenedAtMs,
        DateTime.parse('2024-02-14 21:03:00').millisecondsSinceEpoch,
      );
    });
  });

  group('matchKey normalization', () {
    test('feat. qualifiers are dropped (bracketed and bare)', () {
      expect(
        matchKey('Beyoncé', 'Song (feat. Jay-Z)'),
        matchKey('beyonce', 'song'),
      );
      expect(matchKey('A', 'Song feat. B'), matchKey('a', 'song'));
      expect(matchKey('A feat. B', 'Song'), matchKey('A', 'Song'));
    });

    test('remaster qualifiers are dropped', () {
      expect(
        matchKey('Artist', 'Title (Remastered 2011)'),
        matchKey('artist', 'title'),
      );
      expect(
        matchKey('Artist', 'Title - Remastered 2011'),
        matchKey('artist', 'title'),
      );
    });

    test('diacritics fold and case/punctuation collapse', () {
      expect(
        matchKey('Beyoncé', 'Café del Mar!'),
        matchKey('BEYONCE', 'cafe del mar'),
      );
      expect(matchKey('AC/DC', 'T.N.T.'), matchKey('ac dc', 't n t'));
      expect(matchKey('A & B', "Don't Stop"), matchKey('a and b', 'dont stop'));
    });

    test('missing artist yields a title-only key', () {
      expect(matchKey(null, 'Song'), '|song');
      expect(matchKey('', 'Song'), '|song');
    });

    test('Arabic letters survive normalization', () {
      final key = matchKey('فنان', 'أغنية (Remastered)');
      expect(key, contains('أغنية'));
      expect(key, isNot(contains('remaster')));
    });
  });

  group('parseListenDate', () {
    test('day-first, month-first AM/PM, epoch, invalid', () {
      expect(
        parseListenDate('14 Feb 2024, 21:03'),
        DateTime(2024, 2, 14, 21, 3).millisecondsSinceEpoch,
      );
      expect(
        parseListenDate('Feb 14, 2024, 9:03 PM'),
        DateTime(2024, 2, 14, 21, 3).millisecondsSinceEpoch,
      );
      expect(parseListenDate('1707942180'), 1707942180 * 1000);
      expect(parseListenDate('not a date'), isNull);
      expect(parseListenDate('31 Feb 2024, 21:03'), isNull);
      expect(parseListenDate(''), isNull);
    });
  });

  group('detectImport routing', () {
    test('sniffs each format from content', () {
      expect(
        detectImport(bytesOf(spotifyHistoryJson)),
        ImportKind.spotifyHistory,
      );
      expect(detectImport(bytesOf(spotifyLikedJson)), ImportKind.spotifyLiked);
      expect(detectImport(bytesOf(listenBrainzJson)), ImportKind.listenBrainz);
      expect(
        detectImport(bytesOf(listenBrainzPlaylistJson)),
        ImportKind.listenBrainzPlaylist,
      );
      expect(
        detectImport(bytesOf(youtubeHistoryJson)),
        ImportKind.youtubeHistory,
      );
      expect(
        detectImport(bytesOf(youtubeHistoryHtml)),
        ImportKind.youtubeHistory,
      );
      expect(detectImport(bytesOf(lastFmHeaderless)), ImportKind.lastFm);
      expect(detectImport(bytesOf(lastFmHeaded)), ImportKind.lastFm);
      expect(detectImport(bytesOf(appleCsv)), ImportKind.appleMusic);
      expect(detectImport(bytesOf('hello world')), ImportKind.unknown);
      expect(detectImport(bytesOf('')), ImportKind.unknown);
    });

    test('parseImport dispatches end-to-end (liked songs)', () {
      final plan = parseImport(bytesOf(spotifyLikedJson));
      expect(plan.source, ImportKind.spotifyLiked);
      expect(plan.likedKeys, hasLength(2));
    });
  });

  group('malformed input never throws', () {
    test('garbage in every parser yields an empty plan', () {
      for (final junk in ['', 'not json {{{', '[1,2,{"x":1}]', '{"a": 1}']) {
        expect(parseSpotifyHistory(junk).listens, isEmpty);
        expect(parseSpotifyLiked(junk).likedKeys, isEmpty);
        expect(parseListenBrainz(junk).listens, isEmpty);
        expect(parseListenBrainzPlaylist(junk).playlists, isEmpty);
        expect(parseYoutubeJson(junk).listens, isEmpty);
        expect(parseYoutubeHtml(junk).listens, isEmpty);
        expect(parseLastFm(junk).listens, isEmpty);
        expect(parseAppleMusic(junk).listens, isEmpty);
        expect(parseImport(bytesOf(junk)).isEmpty, isTrue);
      }
    });

    test('wrong-typed fields are skipped, not crashed on', () {
      final plan = parseSpotifyHistory(
        '[{"ts": 42, "master_metadata_track_name": 7, "ms_played": "x"},'
        ' {"master_metadata_track_name": "Ok", "ms_played": "bad",'
        '  "duration_ms": "bad"}, 42, null]',
      );
      expect(plan.listens, hasLength(1));
      expect(plan.listens.single.title, 'Ok');
      expect(plan.listens.single.playedSec, isNull);
      expect(plan.listens.single.durationSec, isNull);
    });
  });
}
