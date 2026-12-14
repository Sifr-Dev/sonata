/// Local, modular, optionally-encrypted backups (format v1).
///
/// Clean-room format inspired by modular backup tools (e.g. PixelPlayer's
/// `.pxpl`); it shares no code or wire compatibility with any of them.
///
/// ## File layout
///
/// ```
/// header  : 'SNBK' | version u8 (=1) | flags u8 (bit0 = encrypted)
/// plain   : header || ZIP bytes
/// enc     : header || salt[16] || iv[12] || AES-256-GCM(ciphertext || mac[16])
///           key = PBKDF2-HMAC-SHA256(password, salt, 210000 iters, 32 bytes)
/// ```
///
/// The ZIP holds `manifest.json` plus one `<section>.json` per section:
///
/// ```json
/// {"magic":"SONATA-BACKUP","version":1,"createdAtMs":…,"encrypted":false,
///  "sections":{"playlists":{"sha256":"<hex>","size":123,"count":2}, …}}
/// ```
///
/// `size` is the byte length of the section file and `sha256` its hex digest;
/// `count` is the top-level entry count of the section payload (list length,
/// map length, or — for a raw JSON string such as the smart-playlist section —
/// the decoded list/map length, else 1).
///
/// ## Sections (payload schemas, produced by the caller)
///
/// - `playlists`: `[{"name": String, "trackIds": [String, …]}, …]`
/// - `profile`:   raw prefs map (`sonata.profile.v1`, `name`, `theme`,
///   `black`, `dynamicColor`, `locale`)
/// - `lyrics`:    `{trackId: body}`
/// - `bookmarks`: `{trackId: [ms, …]}`
/// - `listens`:   `{trackId: {"count": n, "seconds": s, "lastMs": t}}`
/// - `smart`:     raw `smart.playlists.v1` string
///
/// Bytes in / bytes out only: collection from the database or preferences
/// lives in the caller (`ui/settings.dart`), never here.
library;

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart' as crypto_pkg;
import 'package:cryptography/cryptography.dart';

/// File magic (`SNBK`) as bytes.
const backupMagic = <int>[0x53, 0x4E, 0x42, 0x4B];

/// Outer format version written/read by this file.
const backupFormatVersion = 1;

/// Manifest `magic` value inside the ZIP.
const backupManifestMagic = 'SONATA-BACKUP';

/// PBKDF2-HMAC-SHA256 iteration count for encrypted backups.
const backupPbkdf2Iterations = 210000;

const _flagEncrypted = 1;
const _saltLength = 16;
const _ivLength = 12;
const _macLength = 16;
const _headerLength = 6;
final _sectionName = RegExp(r'^[A-Za-z0-9][A-Za-z0-9_-]*$');

/// Per-section integrity entry recorded in the manifest.
class BackupSectionInfo {
  const BackupSectionInfo({
    required this.sha256,
    required this.size,
    required this.count,
  });

  final String sha256;
  final int size;
  final int count;

  factory BackupSectionInfo.fromJson(Map<String, dynamic> json) =>
      BackupSectionInfo(
        sha256: json['sha256'] as String? ?? '',
        size: (json['size'] as num?)?.toInt() ?? -1,
        count: (json['count'] as num?)?.toInt() ?? -1,
      );

  Map<String, Object?> toJson() => {
    'sha256': sha256,
    'size': size,
    'count': count,
  };
}

/// Result of [planRestore]: the verified manifest plus the parsed payloads
/// of the selected sections (all of them when no filter is given).
class RestorePlan {
  const RestorePlan({
    required this.manifest,
    required this.sections,
    required this.counts,
    required this.sectionInfo,
    required this.encrypted,
    required this.createdAtMs,
  });

  /// Decoded `manifest.json` (`magic`, `version`, `createdAtMs`,
  /// `encrypted`, `sections`).
  final Map<String, dynamic> manifest;

  /// Parsed section payloads, keyed by section name. Values are the
  /// JSON-decoded payloads exactly as handed to [createBackup].
  final Map<String, Object?> sections;

  /// Entry count per returned section (from the manifest, re-verified
  /// against the parsed payload).
  final Map<String, int> counts;

  /// Integrity entry per returned section.
  final Map<String, BackupSectionInfo> sectionInfo;

  final bool encrypted;
  final int createdAtMs;
}

/// Top-level entry count of a section payload (see file docs).
int backupSectionCount(Object? data) {
  if (data is List) return data.length;
  if (data is Map) return data.length;
  if (data is String) {
    // Raw-string sections (e.g. `smart`) carry a JSON document; count its
    // top-level entries, falling back to 1 for opaque strings.
    try {
      final decoded = jsonDecode(data);
      if (decoded is List) return decoded.length;
      if (decoded is Map) return decoded.length;
    } catch (_) {
      // Opaque string: a single entry.
    }
    return 1;
  }
  return 1;
}

