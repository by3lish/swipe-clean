import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:swipe_clean/models/gallery_models.dart';
import 'package:swipe_clean/services/gallery_storage.dart';
import 'package:swipe_clean/services/thumbnail_cache.dart';

void main() {
  group('Gallery formatters & summaries', () {
    test('formatMediaDuration formats seconds, minutes, and hours', () {
      expect(formatMediaDuration(-5), '0:00');
      expect(formatMediaDuration(0), '0:00');
      expect(formatMediaDuration(9), '0:09');
      expect(formatMediaDuration(42), '0:42');
      expect(formatMediaDuration(125), '2:05');
      expect(formatMediaDuration(3661), '1:01:01');
    });

    test('formatAssetTimestamp handles epoch fallback and normal dates', () {
      expect(formatAssetTimestamp(DateTime(1970, 1, 1)), 'Unknown date');
      expect(
        formatAssetTimestamp(DateTime(2026, 10, 18, 9, 5)),
        'Oct 18, 2026 • 09:05',
      );
    });

    test('DeletionSummary.describeItems pluralizes photos and videos', () {
      expect(
        const DeletionSummary(totalCount: 1, imageCount: 1, videoCount: 0)
            .describeItems(),
        '1 photo',
      );
      expect(
        const DeletionSummary(totalCount: 4, imageCount: 4, videoCount: 0)
            .describeItems(),
        '4 photos',
      );
      expect(
        const DeletionSummary(totalCount: 1, imageCount: 0, videoCount: 1)
            .describeItems(),
        '1 video',
      );
      expect(
        const DeletionSummary(totalCount: 3, imageCount: 2, videoCount: 1)
            .describeItems(),
        '2 photos and 1 video',
      );
    });
  });

  group('GalleryStorage', () {
    late Directory tempDir;
    late GalleryStorage storage;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('swipe_clean_storage_');
      storage = GalleryStorage(documentsDirectory: tempDir);
    });

    tearDown(() {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    test('loadSync returns empty sets when files do not exist', () {
      final PersistedReviewState state = storage.loadSync();
      expect(state.keptIds, isEmpty);
      expect(state.trashedIds, isEmpty);
    });

    test('saveSync and loadSync round-trip IDs atomically', () {
      storage.saveSync(
        keptIds: <String>{'asset-1', 'asset-2'},
        trashedIds: <String>{'asset-3'},
      );

      final PersistedReviewState restored = storage.loadSync();
      expect(restored.keptIds.toList(), <String>['asset-1', 'asset-2']);
      expect(restored.trashedIds.toList(), <String>['asset-3']);
      expect(File('${tempDir.path}/kept_ids.txt.tmp').existsSync(), isFalse);
      expect(File('${tempDir.path}/trash_ids.txt.tmp').existsSync(), isFalse);
    });

    test('loadSync trims whitespace and deduplicates overlap in favor of trash',
        () {
      File('${tempDir.path}/kept_ids.txt')
          .writeAsStringSync('  a1 \n\n a2\n  a3  \n');
      File('${tempDir.path}/trash_ids.txt').writeAsStringSync('a2\n\n a4 \n');

      final PersistedReviewState restored = storage.loadSync();
      expect(restored.keptIds, <String>{'a1', 'a3'});
      expect(restored.trashedIds, <String>{'a2', 'a4'});
    });
  });

  group('ThumbnailCacheService', () {
    test('separates tiers and falls back from higher to lower tier', () {
      final ThumbnailCacheService cache = ThumbnailCacheService();
      final Uint8List gridBytes = Uint8List.fromList(<int>[1, 2]);
      final Uint8List cardBytes = Uint8List.fromList(<int>[3, 4]);

      cache.debugPutForTest('a1', gridBytes, ThumbnailTier.grid);
      expect(cache.getCached('a1', ThumbnailTier.card), isNull);
      expect(
        cache.getBestAvailableCached('a1', ThumbnailTier.card),
        gridBytes,
      );

      cache.debugPutForTest('a1', cardBytes, ThumbnailTier.card);
      expect(
        cache.getBestAvailableCached('a1', ThumbnailTier.preview),
        cardBytes,
      );

      cache.removeAsset('a1');
      expect(cache.getBestAvailableCached('a1', ThumbnailTier.preview), isNull);
    });

    test('enforces bounded LRU eviction for preview tier', () {
      final ThumbnailCacheService cache = ThumbnailCacheService();
      for (int i = 0; i < 6; i++) {
        cache.debugPutForTest(
          'p$i',
          Uint8List.fromList(<int>[i]),
          ThumbnailTier.preview,
        );
      }

      // Preview cache limit is 4, so p0 and p1 are evicted.
      expect(cache.getCached('p0', ThumbnailTier.preview), isNull);
      expect(cache.getCached('p1', ThumbnailTier.preview), isNull);
      expect(cache.getCached('p5', ThumbnailTier.preview), isNotNull);
    });
  });
}
