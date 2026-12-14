/// SNBK v1 encrypted modular backup: pure bytes in / bytes out.
///
/// This file has no Flutter, database, or file-system imports. Callers own
/// collecting section payloads into JSON-encodable values and applying a
/// [RestorePlan]; this file owns the on-disk byte format, integrity checks,
/// and (de)cryption.
///
/// ## Format (v1)
///
/// ```text
/// header := 'SNBK' | version:u8 | flags:u8
/// plain  := header(flags=0) | ZIP
/// encrypted := header(flags=1) | salt(16) | iv(12)
///              | AES-256-GCM(ZIP) ciphertext | tag(16)
/// ```
///
/// * `version` must be 1. Bit 0 of `flags` is "encrypted"; any other bit
///   set is a [FormatException], so a future format cannot be silently
///   misread by this build.
/// * Encryption is AES-256-GCM via `AesGcm.with256bits()`: a fresh
///   16-byte salt and 12-byte IV per backup, and a 16-byte tag appended
///   after the ciphertext (the package's `SecretBox.mac`).
/// * The key is PBKDF2-HMAC-SHA256 (`Pbkdf2.hmacSha256`), 210000
///   iterations, 256 bits, over the UTF-8 password with the salt as nonce.
/// * No associated authenticated data is used; the header is protected
///   indirectly because flipping version/flags/magic is rejected before
///   decryption, and flipping salt/IV/ciphertext/tag fails GCM
///   authentication. (The header bytes are not fed to GCM as AAD.)
///
/// ## ZIP layout
///
/// The ZIP payload (plaintext, or the GCM plaintext when encrypted) holds:
///
/// 1. `manifest.json` — always the first entry.
/// 2. One `<section>.json` entry per section, in ascending section-name
///    order.
///
/// Manifest shape (JSON object, keys in this order when written):
///
/// ```json
/// {
///   "magic": "SONATA-BACKUP",
///   "version": 1,
///   "createdAtMs": 1234567890000,
///   "encrypted": false,
///   "sections": {
///     "playlists": { "sha256": "<hex>", "size": 42, "count": 3 }
///   }
/// }
/// ```
///
/// Per section: `sha256` is the lowercase hex SHA-256 of that section
/// file's bytes, `size` is that file's byte length, and `count` is the
/// top-level entry count of the decoded payload:
///
/// * `List` payload → `length`
/// * `Map` payload → `length`
/// * `String` payload → if the string itself decodes as JSON to a
///   List/Map, that List/Map's `length`; otherwise 1
/// * any other JSON scalar (number/bool/null) → 1
///
/// See [backupSectionCount] for the executable definition.
///
/// ## Restore and the apply-plan shape
///
/// [planRestore] verifies the header, decrypts when needed, checks the
/// total declared uncompressed ZIP size against a cap (zip-bomb guard),
/// parses the manifest, and then — per *selected* section only — verifies
/// size, SHA-256, JSON validity, and count, and decodes the payload.
/// Unselected sections are **not** decompressed, decoded, or verified
/// (beyond contributing their declared size to the bomb-guard total), so a
/// corrupt unselected section cannot block restoring the rest. Their
/// manifest metadata is still exposed via [RestorePlan.manifestSections].
///
/// The returned [RestorePlan] is the handoff to the settings/library
/// layer in a later wave. Suggested apply semantics:
///
/// * Show/confirm from `plan.availableSections` + `plan.manifestSections`
///   (names, counts, sizes) and `plan.createdAtMs` / `plan.encrypted`.
/// * For each entry of `plan.sections` (already verified), apply that one
///   section; sections absent from `plan.sections` must be left untouched.
/// * `sections` keys are exactly the requested set (or all sections when
///   no set was requested); `plan.counts` has the same keys.
///
/// Decoded section payloads are plain JSON values (`Map`/`List`/`String`/
/// number/bool/null). The [`playlistsSection`] / [`listensSection`] /
/// [`settingsSection`] / [`lyricsSection`] builders below pin the shapes
/// the collection side should produce for those sections.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart';