Uint8List _header(bool encrypted) => Uint8List.fromList([
  ...backupMagic,
  backupFormatVersion,
  encrypted ? _flagEncrypted : 0,
]);

Uint8List _randomBytes(int length) {
  final random = Random.secure();
  return Uint8List.fromList(
    List<int>.generate(length, (_) => random.nextInt(256)),
  );
}

/// Builds a `.sonatabak` file from already-collected [sectionsData].
///
/// A null or empty [password] writes a plain (unencrypted) backup; any other
/// password encrypts the ZIP payload. Throws [ArgumentError] for section
/// names that cannot name a ZIP entry (`manifest`, path separators, …).
Future<Uint8List> createBackup({
  required Map<String, Object?> sectionsData,
  String? password,
  int? createdAtMs,
}) async {
  final created = createdAtMs ?? DateTime.now().millisecondsSinceEpoch;
  final encrypted = password != null && password.isNotEmpty;

  final names = sectionsData.keys.toList()..sort();
  final encoded = <String, Uint8List>{};
  final infos = <String, BackupSectionInfo>{};
  for (final name in names) {
    if (name == 'manifest' || !_sectionName.hasMatch(name)) {
      throw ArgumentError.value(name, 'sectionsData', 'Invalid section name');
    }
    final bytes = Uint8List.fromList(
      utf8.encode(jsonEncode(sectionsData[name])),
    );
    encoded[name] = bytes;
    infos[name] = BackupSectionInfo(
      sha256: crypto_pkg.sha256.convert(bytes).toString(),
      size: bytes.length,
      count: backupSectionCount(sectionsData[name]),
    );
  }

  final manifest = <String, Object?>{
    'magic': backupManifestMagic,
    'version': 1,
    'createdAtMs': created,
    'encrypted': encrypted,
    'sections': {for (final e in infos.entries) e.key: e.value.toJson()},
  };

  final archive = Archive()
    ..add(
      ArchiveFile.bytes('manifest.json', utf8.encode(jsonEncode(manifest))),
    );
  for (final name in names) {
    archive.add(ArchiveFile.bytes('$name.json', encoded[name]!));
  }

  final zipBytes = ZipEncoder().encodeBytes(
    archive,
    modified: DateTime.fromMillisecondsSinceEpoch(created),
  );

  if (!encrypted) {
    return Uint8List.fromList([..._header(false), ...zipBytes]);
  }

  final salt = _randomBytes(_saltLength);
  final iv = _randomBytes(_ivLength);
  final key = await Pbkdf2.hmacSha256(
    iterations: backupPbkdf2Iterations,
    bits: 256,
  ).deriveKeyFromPassword(password: password, nonce: salt);
  final box = await AesGcm.with256bits(nonceLength: _ivLength)
      .encrypt(zipBytes, secretKey: key, nonce: iv);
  return Uint8List.fromList([
    ..._header(true),
    ...salt,
    ...iv,
    ...box.cipherText,
    ...box.mac.bytes,
  ]);
}

