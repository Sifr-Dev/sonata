import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonata/data/musicbrainz.dart';
import 'package:sonata/domain/track.dart';

/// Capture adapter in the sonata_test FakeAdapter pattern: records every
/// request and serves a canned MusicBrainz payload.
class FakeAdapter implements HttpClientAdapter {
  FakeAdapter(this.payload, {this.onFetch});
  final Object payload;
  final void Function()? onFetch;
  final List<RequestOptions> requests = [];

  RequestOptions? get lastRequest => requests.isEmpty ? null : requests.last;
  Uri? get lastUri => lastRequest?.uri;

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    onFetch?.call();
    return ResponseBody.fromString(
      jsonEncode(payload),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }
}

Map<String, dynamic> mbFixture() => <String, dynamic>{
  'recordings': <dynamic>[
    <String, dynamic>{
      'id': 'rec-1',
      'title': 'Song One',
      'score': 98,
      'first-release-date': '2001-05-06',
      'artist-credit': <dynamic>[
        <String, dynamic>{
          'name': 'Alice',
          'joinphrase': ' & ',
          'artist': <String, dynamic>{'id': 'art-1', 'name': 'Alice'},
        },
        <String, dynamic>{
          'name': 'Bob',
          'artist': <String, dynamic>{'id': 'art-2', 'name': 'Bob'},
        },
      ],
      'releases': <dynamic>[
        <String, dynamic>{
          'id': 'rel-1',
          'title': 'Album One',
          'date': '2001',
          'media': <dynamic>[
            <String, dynamic>{
              'tracks': <dynamic>[
                <String, dynamic>{
                  'position': 1,
                  'number': '1',
                  'recording': <String, dynamic>{'id': 'other-rec'},
                },
                <String, dynamic>{
                  'position': 2,
                  'number': '2',
                  'recording': <String, dynamic>{'id': 'rec-1'},
                },
              ],
            },
          ],
        },
      ],
    },
    <String, dynamic>{
      'id': 'rec-2',
      'title': 'Second Song',
      'score': 87,
      'artist-credit': <dynamic>[
        <String, dynamic>{
          'name': 'Carol',
          'joinphrase': ', ',
          'artist': <String, dynamic>{'id': 'art-3', 'name': 'Carol'},
        },
        <String, dynamic>{
          'name': 'Dave',
          'joinphrase': '',
          'artist': <String, dynamic>{'id': 'art-4', 'name': 'Dave'},
        },
      ],
      'releases': <dynamic>[
        <String, dynamic>{
          'id': 'rel-2',
          'title': 'Album Two',
          'date': '1999-03-01',
          'media': <dynamic>[
            <String, dynamic>{
              'tracks': <dynamic>[
                <String, dynamic>{
                  'position': 1,
                  'number': '1',
                  'recording': <String, dynamic>{'id': 'someone-else'},
                },
              ],
            },
            <String, dynamic>{
              'tracks': <dynamic>[
                <String, dynamic>{
                  'position': 3,
                  'number': '3',
                  'recording': <String, dynamic>{'id': 'rec-2'},
                },
              ],
            },
          ],
        },
      ],
    },
    <String, dynamic>{'id': 'rec-3', 'title': 'Bare Song'},
    <String, dynamic>{'title': 'No id, skipped'},
  ],
};

Track track({
  String title = '',
  String artist = '',
  String album = '',
  int year = 0,
  int number = 0,
  int disc = 0,
}) => Track(
  'content://media/1',
  title,
  artist,
  album: album,
  year: year,
  number: number,
  disc: disc,
  composer: 'Composer',
  bpm: 120,
  path: '/music/song.mp3',
  file: 'song.mp3',
  bitrate: 320,
);

