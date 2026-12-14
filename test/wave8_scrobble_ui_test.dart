import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sonata/data/scrobble.dart';
import 'package:sonata/ui/settings.dart'
    show
        listenBrainzTokenValid,
        pendingScrobblesText,
        validateListenBrainzToken;
import 'package:sonata/ui/settings_search.dart';

/// Minimal fake adapter for the ListenBrainz validate-token call, in the
/// style of `RecordingAdapter` in wave5_scrobble_test.
class ValidateAdapter implements HttpClientAdapter {
  int statusCode = 200;
  Object payload = <String, dynamic>{'valid': true, 'user_name': 'someone'};
  int calls = 0;
  Uri? lastUri;
  RequestOptions? lastOptions;

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    calls++;
    lastOptions = options;
    lastUri = options.uri;
    if (requestStream != null) {
      await for (final _ in requestStream) {}
    }
    return ResponseBody.fromString(
      jsonEncode(payload),
      statusCode,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }
}

SettingsEntry entry(String id) => settingsEntries.firstWhere((e) => e.id == id);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late SharedPreferences prefs;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    await prefs.clear();
  });

  group('integrations registry', () {
    test('section exists with EN/AR titles and ordered after backup', () {
      final section = settingsSection(SettingsSections.idIntegrations);
      expect(section.id, 'integrations');
      expect(section.titleEn, 'Integrations');
      expect(section.titleAr, 'التكاملات');
      expect(settingsSectionTitle('integrations', false), 'Integrations');
      expect(settingsSectionTitle('integrations', true), 'التكاملات');
      final ids = SettingsSections.all.map((s) => s.id).toList();
      expect(ids, contains('integrations'));
      expect(
        ids.indexOf('integrations'),
        ids.indexOf('backup') + 1,
        reason: 'integrations mounts after backup, before licences',
      );
      expect(ids.last, 'licences');
    });

    test('entries exist, point at integrations, and have EN/AR titles', () {
      const expected = [
        'integrations.listenbrainz',
        'integrations.token',
        'integrations.test',
        'integrations.pending',
        'integrations.subsonic',
      ];
      final entries = [for (final id in expected) entry(id)];
      for (final item in entries) {
        expect(item.section, SettingsSections.idIntegrations, reason: item.id);
        expect(item.titleEn.trim(), isNotEmpty, reason: item.id);
        expect(item.titleAr.trim(), isNotEmpty, reason: item.id);
        expect(item.keywords, isNotEmpty, reason: item.id);
      }
      // Registry-wide invariants the wave-1 suite relies on still hold.
      final ids = settingsEntries.map((e) => e.id).toList();
      expect(ids.toSet().length, ids.length);
    });

    test('fuzzy search finds the integrations rows (EN and AR)', () {
      expect(
        searchSettings(settingsEntries, 'listenbrainz').first.entry.id,
        'integrations.listenbrainz',
      );
      expect(
        searchSettings(settingsEntries, 'listenbrainz token').first.entry.id,
        'integrations.token',
      );
      final scrobbling = searchSettings(
        settingsEntries,
        'scrobbling',
      ).map((h) => h.entry.id);
      expect(scrobbling, contains('integrations.listenbrainz'));
      expect(scrobbling, contains('integrations.subsonic'));

      final arabicToken = searchSettings(settingsEntries, 'رمز ListenBrainz');
      expect(arabicToken.first.entry.id, 'integrations.token');
      expect(arabicToken.first.score, settingsScoreExact);
      expect(arabicToken.first.related, isFalse);

      // Section-only Arabic query: direct titles miss, section heading hits,
      // so every integrations row surfaces as related (trailing) hits.
      final related = searchSettings(settingsEntries, 'التكاملات');
      expect(related, isNotEmpty);
      expect(related.every((h) => h.entry.section == 'integrations'), isTrue);
      expect(related.every((h) => h.related), isTrue);
    });
  });

  group('pendingScrobblesText', () {
    test('formats zero, singular and plural in EN/AR', () {
      expect(pendingScrobblesText(0), (
        '0 listens pending submission',
        '0 استماعاً بانتظار الإرسال',
      ));
      expect(pendingScrobblesText(1), (
        '1 listen pending submission',
        'استماع واحد بانتظار الإرسال',
      ));
      expect(pendingScrobblesText(7), (
        '7 listens pending submission',
        '7 استماعاً بانتظار الإرسال',
      ));
    });

    test('negative counts clamp to zero', () {
      expect(pendingScrobblesText(-3), pendingScrobblesText(0));
    });
  });

  group('Scrobbler flags round-trip (mock prefs + fake token io)', () {
    test('lb/subsonic setters and token reader/writer', () async {
      var storedToken = 'initial-token';
      final scrobbler = Scrobbler(
        prefs: prefs,
        http: Dio(),
        tokenReader: () async => storedToken,
        tokenWriter: (t) async => storedToken = t,
      );

      expect(scrobbler.lbEnabled, isFalse);
      expect(scrobbler.subsonicEnabled, isFalse);

      await scrobbler.setLbEnabled(true);
      await scrobbler.setSubsonicEnabled(true);
      expect(scrobbler.lbEnabled, isTrue);
      expect(scrobbler.subsonicEnabled, isTrue);
      expect(prefs.getBool(Scrobbler.lbEnabledKey), isTrue);
      expect(prefs.getBool(Scrobbler.subsonicEnabledKey), isTrue);
      expect(prefs.getBool('scrobble.lb.enabled'), isTrue);
      expect(prefs.getBool('scrobble.subsonic.enabled'), isTrue);

      await scrobbler.setLbEnabled(false);
      await scrobbler.setSubsonicEnabled(false);
      expect(scrobbler.lbEnabled, isFalse);
      expect(scrobbler.subsonicEnabled, isFalse);
      expect(prefs.getBool(Scrobbler.lbEnabledKey), isFalse);
      expect(prefs.getBool(Scrobbler.subsonicEnabledKey), isFalse);

      expect(await scrobbler.readToken(), 'initial-token');
      await scrobbler.writeToken('fresh-token');
      expect(storedToken, 'fresh-token');
      expect(await scrobbler.readToken(), 'fresh-token');
    });

    test('pending count reads through ScrobbleQueue(prefs).length', () async {
      final queue = ScrobbleQueue(prefs);
      expect(ScrobbleQueue(prefs).length, 0);
      await queue.enqueue(
        const ScrobbleEntry(
          trackId: 'a',
          artist: 'Artist',
          title: 'One',
          listenedAtMs: 1700000000000,
          source: 'device',
        ),
      );
      await queue.enqueue(
        const ScrobbleEntry(
          trackId: 'b',
          artist: 'Artist',
          title: 'Two',
          listenedAtMs: 1700000001000,
          source: 'youtube',
        ),
      );
      expect(ScrobbleQueue(prefs).length, 2);
      expect(scrobbleQueueLengthForUi(prefs), 2);
      expect(
        pendingScrobblesText(ScrobbleQueue(prefs).length).$1,
        '2 listens pending submission',
      );
    });
  });

  group('listenBrainzTokenValid / validateListenBrainzToken', () {
    test('payload flag must be the bool true', () {
      expect(listenBrainzTokenValid({'valid': true}), isTrue);
      expect(listenBrainzTokenValid({'valid': false}), isFalse);
      expect(listenBrainzTokenValid({'valid': 'true'}), isFalse);
      expect(listenBrainzTokenValid(<String, dynamic>{}), isFalse);
      expect(listenBrainzTokenValid(null), isFalse);
      expect(listenBrainzTokenValid('valid'), isFalse);
    });

    test('valid token: GET validate-token with Token header', () async {
      final adapter = ValidateAdapter();
      final dio = Dio()..httpClientAdapter = adapter;
      expect(await validateListenBrainzToken(dio, '  tok123  '), isTrue);
      expect(adapter.calls, 1);
      expect(adapter.lastUri!.host, 'api.listenbrainz.org');
      expect(adapter.lastUri!.path, '/1/validate-token');
      expect(adapter.lastOptions!.headers['Authorization'], 'Token tok123');
    });

    test('invalid flag and 401 body both read as invalid', () async {
      final invalidFlag = ValidateAdapter()
        ..payload = <String, dynamic>{'valid': false, 'code': 200};
      final dio1 = Dio()..httpClientAdapter = invalidFlag;
      expect(await validateListenBrainzToken(dio1, 'tok'), isFalse);

      final unauthorized = ValidateAdapter()
        ..statusCode = 401
        ..payload = <String, dynamic>{'valid': false, 'code': 401};
      final dio2 = Dio()..httpClientAdapter = unauthorized;
      expect(await validateListenBrainzToken(dio2, 'tok'), isFalse);
      expect(unauthorized.calls, 1);
    });

    test('empty token makes no request', () async {
      final adapter = ValidateAdapter();
      final dio = Dio()..httpClientAdapter = adapter;
      expect(await validateListenBrainzToken(dio, '   '), isFalse);
      expect(adapter.calls, 0);
    });
  });
}

/// Mirrors the section's `_refreshPending` read so the test pins the exact
/// API the UI uses: `ScrobbleQueue(prefs).length`.
int scrobbleQueueLengthForUi(SharedPreferences prefs) =>
    ScrobbleQueue(prefs).length;