/// Parses and verifies a `.sonatabak` file without applying anything.
///
/// [sections] optionally restricts which sections are parsed, verified and
/// returned (names absent from the backup are ignored); verification of the
/// unselected sections is skipped, which is what makes restores modular.
/// Throws [FormatException] on bad magic/version/flags, a corrupt ZIP or
/// manifest, a missing section file, a size/sha256/count mismatch, or a
/// missing/wrong password (GCM authentication failure).
Future<RestorePlan> planRestore(
  Uint8List bytes, {
  String? password,
  Set<String>? sections,
}) async {
  FormatException bad(String message) => FormatException(message);

  if (bytes.length < _headerLength) {
    throw bad('Backup file is too short');
  }
  for (var i = 0; i < backupMagic.length; i++) {
    if (bytes[i] != backupMagic[i]) throw bad('Not a Sonata backup file');
  }
  final version = bytes[4];
  if (version != backupFormatVersion) {
    throw bad('Unsupported backup version $version');
  }
  final flags = bytes[5];
  if (flags & ~_flagEncrypted != 0) {
    throw bad('Unsupported backup flags $flags');
  }
  final encrypted = flags & _flagEncrypted != 0;

  final Uint8List zipBytes;
  if (!encrypted) {
    zipBytes = Uint8List.sublistView(bytes, _headerLength);
  } else {
    if (password == null || password.isEmpty) {
      throw bad('A password is required for this backup');
    }
    const minimum = _headerLength + _saltLength + _ivLength + _macLength;
    if (bytes.length < minimum) throw bad('Encrypted backup is truncated');
    final salt = Uint8List.sublistView(
      bytes,
      _headerLength,
      _headerLength + _saltLength,
    );
    final iv = Uint8List.sublistView(
      bytes,
      _headerLength + _saltLength,
      _headerLength + _saltLength + _ivLength,
    );
    final cipherAndMac = Uint8List.sublistView(
      bytes,
      _headerLength + _saltLength + _ivLength,
    );
    final cipherText = Uint8List.sublistView(
      cipherAndMac,
      0,
      cipherAndMac.length - _macLength,
    );
    final macBytes = Uint8List.sublistView(
      cipherAndMac,
      cipherAndMac.length - _macLength,
    );
    final key = await Pbkdf2.hmacSha256(
      iterations: backupPbkdf2Iterations,
      bits: 256,
    ).deriveKeyFromPassword(password: password, nonce: salt);
    try {
      zipBytes = Uint8List.fromList(
        await AesGcm.with256bits(nonceLength: _ivLength).decrypt(
          SecretBox(cipherText, nonce: iv, mac: Mac(macBytes)),
          secretKey: key,
        ),
      );
    } catch (_) {
      // GCM tag mismatch: wrong password or tampered ciphertext.
      throw bad(
        'Backup authentication failed (wrong password or corrupt file)',
      );
    }
  }

  final Archive archive;
  try {
    archive = ZipDecoder().decodeBytes(zipBytes, throwOnError: true);
  } catch (_) {
    throw bad('Backup payload is not a readable ZIP archive');
  }

  final files = <String, Uint8List>{};
  try {
    for (final file in archive) {
      if (file.isFile) files[file.name] = file.content;
    }
  } catch (_) {
    throw bad('Backup archive entries are corrupt');
  }

  final manifestBytes = files['manifest.json'];
  if (manifestBytes == null) throw bad('Backup manifest is missing');
  final Object? decodedManifest;
  try {
    decodedManifest = jsonDecode(utf8.decode(manifestBytes));
  } catch (_) {
    throw bad('Backup manifest is not valid JSON');
  }
  if (decodedManifest is! Map) throw bad('Backup manifest is malformed');
  final manifest = decodedManifest.map((k, v) => MapEntry('$k', v));
  if (manifest['magic'] != backupManifestMagic) {
    throw bad('Backup manifest magic mismatch');
  }
  if (manifest['version'] != 1) {
    throw bad('Unsupported backup manifest version');
  }
  if (manifest['encrypted'] != encrypted) {
    throw bad('Backup manifest encryption flag mismatch');
  }
  final rawSections = manifest['sections'];
  if (rawSections is! Map) throw bad('Backup manifest has no sections');
  final infos = <String, BackupSectionInfo>{};
  for (final entry in rawSections.entries) {
    final name = '${entry.key}';
    final value = entry.value;
    if (!_sectionName.hasMatch(name) || value is! Map) {
      throw bad('Backup manifest section "$name" is malformed');
    }
    infos[name] = BackupSectionInfo.fromJson(
      value.map((k, v) => MapEntry('$k', v)),
    );
  }

  final selected =
      sections == null
            ? infos.keys.toList()
            : infos.keys.where(sections.contains).toList()
        ..sort();

  final parsed = <String, Object?>{};
  final counts = <String, int>{};
  final returnedInfo = <String, BackupSectionInfo>{};
  for (final name in selected) {
    final info = infos[name]!;
    final sectionBytes = files['$name.json'];
    if (sectionBytes == null) throw bad('Backup section "$name" is missing');
    if (sectionBytes.length != info.size) {
      throw bad('Backup section "$name" has the wrong size');
    }
    if (crypto_pkg.sha256.convert(sectionBytes).toString() != info.sha256) {
      throw bad('Backup section "$name" failed its sha256 check');
    }
    final Object? payload;
    try {
      payload = jsonDecode(utf8.decode(sectionBytes));
    } catch (_) {
      throw bad('Backup section "$name" is not valid JSON');
    }
    if (backupSectionCount(payload) != info.count) {
      throw bad('Backup section "$name" entry count mismatch');
    }
    parsed[name] = payload;
    counts[name] = info.count;
    returnedInfo[name] = info;
  }

  return RestorePlan(
    manifest: manifest,
    sections: Map.unmodifiable(parsed),
    counts: Map.unmodifiable(counts),
    sectionInfo: Map.unmodifiable(returnedInfo),
    encrypted: encrypted,
    createdAtMs: (manifest['createdAtMs'] as num?)?.toInt() ?? 0,
  );
}