/// File magic: the first four bytes of every SNBK backup.
const String kBackupFileMagic = 'SNBK';

/// SNBK format version written/read by this file.
const int kBackupFormatVersion = 1;

/// Header flags bit 0: payload after the header is encrypted.
const int kBackupFlagEncrypted = 0x01;

/// Manifest `magic` value.
const String kBackupManifestMagic = 'SONATA-BACKUP';

/// ZIP entry name of the manifest; always the first entry.
const String kBackupManifestEntryName = 'manifest.json';

/// PBKDF2-HMAC-SHA256 iteration count for the encryption key.
const int kBackupPbkdf2Iterations = 210000;

/// Derived key length in bytes (AES-256).
const int kBackupKeyLength = 32;

/// Salt length in bytes (stored after the header, before the IV).
const int kBackupSaltLength = 16;

/// GCM nonce/IV length in bytes.
const int kBackupIvLength = 12;

/// GCM tag length in bytes (stored after the ciphertext).
const int kBackupTagLength = 16;

/// Default cap on total uncompressed ZIP bytes accepted by [planRestore].
const int kBackupMaxUncompressedBytes = 64 * 1024 * 1024;

const int _headerLength = 6;
const List<int> _magicBytes = <int>[0x53, 0x4E, 0x42, 0x4B]; // SNBK

/// Top-level entry count of a section payload, as stored in the manifest.
///
/// List → length, Map → length, String → length of the List/Map it
/// JSON-decodes to (1 when it does not, or decodes to a scalar), any other
/// value → 1.
int backupSectionCount(Object? payload) {
  if (payload is List) return payload.length;
  if (payload is Map) return payload.length;
  if (payload is String) {
    try {
      final decoded = jsonDecode(payload);
      if (decoded is List) return decoded.length;
      if (decoded is Map) return decoded.length;
    } on FormatException {
      // Not JSON text: fall through to the scalar rule.
    }
    return 1;
  }
  return 1;
}

