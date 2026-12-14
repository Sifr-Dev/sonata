import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sonata/audio/conductor.dart';
import 'package:sonata/domain/track.dart';
import 'package:sonata/state.dart';

Uint8List bytes(int n) => Uint8List(n);

Track track(String id, {String title = 'Title'}) => Track(id, title, 'Artist');

void main() {
  group('ArtworkLruCache', () {
    test('put/get round-trips and tracks byte accounting', () {
      final cache = ArtworkLruCache(capacityBytes: 100);
      cache.put('a@720', bytes(10));
      cache.put('b@160', bytes(20));
      expect(cache.length, 2);
      expect(cache.bytes, 30);
      expect(cache.get('a@720'), hasLength(10));
      expect(cache.get('b@160'), hasLength(20));
      expect(cache.get('missing'), isNull);
      expect(cache.bytes, 30);
    });

    test('exactly at capacity fits without eviction', () {
      final cache = ArtworkLruCache(capacityBytes: 20);
      cache.put('a', bytes(10));
      cache.put('b', bytes(10));
      expect(cache.bytes, 20);
      expect(cache.length, 2);
      expect(cache.get('a'), hasLength(10));
      expect(cache.get('b'), hasLength(10));
    });

    test('evicts oldest-insertion first when over capacity', () {
      final cache = ArtworkLruCache(capacityBytes: 10);
      cache.put('a', bytes(4));
      cache.put('b', bytes(4));
      cache.put('c', bytes(4)); // 12 > 10: 'a' (oldest) is evicted.
      expect(cache.bytes, 8);
      expect(cache.length, 2);
      expect(cache.get('a'), isNull);
      expect(cache.get('b'), hasLength(4));
      expect(cache.get('c'), hasLength(4));
    });

    test('get promotes recency (LRU, not FIFO)', () {
      final cache = ArtworkLruCache(capacityBytes: 10);
      cache.put('a', bytes(4));
      cache.put('b', bytes(4));
      expect(cache.get('a'), hasLength(4)); // 'a' now most-recently-used.
      cache.put('c', bytes(4)); // Evicts 'b', not 'a'.
      expect(cache.get('b'), isNull);
      expect(cache.get('a'), hasLength(4));
      expect(cache.get('c'), hasLength(4));
      expect(cache.bytes, 8);
    });

    test('overwrite replaces bytes without double-counting', () {
      final cache = ArtworkLruCache(capacityBytes: 100);
      cache.put('a', bytes(30));
      cache.put('a', bytes(12));
      expect(cache.length, 1);
      expect(cache.bytes, 12);
      expect(cache.get('a'), hasLength(12));
      cache.put('a', bytes(40));
      expect(cache.length, 1);
      expect(cache.bytes, 40);
    });

    test('overwrite refreshes recency', () {
      final cache = ArtworkLruCache(capacityBytes: 10);
      cache.put('a', bytes(4));
      cache.put('b', bytes(4));
      cache.put('a', bytes(4)); // Rewrite: 'a' most-recently-used.
      cache.put('c', bytes(4)); // Evicts 'b'.
      expect(cache.get('b'), isNull);
      expect(cache.get('a'), hasLength(4));
      expect(cache.get('c'), hasLength(4));
    });

    test('oversized entry is not stored and leaves others intact', () {
      final cache = ArtworkLruCache(capacityBytes: 10);
      cache.put('a', bytes(5));
      cache.put('big', bytes(11));
      expect(cache.get('big'), isNull);
      expect(cache.get('a'), hasLength(5));
      expect(cache.bytes, 5);
      expect(cache.length, 1);
    });

    test('clear empties entries and byte accounting', () {
      final cache = ArtworkLruCache(capacityBytes: 100);
      cache.put('a', bytes(10));
      cache.put('b', bytes(10));
      cache.clear();
      expect(cache.length, 0);
      expect(cache.bytes, 0);
      expect(cache.get('a'), isNull);
    });

    test('default capacity is 40MB', () {
      expect(ArtworkLruCache().capacityBytes, 40 * 1024 * 1024);
    });
  });

  group('queuePersistHash', () {
    test('equal for same ids in same order at same index', () {
      final a = [track('1'), track('2'), track('3')];
      final b = [track('1', title: 'Renamed'), track('2'), track('3')];
      expect(queuePersistHash(a, 1), queuePersistHash(b, 1));
    });

    test('differs on reorder, insertion, removal or index change', () {
      final base = [track('1'), track('2'), track('3')];
      final hash = queuePersistHash(base, 0);
      expect(
        queuePersistHash([track('2'), track('1'), track('3')], 0),
        isNot(hash),
      );
      expect(queuePersistHash([...base, track('4')], 0), isNot(hash));
      expect(queuePersistHash(base.sublist(0, 2), 0), isNot(hash));
      expect(queuePersistHash(base, 2), isNot(hash));
    });

    test('empty queue hashes by index only', () {
      expect(queuePersistHash(const [], 0), '|0');
      expect(queuePersistHash(const [], 0), queuePersistHash(const [], 0));
      expect(
        queuePersistHash(const [], 1),
        isNot(queuePersistHash(const [], 0)),
      );
    });
  });
}