void main() {
  group('parseMbRecordings', () {
    test('parses credits, joinphrases, releases, media and year', () {
      final parsed = parseMbRecordings(mbFixture());
      // The id-less entry is skipped.
      expect(parsed, hasLength(3));

      final first = parsed[0];
      expect(first.mbid, 'rec-1');
      expect(first.title, 'Song One');
      expect(first.artists, ['Alice', 'Bob']);
      expect(first.artistCreditJoined, 'Alice & Bob');
      expect(first.artistDisplay, 'Alice & Bob');
      expect(first.artistMbidsJoined, 'art-1,art-2');
      expect(first.album, 'Album One');
      expect(first.albumMbid, 'rel-1');
      expect(first.year, 2001);
      expect(first.trackNumber, 2);
      expect(first.discNumber, 1);
      expect(first.score, 98.0);

      final second = parsed[1];
      expect(second.artistDisplay, 'Carol, Dave');
      expect(second.album, 'Album Two');
      expect(second.year, 1999); // from the release date fallback
      expect(second.trackNumber, 3);
      expect(second.discNumber, 2); // second media entry
      expect(second.score, 87.0);

      final bare = parsed[2];
      expect(bare.artists, isEmpty);
      expect(bare.artistDisplay, '');
      expect(bare.album, isNull);
      expect(bare.albumMbid, isNull);
      expect(bare.artistMbidsJoined, isNull);
      expect(bare.year, isNull);
      expect(bare.trackNumber, isNull);
      expect(bare.discNumber, isNull);
      expect(bare.score, 0.0);
    });

    test('missing or malformed recordings list parses to empty', () {
      expect(parseMbRecordings({}), isEmpty);
      expect(parseMbRecordings({'recordings': 'nope'}), isEmpty);
      expect(parseMbRecordings({'recordings': []}), isEmpty);
    });
  });

  group('query construction', () {
    test('Lucene-escapes quotes and backslashes in both terms', () {
      expect(
        buildMbRecordingQuery(
          title: r'A "quoted" \beat',
          artist: r'The "Band" \ Co',
        ),
        r'recording:"A \"quoted\" \\beat" AND artist:"The \"Band\" \\ Co"',
      );
    });

    test('omits missing and placeholder terms', () {
      expect(
        buildMbRecordingQuery(title: 'Real Title', artist: 'Unknown artist'),
        'recording:"Real Title"',
      );
      expect(
        buildMbRecordingQuery(title: 'Unknown title', artist: 'Real Artist'),
        'artist:"Real Artist"',
      );
      expect(buildMbRecordingQuery(title: '  ', artist: 'Unknown'), '');
      expect(buildMbRecordingQuery(title: 'Unknown'), '');
    });

    test('search sends escaped query, paging params and User-Agent', () async {
      final adapter = FakeAdapter(mbFixture());
      final client = MusicBrainz(
        Dio()..httpClientAdapter = adapter,
        minInterval: Duration.zero,
      );
      final results = await client.searchRecording(
        title: r'A "quoted" \beat',
        artist: 'The Band',
        limit: 3,
      );
      expect(results, hasLength(3));
      expect(results.first.title, 'Song One');

      final uri = adapter.lastUri!;
      expect(uri.scheme, 'https');
      expect(uri.host, 'musicbrainz.org');
      expect(uri.path, '/ws/2/recording/');
      expect(
        uri.queryParameters['query'],
        r'recording:"A \"quoted\" \\beat" AND artist:"The Band"',
      );
      expect(uri.queryParameters['fmt'], 'json');
      expect(uri.queryParameters['inc'], 'artists+releases');
      expect(uri.queryParameters['limit'], '3');
      expect(
        adapter.lastRequest!.headers['User-Agent'],
        'Sonata/0.9.4 (https://github.com/Sifr-Dev/sonata)',
      );
      expect(mbUserAgent, adapter.lastRequest!.headers['User-Agent']);
    });

    test('no usable term means no request at all', () async {
      final adapter = FakeAdapter(mbFixture());
      final client = MusicBrainz(
        Dio()..httpClientAdapter = adapter,
        minInterval: Duration.zero,
      );
      expect(
        await client.searchRecording(title: '', artist: 'Unknown artist'),
        isEmpty,
      );
      expect(adapter.requests, isEmpty);
    });
  });

  group('rate limiting', () {
    test('default interval is the 1100ms MusicBrainz policy spacing', () {
      expect(mbDefaultMinInterval, const Duration(milliseconds: 1100));
      final client = MusicBrainz(Dio());
      expect(client.minInterval, mbDefaultMinInterval);
    });

    test(
      'first call is immediate, later calls wait out the interval',
      () async {
        var now = DateTime(2026, 1, 1, 12);
        final delays = <Duration>[];
        final callTimes = <DateTime>[];
        final adapter = FakeAdapter(
          mbFixture(),
          onFetch: () => callTimes.add(now),
        );
        final client = MusicBrainz(
          Dio()..httpClientAdapter = adapter,
          clock: () => now,
          delay: (d) async {
            delays.add(d);
            now = now.add(d);
          },
        );

        await client.searchRecording(title: 'Song One');
        expect(delays, isEmpty); // first call: no wait

        now = now.add(const Duration(milliseconds: 100));
        await client.searchRecording(title: 'Song One');
        expect(delays, [const Duration(milliseconds: 1000)]);

        await client.searchRecording(title: 'Song One');
        expect(delays, [
          const Duration(milliseconds: 1000),
          const Duration(milliseconds: 1100),
        ]);

        // Request starts are at least the default interval apart.
        expect(
          callTimes[1].difference(callTimes[0]),
          greaterThanOrEqualTo(const Duration(seconds: 1)),
        );
        expect(
          callTimes[2].difference(callTimes[1]),
          greaterThanOrEqualTo(const Duration(seconds: 1)),
        );
      },
    );
  });

  group('applyMbFillMissing', () {
    const full = MbRecording(
      mbid: 'rec-1',
      title: 'Real Title',
      artists: ['Alice', 'Bob'],
      artistCreditJoined: 'Alice & Bob',
      album: 'Real Album',
      year: 2001,
      trackNumber: 2,
      discNumber: 1,
      score: 98,
    );

    test('fills every missing/zero field and keeps enrichment', () {
      final result = applyMbFillMissing(track(), full);
      expect(result.title, 'Real Title');
      expect(result.artist, 'Alice & Bob');
      expect(result.album, 'Real Album');
      expect(result.year, 2001);
      expect(result.number, 2);
      expect(result.disc, 1);
      // Untouched fields survive the copyWith.
      expect(result.composer, 'Composer');
      expect(result.bpm, 120);
      expect(result.path, '/music/song.mp3');
      expect(result.bitrate, 320);
    });

    test('never overwrites non-empty user values', () {
      final original = track(
        title: 'My Title',
        artist: 'My Artist',
        album: 'My Album',
        year: 1977,
        number: 9,
        disc: 3,
      );
      expect(applyMbFillMissing(original, full), original);
    });

    test('treats placeholder titles/artists/albums as missing', () {
      final result = applyMbFillMissing(
        track(
          title: 'Unknown title',
          artist: 'Unknown artist',
          album: 'Unknown',
        ),
        full,
      );
      expect(result.title, 'Real Title');
      expect(result.artist, 'Alice & Bob');
      expect(result.album, 'Real Album');

      final bare = applyMbFillMissing(
        track(title: 'Unknown', artist: '  ', album: ''),
        full,
      );
      expect(bare.title, 'Real Title');
      expect(bare.artist, 'Alice & Bob');
      expect(bare.album, 'Real Album');
    });

    test('fills partially: present fields win, zero fields fill', () {
      final result = applyMbFillMissing(
        track(title: 'Keep Me', album: 'Keep Album', number: 7),
        full,
      );
      expect(result.title, 'Keep Me');
      expect(result.album, 'Keep Album');
      expect(result.number, 7);
      expect(result.artist, 'Alice & Bob');
      expect(result.year, 2001);
      expect(result.disc, 1);
    });

    test('null candidate fields never blank or zero a track', () {
      const bare = MbRecording(mbid: 'rec-x', title: 'Only Title');
      final result = applyMbFillMissing(track(year: 0, number: 0), bare);
      expect(result.title, 'Only Title');
      expect(result.artist, '');
      expect(result.album, '');
      expect(result.year, 0);
      expect(result.number, 0);
      expect(result.disc, 0);
    });

    test('artist falls back to joining the credit names', () {
      const multi = MbRecording(
        mbid: 'rec-y',
        title: 'T',
        artists: ['Alice', 'Bob'],
      );
      expect(applyMbFillMissing(track(), multi).artist, 'Alice, Bob');
    });
  });
}
