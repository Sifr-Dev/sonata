/// Catalog wiring (interim): the shared [Dio] transport and the
/// [Catalog] facade providers.
///
/// Both server loaders read secure storage fresh on every browse:
/// Subsonic via [SubsonicStore], Jellyfin via [JellyfinStore]. An
/// unconfigured server makes its feed throw [Failure.access] with
/// zero traffic (the Discover screen shows its error/retry state);
/// connecting in Settings populates the store and the feed starts
/// working with no cache to invalidate.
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
    loadServer: () async => SubsonicStore().read(),
    loadJellyfin: () async => JellyfinStore().read(),
  );
});
