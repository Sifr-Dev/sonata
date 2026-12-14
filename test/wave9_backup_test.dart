// Wave 9 (SNBK v1 backup): pure bytes-in/out round-trips and corruption
// handling for lib/data/backup.dart. No Flutter widgets, DB, or files.

import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonata/data/backup.dart';

Map<String, Object?> _sampleSections() => <String, Object?>{
  'playlists': playlistsSection(<({String name, List<String> trackIds})>[
    (name: 'Fav', trackIds: <String>['t1', 't2']),
    (name: '♥', trackIds: <String>[]),
  ]),
  'listens': listensSection(<String, ({int count, int seconds, int lastMs})>{
    't1': (count: 3, seconds: 90, lastMs: 1700000000000),
    't2': (count: 1, seconds: 12, lastMs: 1700000001000),
  }),
  'settings': settingsSection(<String, Object?>{
    'theme': 'dark',
    'volume': 7,
    'shuffle': true,
  }),
  'lyrics': lyricsSection(<String, String>{'t1': 'la la la'}),
  'note': 'plain string section',
};

Uint8List _tampered(Uint8List bytes, int offset) {
  final copy = Uint8List.fromList(bytes);
  copy[offset] ^= 0xFF;
  return copy;
}

/// Re-zips a plain backup after replacing whole ZIP entries by name.
Uint8List _rezipPlain(
  Uint8List backup,
  Map<String, Uint8List> replacementsByEntry,
) {
  final archive = ZipDecoder().decodeBytes(
    Uint8List.sublistView(backup, 6),
    throwOnError: true,
  );
  final out = Archive();
  for (final file in archive) {
    final replacement = replacementsByEntry[file.name];
    out.add(ArchiveFile.bytes(file.name, replacement ?? file.content));
  }
  final zip = ZipEncoder().encodeBytes(out);
  return Uint8List.fromList(<int>[...backup.sublist(0, 6), ...zip]);
}

Archive _plainZip(Uint8List backup) => ZipDecoder().decodeBytes(
  Uint8List.sublistView(backup, 6),
  throwOnError: true,
);