bool _isValidSectionName(String name) =>
    name.isNotEmpty &&
    name != 'manifest' &&
    name != '.' &&
    name != '..' &&
    !name.contains('/') &&
    !name.contains(r'\') &&
    !name.contains('\u0000');

void _checkSectionNameArgument(String name) {
  if (!_isValidSectionName(name)) {
    throw ArgumentError.value(
      name,
      'sectionsData',
      'Invalid backup section name: must be non-empty, not "manifest", '
          'and contain no path separators.',
    );
  }
}

/// Manifest integrity metadata for one section.
class BackupSectionMeta {
  const BackupSectionMeta({
    required this.sha256,
    required this.size,
    required this.count,
  });

  /// Lowercase hex SHA-256 of the section file's bytes.
  final String sha256;

  /// Section file length in bytes.
  final int size;

  /// Top-level entry count; see [backupSectionCount].
  final int count;

  Map<String, Object?> toJson() => <String, Object?>{
    'sha256': sha256,
    'size': size,
    'count': count,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is BackupSectionMeta &&
          other.sha256 == sha256 &&
          other.size == size &&
          other.count == count;

  @override
  int get hashCode => Object.hash(sha256, size, count);

  @override
  String toString() =>
      'BackupSectionMeta(sha256: $sha256, size: $size, count: $count)';
}

/// Verified result of [planRestore], ready for the caller to apply.
///
/// [sections] and [counts] contain only the requested sections (all
/// sections when no filter was given), each fully verified. Unselected
/// sections appear only in [availableSections] / [manifestSections].
class RestorePlan {
  const RestorePlan({
    required this.version,
    required this.createdAtMs,
    required this.encrypted,
    required this.sections,
    required this.counts,
    required this.availableSections,
    required this.manifestSections,
  });

  /// Manifest format version (1).
  final int version;

  /// Backup creation time, milliseconds since epoch.
  final int createdAtMs;

  /// Whether the backup bytes were encrypted.
  final bool encrypted;

  /// Alias for [encrypted].
  bool get isEncrypted => encrypted;

  /// Decoded, verified payloads for the requested sections, keyed by
  /// section name, in manifest order.
  final Map<String, Object?> sections;

  /// Verified top-level entry counts, same keys as [sections].
  final Map<String, int> counts;

  /// Every section name present in the manifest.
  final Set<String> availableSections;

  /// Manifest metadata for every section. Entries for unselected sections
  /// were not verified against the ZIP contents.
  final Map<String, BackupSectionMeta> manifestSections;
}

Uint8List _secureBytes(int length) {
  final random = SecureRandom.system;
  return Uint8List.fromList(
    List<int>.generate(length, (_) => random.nextInt(256)),
  );
}

Uint8List _header(int flags) =>
    Uint8List.fromList(<int>[..._magicBytes, kBackupFormatVersion, flags]);

// ---------------------------------------------------------------------------
// Section payload builders (collection side)
//
// Pure shape-pinning helpers. The settings/library layer collects raw data
// via its repositories and converts it with these builders; the restore
// side applies the decoded maps below. See the library doc for semantics.
// ---------------------------------------------------------------------------

/// Playlists section payload: playlist name → `{'trackIds': [...]}`.
///
/// Order of [playlists] is preserved; a repeated name keeps the last
/// occurrence (collection sources list each playlist once). Count equals
/// the number of playlists. Favorites/likes are just playlist entries
/// here (Sonata stores them as the reserved likes list).
Map<String, Object?> playlistsSection(
  List<({String name, List<String> trackIds})> playlists,
) {
  return <String, Object?>{
    for (final playlist in playlists)
      playlist.name: <String, Object?>{
        'trackIds': List<String>.of(playlist.trackIds),
      },
  };
}

/// Listen-stats section payload: trackId → `{count, seconds, lastMs}`.
///
/// Built from per-track aggregates; finer history (e.g. first-listen
/// time) is intentionally not part of this shape. Count equals the number
/// of tracked ids.
Map<String, Object?> listensSection(
  Map<String, ({int count, int seconds, int lastMs})> listens,
) {
  return <String, Object?>{
    for (final entry in listens.entries)
      entry.key: <String, Object?>{
        'count': entry.value.count,
        'seconds': entry.value.seconds,
        'lastMs': entry.value.lastMs,
      },
  };
}

/// Settings section payload: a shallow copy of flat preference values.
///
/// Values must be JSON-encodable (strings, numbers, bools, and lists/maps
/// thereof); the caller filters out anything else before collecting.
/// Count equals the number of keys.
Map<String, Object?> settingsSection(Map<String, Object?> values) =>
    Map<String, Object?>.of(values);

/// Lyrics section payload: trackId → lyrics body (shallow copy).
///
/// Count equals the number of tracks with lyrics.
Map<String, Object?> lyricsSection(Map<String, String> lyricsByTrackId) =>
    Map<String, Object?>.of(lyricsByTrackId);

// ---------------------------------------------------------------------------
// Create
// ---------------------------------------------------------------------------

/// Builds an SNBK v1 backup from [sectionsData] section payloads.
///
/// Section names must be non-empty, not `manifest`, and contain no path
/// separators ([ArgumentError] otherwise). Payloads must be
/// JSON-encodable; a null or empty [password] produces a plain backup,
/// a non-empty password produces an AES-256-GCM encrypted backup (see
/// the library doc for the exact format).
Future<Uint8List> createBackup({
  required Map<String, Object?> sectionsData,
  String? password,
  int? createdAtMs,
}) async {
  for (final name in sectionsData.keys) {
    _checkSectionNameArgument(name);
  }
  final sortedNames = sectionsData.keys.toList()..sort();

  final encodedSections = <String, Uint8List>{};
  final manifestSections = <String, Object?>{};
  for (final name in sortedNames) {
    final payload = sectionsData[name];
    final String jsonText;
    try {
      jsonText = jsonEncode(payload);
    } on Object catch (error) {
      throw ArgumentError.value(
        payload,
        name,
        'Section payload is not JSON-encodable: $error',
      );
    }
    final bytes = utf8.encode(jsonText);
    encodedSections[name] = bytes;
    manifestSections[name] = BackupSectionMeta(
      sha256: sha256.convert(bytes).toString(),
      size: bytes.length,
      count: backupSectionCount(payload),
    ).toJson();
  }

  final encrypted = password != null && password.isNotEmpty;
  final manifest = <String, Object?>{
    'magic': kBackupManifestMagic,
    'version': kBackupFormatVersion,
    'createdAtMs': createdAtMs ?? DateTime.now().millisecondsSinceEpoch,
    'encrypted': encrypted,
    'sections': manifestSections,
  };

  final archive = Archive()
    ..add(
      ArchiveFile.bytes(
        kBackupManifestEntryName,
        utf8.encode(jsonEncode(manifest)),
      ),
    );
  for (final name in sortedNames) {
    archive.add(ArchiveFile.bytes('$name.json', encodedSections[name]!));
  }
  final zipBytes = ZipEncoder().encodeBytes(archive);

  if (!encrypted) {
    final out = Uint8List(_headerLength + zipBytes.length);
    out.setAll(0, _header(0));
    out.setAll(_headerLength, zipBytes);
    return out;
  }

  final salt = _secureBytes(kBackupSaltLength);
  final iv = _secureBytes(kBackupIvLength);
  final key = await Pbkdf2.hmacSha256(
    iterations: kBackupPbkdf2Iterations,
    bits: kBackupKeyLength * 8,
  ).deriveKeyFromPassword(password: password, nonce: salt);
  final SecretBox box;
  try {
    box = await AesGcm.with256bits().encrypt(
      zipBytes,
      secretKey: key,
      nonce: iv,
    );
  } finally {
    key.destroy();
  }

  final out = Uint8List(
    _headerLength +
        kBackupSaltLength +
        kBackupIvLength +
        box.cipherText.length +
        box.mac.bytes.length,
  );
  var offset = 0;
  out.setAll(offset, _header(kBackupFlagEncrypted));
  offset += _headerLength;
  out.setAll(offset, salt);
  offset += kBackupSaltLength;
  out.setAll(offset, iv);
  offset += kBackupIvLength;
  out.setAll(offset, box.cipherText);
  offset += box.cipherText.length;
  out.setAll(offset, box.mac.bytes);
  return out;
}

// ---------------------------------------------------------------------------
// Restore planning
// ---------------------------------------------------------------------------

/// Parses and verifies an SNBK v1 backup, returning an apply-ready plan.
///
/// Throws [FormatException] for a bad/truncated header (magic, version,
/// unknown flag bits), a missing/wrong password, GCM authentication
/// failure, invalid ZIP data, an invalid manifest, an uncompressed size
/// over [maxUncompressedBytes], a requested section absent from the
/// manifest, or a selected section failing size/SHA-256/count checks.
/// Throws [ArgumentError] for invalid names in [sections] or a
/// non-positive [maxUncompressedBytes].
///
/// When [sections] is null every manifest section is selected; otherwise
/// only the named sections are decompressed and verified (unselected
/// sections are not verified — see the library doc). A [password] is
/// required iff the backup is encrypted; it is ignored for plain backups.
Future<RestorePlan> planRestore(
  Uint8List bytes, {
  String? password,
  Set<String>? sections,
  int maxUncompressedBytes = kBackupMaxUncompressedBytes,
}) async {
  if (maxUncompressedBytes <= 0) {
    throw ArgumentError.value(
      maxUncompressedBytes,
      'maxUncompressedBytes',
      'Must be positive.',
    );
  }
  if (sections != null) {
    for (final name in sections) {
      _checkSectionNameArgument(name);
    }
  }

  // Header.
  if (bytes.length < _headerLength) {
    throw const FormatException('Truncated backup header.');
  }
  for (var i = 0; i < _magicBytes.length; i++) {
    if (bytes[i] != _magicBytes[i]) {
      throw const FormatException('Bad backup magic (expected SNBK).');
    }
  }
  final version = bytes[4];
  if (version != kBackupFormatVersion) {
    throw FormatException('Unsupported backup version: $version.');
  }
  final flags = bytes[5];
  if (flags & ~kBackupFlagEncrypted != 0) {
    throw FormatException('Unknown backup flags: $flags.');
  }
  final encrypted = flags & kBackupFlagEncrypted != 0;

  // Payload → ZIP bytes.
  final Uint8List zipBytes;
  if (!encrypted) {
    zipBytes = bytes.sublist(_headerLength);
  } else {
    final minimumLength =
        _headerLength + kBackupSaltLength + kBackupIvLength + kBackupTagLength;
    if (bytes.length < minimumLength) {
      throw const FormatException('Truncated encrypted backup.');
    }
    if (password == null || password.isEmpty) {
      throw const FormatException(
        'Backup is encrypted; a password is required.',
      );
    }
    final saltStart = _headerLength;
    final ivStart = saltStart + kBackupSaltLength;
    final cipherStart = ivStart + kBackupIvLength;
    final tagStart = bytes.length - kBackupTagLength;
    final salt = bytes.sublist(saltStart, ivStart);
    final iv = bytes.sublist(ivStart, cipherStart);
    final cipherText = bytes.sublist(cipherStart, tagStart);
    final tag = bytes.sublist(tagStart);
    final key = await Pbkdf2.hmacSha256(
      iterations: kBackupPbkdf2Iterations,
      bits: kBackupKeyLength * 8,
    ).deriveKeyFromPassword(password: password, nonce: salt);
    final List<int> clearText;
    try {
      clearText = await AesGcm.with256bits().decrypt(
        SecretBox(cipherText, nonce: iv, mac: Mac(tag)),
        secretKey: key,
      );
    } on SecretBoxAuthenticationError {
      throw const FormatException(
        'Backup decryption failed: wrong password or corrupted data.',
      );
    } finally {
      key.destroy();
    }
    zipBytes = Uint8List.fromList(clearText);
  }

  // Unzip (strict: corrupt ZIP data must not yield a partial archive).
  final Archive archive;
  try {
    archive = ZipDecoder().decodeBytes(
      zipBytes,
      throwOnError: true,
      verify: true,
    );
  } on Object catch (error) {
    throw FormatException('Invalid backup ZIP data: $error');
  }

  // Zip-bomb guard on declared sizes, before any entry is decompressed.
  var declaredTotal = 0;
  for (final file in archive.files) {
    if (!file.isFile) continue;
    declaredTotal += file.size;
    if (declaredTotal > maxUncompressedBytes) {
      throw FormatException(
        'Backup uncompressed size exceeds the '
        '$maxUncompressedBytes-byte limit.',
      );
    }
  }

  var actualTotal = 0;
  Uint8List readEntry(ArchiveFile file, String label) {
    final Uint8List data;
    try {
      data = file.content;
    } on Object catch (error) {
      throw FormatException('Cannot decompress backup entry "$label": $error');
    }
    actualTotal += data.length;
    if (actualTotal > maxUncompressedBytes) {
      throw FormatException(
        'Backup uncompressed size exceeds the '
        '$maxUncompressedBytes-byte limit.',
      );
    }
    return data;
  }

  // Manifest (must be the first entry).
  if (archive.isEmpty) {
    throw const FormatException('Backup ZIP is empty (no manifest).');
  }
  final manifestFile = archive[0];
  if (manifestFile.name != kBackupManifestEntryName || !manifestFile.isFile) {
    throw const FormatException('Backup ZIP must start with manifest.json.');
  }
  final manifestBytes = readEntry(manifestFile, kBackupManifestEntryName);
  final Object? manifestDecoded;
  try {
    manifestDecoded = jsonDecode(utf8.decode(manifestBytes));
  } on Object catch (error) {
    throw FormatException('Invalid manifest JSON: $error');
  }
  final manifest = _parseManifest(manifestDecoded, headerEncrypted: encrypted);

  // Selection.
  final available = manifest.sections;
  if (sections != null) {
    for (final name in sections) {
      if (!available.containsKey(name)) {
        throw FormatException('Backup does not contain section "$name".');
      }
    }
  }
  final selectedNames = <String>[
    for (final name in available.keys)
      if (sections == null || sections.contains(name)) name,
  ];

  // Per-selected-section verification + decode. Unselected sections are
  // deliberately not read here.
  final decodedSections = <String, Object?>{};
  final counts = <String, int>{};
  for (final name in selectedNames) {
    final meta = available[name]!;
    final file = archive.find('$name.json');
    if (file == null || !file.isFile) {
      throw FormatException('Backup is missing section file "$name.json".');
    }
    final data = readEntry(file, '$name.json');
    if (data.length != meta.size) {
      throw FormatException(
        'Section "$name" size mismatch: manifest says ${meta.size} '
        'bytes, file has ${data.length}.',
      );
    }
    final digest = sha256.convert(data).toString();
    if (digest != meta.sha256) {
      throw FormatException(
        'Section "$name" SHA-256 mismatch (corrupted data).',
      );
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(utf8.decode(data));
    } on Object catch (error) {
      throw FormatException('Section "$name" is not valid JSON: $error');
    }
    final count = backupSectionCount(decoded);
    if (count != meta.count) {
      throw FormatException(
        'Section "$name" count mismatch: manifest says ${meta.count}, '
        'payload has $count.',
      );
    }
    decodedSections[name] = decoded;
    counts[name] = count;
  }

  return RestorePlan(
    version: kBackupFormatVersion,
    createdAtMs: manifest.createdAtMs,
    encrypted: encrypted,
    sections: Map<String, Object?>.unmodifiable(decodedSections),
    counts: Map<String, int>.unmodifiable(counts),
    availableSections: Set<String>.unmodifiable(available.keys),
    manifestSections: Map<String, BackupSectionMeta>.unmodifiable(available),
  );
}

({int createdAtMs, Map<String, BackupSectionMeta> sections}) _parseManifest(
  Object? decoded, {
  required bool headerEncrypted,
}) {
  FormatException bad(String what) =>
      FormatException('Invalid backup manifest: $what.');
  if (decoded is! Map) throw bad('not a JSON object');
  if (decoded['magic'] != kBackupManifestMagic) {
    throw bad('bad magic');
  }
  if (decoded['version'] != kBackupFormatVersion) {
    throw bad('unsupported version ${decoded['version']}');
  }
  final createdAtMs = decoded['createdAtMs'];
  if (createdAtMs is! int) throw bad('createdAtMs must be an integer');
  final manifestEncrypted = decoded['encrypted'];
  if (manifestEncrypted is! bool) throw bad('encrypted must be a boolean');
  if (manifestEncrypted != headerEncrypted) {
    throw bad('encrypted flag disagrees with the backup header');
  }
  final rawSections = decoded['sections'];
  if (rawSections is! Map) throw bad('sections must be an object');

  final sections = <String, BackupSectionMeta>{};
  for (final entry in rawSections.entries) {
    final name = entry.key;
    if (name is! String || !_isValidSectionName(name)) {
      throw bad('invalid section name "$name"');
    }
    final rawMeta = entry.value;
    if (rawMeta is! Map) throw bad('section "$name" metadata is not an object');
    final sha = rawMeta['sha256'];
    if (sha is! String || !_isLowerHex64(sha)) {
      throw bad('section "$name" sha256 must be 64 lowercase hex chars');
    }
    final size = rawMeta['size'];
    if (size is! int || size < 0) {
      throw bad('section "$name" size must be a non-negative integer');
    }
    final count = rawMeta['count'];
    if (count is! int || count < 0) {
      throw bad('section "$name" count must be a non-negative integer');
    }
    sections[name] = BackupSectionMeta(sha256: sha, size: size, count: count);
  }
  return (createdAtMs: createdAtMs, sections: sections);
}

bool _isLowerHex64(String value) {
  if (value.length != 64) return false;
  for (final unit in value.codeUnits) {
    final isDigit = unit >= 0x30 && unit <= 0x39;
    final isLowerHex = unit >= 0x61 && unit <= 0x66;
    if (!isDigit && !isLowerHex) return false;
  }
  return true;
}
