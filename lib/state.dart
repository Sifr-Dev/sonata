/// Catalog wiring (interim): the shared [Dio] transport and the
/// [Catalog] facade providers.
///
/// This file did not exist in the new tree when the Jellyfin wave
/// landed — catalog construction lived nowhere (see `main.dart`,
/// which builds clients directly) — so the catalog provider is
/// defined here, minimally, as the mount point the settings /
/// discover waves should wire their `loadServer`/`loadJellyfin`
/// loaders through. `loadServer` is intentionally absent: the new
/// tree has no Subsonic secure-store yet, so the `server` feed
/// throws [Failure.access] until that loader lands. `loadJellyfin`
/// reads the secure store fresh on every browse.
library;

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'data/catalog/catalog.dart';

/// Shared HTTP transport for the catalog clients.
final httpProvider = Provider<Dio>((ref) {
  final client = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 12),
      receiveTimeout: const Duration(seconds: 25),
      headers: {'User-Agent': 'Sonata/1.0.0 (Android)'},
    ),
  );
  ref.onDispose(() => client.close(force: true));
  return client;
});

/// The catalog facade over the shared transport. Jellyfin config is
/// loaded from secure storage on demand.
final catalogProvider = Provider<Catalog>((ref) {
  final http = ref.watch(httpProvider);
  return Catalog(
    http: http,
    archive: ArchiveClient(http),
    loadJellyfin: () async => JellyfinStore().read(),
  );
});
