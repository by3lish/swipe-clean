import 'dart:collection';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:photo_manager/photo_manager.dart';

/// Resolution tiers so low-res grid thumbnails never degrade deck or zoom views.
enum ThumbnailTier {
  grid,
  card,
  preview,
}

/// Bounded LRU thumbnail cache with in-flight request deduplication.
class ThumbnailCacheService {
  static const int _maxGridEntries = 180;
  static const int _maxCardEntries = 18;
  static const int _maxPreviewEntries = 4;

  final LinkedHashMap<String, Uint8List> _gridCache =
      LinkedHashMap<String, Uint8List>();
  final LinkedHashMap<String, Uint8List> _cardCache =
      LinkedHashMap<String, Uint8List>();
  final LinkedHashMap<String, Uint8List> _previewCache =
      LinkedHashMap<String, Uint8List>();

  final Map<String, Future<Uint8List?>> _inFlight =
      <String, Future<Uint8List?>>{};
  final Set<String> _failedKeys = <String>{};

  LinkedHashMap<String, Uint8List> _cacheForTier(ThumbnailTier tier) {
    switch (tier) {
      case ThumbnailTier.grid:
        return _gridCache;
      case ThumbnailTier.card:
        return _cardCache;
      case ThumbnailTier.preview:
        return _previewCache;
    }
  }

  int _limitForTier(ThumbnailTier tier) {
    switch (tier) {
      case ThumbnailTier.grid:
        return _maxGridEntries;
      case ThumbnailTier.card:
        return _maxCardEntries;
      case ThumbnailTier.preview:
        return _maxPreviewEntries;
    }
  }

  ThumbnailSize _sizeForTier(ThumbnailTier tier) {
    switch (tier) {
      case ThumbnailTier.grid:
        return const ThumbnailSize(320, 320);
      case ThumbnailTier.card:
        return const ThumbnailSize(1080, 1080);
      case ThumbnailTier.preview:
        return const ThumbnailSize(2048, 2048);
    }
  }

  int _qualityForTier(ThumbnailTier tier) {
    switch (tier) {
      case ThumbnailTier.grid:
        return 78;
      case ThumbnailTier.card:
        return 88;
      case ThumbnailTier.preview:
        return 92;
    }
  }

  String _requestKey(ThumbnailTier tier, String assetId) =>
      '${tier.name}:$assetId';

  /// Returns cached bytes synchronously and touches the LRU position if present.
  Uint8List? getCached(String assetId, ThumbnailTier tier) {
    final LinkedHashMap<String, Uint8List> cache = _cacheForTier(tier);
    final Uint8List? value = cache.remove(assetId);
    if (value != null) {
      cache[assetId] = value;
    }
    return value;
  }

  /// Returns cached bytes or falls back to a lower-resolution tier synchronously.
  Uint8List? getBestAvailableCached(String assetId, ThumbnailTier preferred) {
    final Uint8List? exact = getCached(assetId, preferred);
    if (exact != null) return exact;

    if (preferred == ThumbnailTier.preview) {
      return getCached(assetId, ThumbnailTier.card) ??
          getCached(assetId, ThumbnailTier.grid);
    }
    if (preferred == ThumbnailTier.card) {
      return getCached(assetId, ThumbnailTier.grid);
    }
    return null;
  }

  bool hasFailed(String assetId, ThumbnailTier tier) =>
      _failedKeys.contains(_requestKey(tier, assetId));

  /// Clears failure status and fetches thumbnail bytes for [asset].
  Future<Uint8List?> loadThumbnail(
    AssetEntity asset,
    ThumbnailTier tier, {
    bool forceRetry = false,
  }) {
    final String key = _requestKey(tier, asset.id);
    if (forceRetry) {
      _failedKeys.remove(key);
    }

    final Uint8List? cached = getCached(asset.id, tier);
    if (cached != null) {
      return Future<Uint8List?>.value(cached);
    }

    final Future<Uint8List?>? existing = _inFlight[key];
    if (existing != null) {
      return existing;
    }

    final Future<Uint8List?> future = _fetchAndCache(asset, tier, key);
    _inFlight[key] = future;
    return future;
  }

  Future<Uint8List?> _fetchAndCache(
    AssetEntity asset,
    ThumbnailTier tier,
    String key,
  ) async {
    try {
      final Uint8List? bytes = await asset.thumbnailDataWithSize(
        _sizeForTier(tier),
        quality: _qualityForTier(tier),
      );
      if (bytes != null && bytes.isNotEmpty) {
        _failedKeys.remove(key);
        _put(asset.id, bytes, tier);
        return bytes;
      }
      _failedKeys.add(key);
      return null;
    } catch (e) {
      debugPrint('SwipeClean: Thumbnail fetch failed ($key): $e');
      _failedKeys.add(key);
      return null;
    } finally {
      _inFlight.remove(key);
    }
  }

  /// Inserts bytes into [tier] for unit testing cache eviction and tier fallback.
  @visibleForTesting
  void debugPutForTest(String assetId, Uint8List bytes, ThumbnailTier tier) {
    _put(assetId, bytes, tier);
  }

  void _put(String assetId, Uint8List bytes, ThumbnailTier tier) {
    final LinkedHashMap<String, Uint8List> cache = _cacheForTier(tier);
    final int limit = _limitForTier(tier);
    cache.remove(assetId);
    cache[assetId] = bytes;
    while (cache.length > limit) {
      cache.remove(cache.keys.first);
    }
  }

  /// Removes all cached tiers for an asset (e.g. after deletion).
  void removeAsset(String assetId) {
    _gridCache.remove(assetId);
    _cardCache.remove(assetId);
    _previewCache.remove(assetId);
    for (final ThumbnailTier tier in ThumbnailTier.values) {
      _failedKeys.remove(_requestKey(tier, assetId));
    }
  }

  void clear() {
    _gridCache.clear();
    _cardCache.clear();
    _previewCache.clear();
    _failedKeys.clear();
  }
}
