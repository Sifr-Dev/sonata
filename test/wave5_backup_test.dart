import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sonata/data/backup.dart';

Map<String, Object?> fakeSections() => <String, Object?>{
  'playlists': <Object?>[
    <String, Object?>{
      'name': '♥',
      'trackIds': <String>['device:a', 'audio:abc'],
    },
    <String, Object?>{
      'name': 'Road',
      'trackIds': <String>['device:c'],
    },
  ],
  'profile': <String, Object?>{
    'sonata.profile.v1': '{"schemaVersion":1,"mode":"dark"}',
    'name': 'Jo',
    'theme': 2,
    'black': true,
    'dynamicColor': false,
    'locale': 'ar',
  },
  'lyrics': <String, Object?>{'device:a': 'la la la', 'device:c': 'oh oh'},
  'bookmarks': <String, Object?>{
    'device:a': <int>[1000, 2000],
    'device:c': <int>[500],
  },
  'listens': <String, Object?>{
    'device:a': <String, Object?>{
      'count': 3,
      'seconds': 400,
      'lastMs': 123456789,
    },
    'device:c': <String, Object?>{'count': 1, 'seconds': 30, 'lastMs': 999},
  },
  'smart': '[{"name":"Chill"},{"name":"Focus"}]',
};

void main() {
  const createdAtMs = 1735689600000;

  group('plain backup', () {
    test(
      'round-trips every section byte-for-byte at the value level',
      () async {
        final sections = fakeSections();
        final bytes = await createBackup(
          sectionsData: sections,
          createdAtMs: createdAtMs,
        );

        // SNBK header + version 1 + plain flag.
        expect(bytes.sublist(0, 4), backupMagic);
        expect(bytes[4], 1);
        expect(bytes[5], 0);

        final plan = await planRestore(bytes);
        expect(plan.encrypted, isFalse);
        expect(plan.createdAtMs, createdAtMs);
        expect(plan.sections, sections);
      },
    );

    test('manifest records counts, sizes and hashes', () async {
      final bytes = await createBackup(
        sectionsData: fakeSections(),
        createdAtMs: createdAtMs,
      );
      final plan = await planRestore(bytes);

      expect(plan.manifest['magic'], 'SONATA-BACKUP');
      expect(plan.manifest['version'], 1);
      expect(plan.manifest['encrypted'], isFalse);
      expect(plan.counts, {
        'playlists': 2,
        'profile': 6,
        'lyrics': 2,
        'bookmarks': 2,
        'listens': 2,
        'smart': 2,
      });
      final info = plan.sectionInfo['playlists']!;
      expect(info.count, 2);
      expect(info.size, greaterThan(0));
      expect(info.sha256, hasLength(64));
    });

    test('empty sections still round-trip', () async {
      final bytes = await createBackup(
        sectionsData: const {},
        createdAtMs: createdAtMs,
      );
      final plan = await planRestore(bytes);
      expect(plan.sections, isEmpty);
      expect(plan.counts, isEmpty);
    });
  });

  group('encrypted backup', () {
    test('round-trips with the right password', () async {
      final sections = fakeSections();
      final bytes = await createBackup(
        sectionsData: sections,
        password: 'correct horse',
        createdAtMs: createdAtMs,
      );

      expect(bytes.sublist(0, 4), backupMagic);
      expect(bytes[4], 1);
      expect(bytes[5] & 1, 1, reason: 'encrypted flag set');
      // salt(16) + iv(12) + ciphertext + mac(16) after the 6-byte header.
      expect(bytes.length, greaterThan(6 + 16 + 12 + 16));

      final plan = await planRestore(bytes, password: 'correct horse');
      expect(plan.encrypted, isTrue);
      expect(plan.manifest['encrypted'], isTrue);
      expect(plan.createdAtMs, createdAtMs);
      expect(plan.sections, sections);
      expect(plan.counts['lyrics'], 2);
    });

    test('wrong password throws FormatException', () async {
      final bytes = await createBackup(
        sectionsData: fakeSections(),
        password: 'right',
      );
      await expectLater(
        planRestore(bytes, password: 'wrong'),
        throwsFormatException,
      );
    });

    test('missing password throws FormatException', () async {
      final bytes = await createBackup(
        sectionsData: fakeSections(),
        password: 'right',
      );
      await expectLater(planRestore(bytes), throwsFormatException);
      await expectLater(
        planRestore(bytes, password: ''),
        throwsFormatException,
      );
    });

    test('empty password writes a plain backup', () async {
      final bytes = await createBackup(
        sectionsData: fakeSections(),
        password: '',
      );
      expect(bytes[5] & 1, 0);
      final plan = await planRestore(bytes);
      expect(plan.sections, fakeSections());
    });
  });

  group('tamper and corruption', () {
    test('corrupt magic throws', () async {
      final bytes = await createBackup(sectionsData: fakeSections());
      bytes[0] = 0x58;
      await expectLater(planRestore(bytes), throwsFormatException);
    });

    test('unsupported version throws', () async {
      final bytes = await createBackup(sectionsData: fakeSections());
      bytes[4] = 9;
      await expectLater(planRestore(bytes), throwsFormatException);
    });

    test('flipped byte in a plain backup throws', () async {
      final bytes = await createBackup(sectionsData: fakeSections());
      // Flip a byte in the central-directory filename of lyrics.json (its
      // last occurrence in the file), so the section can no longer be found.
      final needle = utf8.encode('lyrics.json');
      var at = -1;
      for (var i = bytes.length - needle.length; i >= 0; i--) {
        var match = true;
        for (var j = 0; j < needle.length; j++) {
          if (bytes[i + j] != needle[j]) {
            match = false;
            break;
          }
        }
        if (match) {
          at = i;
          break;
        }
      }
      expect(at, greaterThanOrEqualTo(0), reason: 'found central directory');
      bytes[at] = 0x78; // 'x'
      await expectLater(planRestore(bytes), throwsFormatException);
    });

    test('section content failing the manifest sha256 throws', () async {
      final original = await createBackup(sectionsData: fakeSections());
      final decoded = ZipDecoder().decodeBytes(
        Uint8List.sublistView(original, 6),
      );
      final rebuilt = Archive();
      for (final file in decoded) {
        var data = file.content;
        if (file.name == 'lyrics.json') {
          data = Uint8List.fromList(
            utf8.encode(utf8.decode(data).replaceFirst('la la la', 'tampered')),
          );
        }
        rebuilt.add(ArchiveFile.bytes(file.name, data));
      }
      final tampered = Uint8List.fromList([
        ...original.sublist(0, 6),
        ...ZipEncoder().encodeBytes(rebuilt),
      ]);
      await expectLater(planRestore(tampered), throwsFormatException);
    });

    test('flipped MAC byte in an encrypted backup throws', () async {
      final bytes = await createBackup(
        sectionsData: fakeSections(),
        password: 'pw',
      );
      bytes[bytes.length - 1] = bytes[bytes.length - 1] ^ 0xFF;
      await expectLater(
        planRestore(bytes, password: 'pw'),
        throwsFormatException,
      );
    });

    test('flipped ciphertext byte in an encrypted backup throws', () async {
      final bytes = await createBackup(
        sectionsData: fakeSections(),
        password: 'pw',
      );
      // First ciphertext byte, right after header + salt + iv.
      bytes[6 + 16 + 12] = bytes[6 + 16 + 12] ^ 0xFF;
      await expectLater(
        planRestore(bytes, password: 'pw'),
        throwsFormatException,
      );
    });

    test('truncated bytes throw', () async {
      final bytes = await createBackup(sectionsData: fakeSections());
      await expectLater(
        planRestore(Uint8List.sublistView(bytes, 0, 4)),
        throwsFormatException,
      );
    });
  });

  group('selective restore', () {
    test('only requested sections are planned and counted', () async {
      final bytes = await createBackup(
        sectionsData: fakeSections(),
        password: 'pw',
        createdAtMs: createdAtMs,
      );
      final plan = await planRestore(
        bytes,
        password: 'pw',
        sections: {'lyrics', 'profile'},
      );
      expect(plan.sections.keys, unorderedEquals(['lyrics', 'profile']));
      expect(plan.sections['lyrics'], {
        'device:a': 'la la la',
        'device:c': 'oh oh',
      });
      expect(plan.counts, {'lyrics': 2, 'profile': 6});
      expect(plan.sectionInfo.keys, unorderedEquals(['lyrics', 'profile']));
    });

    test('unknown requested sections are ignored', () async {
      final bytes = await createBackup(sectionsData: fakeSections());
      final plan = await planRestore(bytes, sections: {'lyrics', 'nope'});
      expect(plan.sections.keys, ['lyrics']);
    });
  });

  test('invalid section names are rejected at creation', () async {
    await expectLater(
      createBackup(sectionsData: {'../evil': 1}),
      throwsArgumentError,
    );
    await expectLater(
      createBackup(sectionsData: {'manifest': 1}),
      throwsArgumentError,
    );
  });

  test('section count helper matches the documented schemas', () {
    expect(
      backupSectionCount([
        {'name': 'a', 'trackIds': <String>[]},
      ]),
      1,
    );
    expect(backupSectionCount({'a': 1, 'b': 2}), 2);
    expect(backupSectionCount('[{"name":"x"}]'), 1);
    expect(backupSectionCount('opaque'), 1);
    expect(backupSectionCount(42), 1);
  });
}