void main() {
  group('plain backups', () {
    test(
      'round-trip preserves sections, counts, and manifest fields',
      () async {
        final sections = _sampleSections();
        final bytes = await createBackup(
          sectionsData: sections,
          createdAtMs: 1700000000000,
        );
        expect(bytes.sublist(0, 4), utf8.encode('SNBK'));
        expect(bytes[4], 1); // version
        expect(bytes[5], 0); // flags: plain

        final plan = await planRestore(bytes);
        expect(plan.version, 1);
        expect(plan.createdAtMs, 1700000000000);
        expect(plan.encrypted, isFalse);
        expect(plan.isEncrypted, isFalse);
        expect(plan.sections, sections);
        expect(plan.availableSections, sections.keys.toSet());
        expect(plan.counts, <String, int>{
          'playlists': 2,
          'listens': 2,
          'settings': 3,
          'lyrics': 1,
          'note': 1,
        });
        expect(plan.manifestSections.keys, containsAll(sections.keys));
      },
    );

    test('ZIP layout: manifest first, sections sorted, hashes match', () async {
      final bytes = await createBackup(
        sectionsData: <String, Object?>{
          'zeta': <String, Object?>{'a': 1},
          'alpha': <int>[1, 2, 3],
        },
        createdAtMs: 42,
      );
      final archive = _plainZip(bytes);
      expect(archive.files.map((f) => f.name), <String>[
        'manifest.json',
        'alpha.json',
        'zeta.json',
      ]);

      final manifest =
          jsonDecode(utf8.decode(archive[0].content)) as Map<String, dynamic>;
      expect(manifest['magic'], 'SONATA-BACKUP');
      expect(manifest['version'], 1);
      expect(manifest['createdAtMs'], 42);
      expect(manifest['encrypted'], isFalse);
      final sections = manifest['sections'] as Map<String, dynamic>;
      for (final name in <String>['alpha', 'zeta']) {
        final meta = sections[name] as Map<String, dynamic>;
        final fileBytes = archive.find('$name.json')!.content;
        expect(meta['sha256'], sha256.convert(fileBytes).toString());
        expect(meta['size'], fileBytes.length);
      }
      expect((sections['alpha'] as Map)['count'], 3);
      expect((sections['zeta'] as Map)['count'], 1);
    });

    test(
      'empty password means plain; password ignored for plain restore',
      () async {
        final bytes = await createBackup(
          sectionsData: _sampleSections(),
          password: '',
        );
        expect(bytes[5] & kBackupFlagEncrypted, 0);
        final plan = await planRestore(bytes, password: 'ignored');
        expect(plan.encrypted, isFalse);
        expect(plan.sections.keys.toSet(), _sampleSections().keys.toSet());
      },
    );

    test('empty backup (no sections) round-trips', () async {
      final bytes = await createBackup(sectionsData: <String, Object?>{});
      final plan = await planRestore(bytes);
      expect(plan.sections, isEmpty);
      expect(plan.availableSections, isEmpty);
    });
  });

  group('encrypted backups', () {
    test('round-trip with correct password', () async {
      final sections = _sampleSections();
      final bytes = await createBackup(
        sectionsData: sections,
        password: 'correct horse battery staple',
        createdAtMs: 99,
      );
      expect(bytes[4], 1);
      expect(bytes[5], kBackupFlagEncrypted);

      // Encrypted backups randomize salt/IV: two runs differ.
      final again = await createBackup(
        sectionsData: sections,
        password: 'correct horse battery staple',
        createdAtMs: 99,
      );
      expect(again, isNot(bytes));

      final plan = await planRestore(
        bytes,
        password: 'correct horse battery staple',
      );
      expect(plan.encrypted, isTrue);
      expect(plan.createdAtMs, 99);
      expect(plan.sections, sections);
    });

    test('wrong password is a FormatException', () async {
      final bytes = await createBackup(
        sectionsData: _sampleSections(),
        password: 'right',
      );
      await expectLater(
        planRestore(bytes, password: 'wrong'),
        throwsFormatException,
      );
    });

    test(
      'missing/empty password for encrypted backup is FormatException',
      () async {
        final bytes = await createBackup(
          sectionsData: _sampleSections(),
          password: 'secret',
        );
        await expectLater(planRestore(bytes), throwsFormatException);
        await expectLater(
          planRestore(bytes, password: ''),
          throwsFormatException,
        );
      },
    );

    test('tampered ciphertext and tampered tag are FormatExceptions', () async {
      final bytes = await createBackup(
        sectionsData: _sampleSections(),
        password: 'secret',
      );
      final cipherStart = 6 + kBackupSaltLength + kBackupIvLength;
      await expectLater(
        planRestore(_tampered(bytes, cipherStart), password: 'secret'),
        throwsFormatException,
      );
      await expectLater(
        planRestore(_tampered(bytes, bytes.length - 1), password: 'secret'),
        throwsFormatException,
      );
      // Tampered salt derives a wrong key: also authentication failure.
      await expectLater(
        planRestore(_tampered(bytes, 6), password: 'secret'),
        throwsFormatException,
      );
    });
  });

  group('corruption and truncation', () {
    test('bad magic, bad version, unknown flag bits', () async {
      final bytes = await createBackup(sectionsData: _sampleSections());

      final badMagic = Uint8List.fromList(bytes);
      badMagic[0] = 0x58; // 'X'
      await expectLater(planRestore(badMagic), throwsFormatException);

      final badVersion = Uint8List.fromList(bytes);
      badVersion[4] = 2;
      await expectLater(planRestore(badVersion), throwsFormatException);

      for (final flags in <int>[0x02, 0x03, 0x80]) {
        final badFlags = Uint8List.fromList(bytes);
        badFlags[5] = flags;
        await expectLater(planRestore(badFlags), throwsFormatException);
      }
    });

    test('truncated inputs are FormatExceptions', () async {
      final plain = await createBackup(sectionsData: _sampleSections());
      for (final length in <int>[0, 3, 5, 6, 20, plain.length - 5]) {
        await expectLater(
          planRestore(plain.sublist(0, length)),
          throwsFormatException,
        );
      }

      final encrypted = await createBackup(
        sectionsData: _sampleSections(),
        password: 'secret',
      );
      // Inside the salt/IV/tag region, and inside the ciphertext.
      for (final length in <int>[10, 33, 40, encrypted.length - 4]) {
        await expectLater(
          planRestore(encrypted.sublist(0, length), password: 'secret'),
          throwsFormatException,
        );
      }
    });

    test('tampered plain section bytes fail the SHA-256 check', () async {
      final bytes = await createBackup(
        sectionsData: <String, Object?>{
          'alpha': <String, Object?>{'word': 'alpha'},
        },
      );
      final alphaFile = _plainZip(bytes).find('alpha.json')!.content;
      final tampered = Uint8List.fromList(alphaFile);
      // 'alpha' -> 'alphX': same length, still valid JSON, wrong digest.
      final at = tampered.indexOf(0x61); // first 'a' of the value
      tampered[at + 4] = 0x58; // 'X'
      final forged = _rezipPlain(bytes, <String, Uint8List>{
        'alpha.json': tampered,
      });
      await expectLater(planRestore(forged), throwsFormatException);
    });

    test('tampered manifest count fails verification', () async {
      final bytes = await createBackup(
        sectionsData: <String, Object?>{
          'alpha': <int>[1, 2, 3],
        },
      );
      final archive = _plainZip(bytes);
      final manifest =
          jsonDecode(utf8.decode(archive[0].content)) as Map<String, dynamic>;
      (manifest['sections'] as Map<String, dynamic>)['alpha']['count'] = 99;
      final forged = _rezipPlain(bytes, <String, Uint8List>{
        'manifest.json': utf8.encode(jsonEncode(manifest)),
      });
      await expectLater(planRestore(forged), throwsFormatException);
    });
  });

  group('selective restore', () {
    test('only selected sections are returned and verified', () async {
      final sections = <String, Object?>{
        'good': <String, Object?>{'word': 'alpha'},
        'bad': <String, Object?>{'word': 'bravo'},
      };
      final bytes = await createBackup(sectionsData: sections);
      final badFile = _plainZip(bytes).find('bad.json')!.content;
      final tampered = Uint8List.fromList(badFile);
      // Flip the last letter of "bravo" so the digest no longer matches.
      tampered[tampered.indexOf(0x6F, 10)] = 0x58; // first 'o' -> 'X'
      final forged = _rezipPlain(bytes, <String, Uint8List>{
        'bad.json': tampered,
      });

      // Selecting only the good section succeeds despite the bad one.
      final plan = await planRestore(forged, sections: <String>{'good'});
      expect(plan.sections, <String, Object?>{
        'good': <String, Object?>{'word': 'alpha'},
      });
      expect(plan.counts, <String, int>{'good': 1});
      expect(plan.availableSections, <String>{'good', 'bad'});
      expect(plan.manifestSections.keys, <String>{'good', 'bad'});

      // Selecting everything (or just the bad section) fails.
      await expectLater(planRestore(forged), throwsFormatException);
      await expectLater(
        planRestore(forged, sections: <String>{'bad'}),
        throwsFormatException,
      );
    });

    test('requesting an absent section is a FormatException', () async {
      final bytes = await createBackup(sectionsData: _sampleSections());
      await expectLater(
        planRestore(bytes, sections: <String>{'nope'}),
        throwsFormatException,
      );
    });

    test('empty selection returns a plan with no sections', () async {
      final bytes = await createBackup(sectionsData: _sampleSections());
      final plan = await planRestore(bytes, sections: <String>{});
      expect(plan.sections, isEmpty);
      expect(plan.counts, isEmpty);
      expect(plan.availableSections, _sampleSections().keys.toSet());
    });
  });

  group('validation and guards', () {
    test('invalid section names are ArgumentErrors on create', () async {
      for (final name in <String>[
        '',
        'manifest',
        'a/b',
        r'a\b',
        '../x',
        '.',
        '..',
      ]) {
        await expectLater(
          createBackup(sectionsData: <String, Object?>{name: <int>[]}),
          throwsArgumentError,
        );
      }
    });

    test(
      'invalid requested section names are ArgumentErrors on restore',
      () async {
        final bytes = await createBackup(sectionsData: _sampleSections());
        await expectLater(
          planRestore(bytes, sections: <String>{''}),
          throwsArgumentError,
        );
        await expectLater(
          planRestore(bytes, sections: <String>{'a/b'}),
          throwsArgumentError,
        );
      },
    );

    test('zip-bomb guard honors maxUncompressedBytes', () async {
      final bytes = await createBackup(
        sectionsData: <String, Object?>{
          'big': <String>[for (var i = 0; i < 200; i++) 'x' * 64],
        },
      );
      expect(kBackupMaxUncompressedBytes, 64 * 1024 * 1024);
      // A generous cap restores fine; a tiny cap rejects the same backup.
      final plan = await planRestore(
        bytes,
        maxUncompressedBytes: kBackupMaxUncompressedBytes,
      );
      expect(plan.counts['big'], 200);
      await expectLater(
        planRestore(bytes, maxUncompressedBytes: 16),
        throwsFormatException,
      );
      await expectLater(
        planRestore(bytes, maxUncompressedBytes: 0),
        throwsArgumentError,
      );
    });
  });

  group('section builders and counts', () {
    test('playlistsSection shape', () {
      final payload = playlistsSection(<({String name, List<String> trackIds})>[
        (name: 'Fav', trackIds: <String>['t1', 't2']),
        (name: '♥', trackIds: <String>[]),
      ]);
      expect(payload, <String, Object?>{
        'Fav': <String, Object?>{
          'trackIds': <String>['t1', 't2'],
        },
        '♥': <String, Object?>{'trackIds': <String>[]},
      });
      expect(backupSectionCount(payload), 2);
    });

    test('listensSection shape', () {
      final payload = listensSection(
        <String, ({int count, int seconds, int lastMs})>{
          't1': (count: 3, seconds: 90, lastMs: 1234),
        },
      );
      expect(payload, <String, Object?>{
        't1': <String, Object?>{'count': 3, 'seconds': 90, 'lastMs': 1234},
      });
      expect(backupSectionCount(payload), 1);
    });

    test('settingsSection and lyricsSection copy their inputs', () {
      expect(settingsSection(<String, Object?>{'a': 1}), <String, Object?>{
        'a': 1,
      });
      expect(lyricsSection(<String, String>{'t1': 'words'}), <String, Object?>{
        't1': 'words',
      });
    });

    test('count rule for scalars and raw-string sections', () {
      expect(backupSectionCount(<int>[1, 2, 3]), 3);
      expect(backupSectionCount(<String, int>{'a': 1}), 1);
      expect(backupSectionCount('[1,2,3,4]'), 4);
      expect(backupSectionCount('{"a":1,"b":2}'), 2);
      expect(backupSectionCount('not json'), 1);
      expect(backupSectionCount('"scalar"'), 1);
      expect(backupSectionCount(42), 1);
      expect(backupSectionCount(null), 1);
    });

    test('raw-string section with JSON-list content keeps its count', () async {
      final bytes = await createBackup(
        sectionsData: <String, Object?>{'raw': '[10,20,30]'},
      );
      final plan = await planRestore(bytes);
      // The payload is stored as a JSON string; the decoded value is the
      // original string, and the count came from its decoded list length.
      expect(plan.sections['raw'], '[10,20,30]');
      expect(plan.counts['raw'], 3);
    });
  });
}
