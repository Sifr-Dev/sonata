// Wave 9 TV: pure helpers for the TV grid (columns by width, album
// grouping, progress label/fraction). No widgets, no platform
// channels — importing tv_main.dart must not touch the platform.
import 'package:flutter_test/flutter_test.dart';
import 'package:sonata/domain/track.dart';
import 'package:sonata/tv_main.dart';

Track _track({
  required String id,
  String title = '',
  String artist = '',
  String album = '',
  String albumArtist = '',
  int number = 0,
  int disc = 0,
}) => Track(
  id: id,
  title: title,
  artist: artist,
  album: album,
  albumArtist: albumArtist,
  number: number,
  disc: disc,
);

void main() {
  group('tvGridColumnsForWidth', () {
    test('width bands', () {
      expect(tvGridColumnsForWidth(320), 2);
      expect(tvGridColumnsForWidth(719), 2);
      expect(tvGridColumnsForWidth(720), 3);
      expect(tvGridColumnsForWidth(1099), 3);
      expect(tvGridColumnsForWidth(1100), 4);
      expect(tvGridColumnsForWidth(1599), 4);
      expect(tvGridColumnsForWidth(1600), 5);
      expect(tvGridColumnsForWidth(3840), 5);
    });

    test('degenerate widths fall back to 3', () {
      expect(tvGridColumnsForWidth(0), 3);
      expect(tvGridColumnsForWidth(-100), 3);
      expect(tvGridColumnsForWidth(double.nan), 3);
      expect(tvGridColumnsForWidth(double.infinity), 3);
    });
  });

  group('groupTracksByAlbumForTv', () {
    test(
      'groups by album (case/space-insensitive), first-appearance order',
      () {
        final albums = groupTracksByAlbumForTv([
          _track(id: '1', album: 'Blue', artist: 'Joni', title: 'A'),
          _track(id: '2', album: 'Red', artist: 'Someone', title: 'B'),
          _track(id: '3', album: ' blue ', artist: 'Joni', title: 'C'),
        ]);
        expect(albums, hasLength(2));
        expect(albums[0].name, 'Blue');
        expect(albums[0].artist, 'Joni');
        expect(albums[0].tracks.map((t) => t.id), ['1', '3']);
        expect(albums[1].name, 'Red');
      },
    );

    test('sorts within an album by disc, number, then title', () {
      final albums = groupTracksByAlbumForTv([
        _track(id: 'd2n1', album: 'X', disc: 2, number: 1, title: 'Last disc'),
        _track(id: 'd1n2', album: 'X', disc: 1, number: 2, title: 'B'),
        _track(id: 'd1n1', album: 'X', disc: 1, number: 1, title: 'A'),
        _track(id: 'noNum', album: 'X', title: 'Zulu'),
        _track(id: 'd0n1b', album: 'X', number: 1, title: 'b-side'),
      ]);
      expect(albums.single.tracks.map((t) => t.id), [
        'd1n1',
        'd0n1b',
        'd1n2',
        'noNum',
        'd2n1',
      ]);
      expect(albums.single.coverTrack.id, 'd1n1');
    });

    test('album-less tracks group by artist, then unknown', () {
      final albums = groupTracksByAlbumForTv([
        _track(id: '1', artist: 'Solo', title: 'One'),
        _track(id: '2', artist: 'solo', title: 'Two'),
        _track(id: '3', title: 'Mystery'),
        _track(id: '4', artist: 'Other', title: 'Three'),
      ]);
      expect(albums, hasLength(3));
      expect(albums[0].name, 'Unknown album');
      expect(albums[0].artist, 'Solo');
      expect(albums[0].tracks.map((t) => t.id), ['1', '2']);
      expect(albums[1].artist, 'Unknown artist');
      expect(albums[2].artist, 'Other');
      // An artist-named group must not collide with an album of that name.
      final mixed = groupTracksByAlbumForTv([
        _track(id: '1', artist: 'X', title: 'No album'),
        _track(id: '2', album: 'X', artist: 'Y', title: 'Album X'),
      ]);
      expect(mixed, hasLength(2));
    });

    test('prefers albumArtist for display; empty input yields no albums', () {
      final albums = groupTracksByAlbumForTv([
        _track(
          id: '1',
          album: 'A',
          artist: 'Feat',
          albumArtist: '',
          title: 'T1',
        ),
        _track(
          id: '2',
          album: 'A',
          artist: 'Someone',
          albumArtist: 'The Band',
          title: 'T2',
        ),
      ]);
      expect(albums.single.artist, 'The Band');
      expect(groupTracksByAlbumForTv(const []), isEmpty);
    });
  });

  group('tvProgressFraction / tvProgressLabel', () {
    test('fraction clamps to 0..1 and is 0 for unknown totals', () {
      expect(
        tvProgressFraction(
          const Duration(seconds: 30),
          const Duration(seconds: 60),
        ),
        0.5,
      );
      expect(
        tvProgressFraction(
          const Duration(seconds: 90),
          const Duration(seconds: 60),
        ),
        1.0,
      );
      expect(
        tvProgressFraction(
          const Duration(seconds: -5),
          const Duration(seconds: 60),
        ),
        0.0,
      );
      expect(tvProgressFraction(const Duration(seconds: 30), null), 0.0);
      expect(
        tvProgressFraction(const Duration(seconds: 30), Duration.zero),
        0.0,
      );
    });

    test('label formats mm:ss / h:mm:ss and --:-- for unknown totals', () {
      expect(
        tvProgressLabel(
          const Duration(seconds: 83),
          const Duration(seconds: 225),
        ),
        '01:23 / 03:45',
      );
      expect(
        tvProgressLabel(Duration.zero, const Duration(seconds: 65)),
        '00:00 / 01:05',
      );
      expect(
        tvProgressLabel(
          const Duration(hours: 1, minutes: 2, seconds: 3),
          const Duration(hours: 2),
        ),
        '1:02:03 / 2:00:00',
      );
      expect(
        tvProgressLabel(const Duration(seconds: 10), null),
        '00:10 / --:--',
      );
      expect(
        tvProgressLabel(const Duration(seconds: -10), Duration.zero),
        '00:00 / --:--',
      );
    });
  });
}
