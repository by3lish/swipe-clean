import 'dart:collection';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:photo_manager/photo_manager.dart';

/// Snapshot of persisted kept and trashed asset IDs.
class PersistedReviewState {
  final Set<String> keptIds;
  final Set<String> trashedIds;

  const PersistedReviewState({
    required this.keptIds,
    required this.trashedIds,
  });
}

/// Result of resolving persisted IDs against the device photo library.
class ValidatedIdsResult {
  final List<AssetEntity> resolvedEntities;
  final Set<String> missingIds;

  const ValidatedIdsResult({
    required this.resolvedEntities,
    required this.missingIds,
  });
}

/// Persists kept and trash asset identifiers in the app sandbox directory.
class GalleryStorage {
  static const String _keptFileName = 'kept_ids.txt';
  static const String _trashFileName = 'trash_ids.txt';

  final Directory? _overrideDocsDir;
  Directory? _cachedDocsDir;

  GalleryStorage({Directory? documentsDirectory})
      : _overrideDocsDir = documentsDirectory;

  Directory _getSandboxDocumentsDir() {
    final Directory? override = _overrideDocsDir;
    if (override != null) {
      if (!override.existsSync()) {
        override.createSync(recursive: true);
      }
      return override;
    }

    final Directory? cached = _cachedDocsDir;
    if (cached != null && cached.existsSync()) {
      return cached;
    }

    final String? home = Platform.environment['HOME'];
    final String baseRoot =
        (home != null && home.isNotEmpty) ? '$home/Documents' : Directory.systemTemp.path;
    final Directory docsDir = Directory(baseRoot);
    if (!docsDir.existsSync()) {
      docsDir.createSync(recursive: true);
    }
    _cachedDocsDir = docsDir;
    return docsDir;
  }

  File get _keptFile => File('${_getSandboxDocumentsDir().path}/$_keptFileName');
  File get _trashFile => File('${_getSandboxDocumentsDir().path}/$_trashFileName');

  /// Loads persisted IDs synchronously and deduplicates overlapping entries.
  PersistedReviewState loadSync() {
    final LinkedHashSet<String> keptIds = LinkedHashSet<String>();
    final LinkedHashSet<String> trashedIds = LinkedHashSet<String>();

    try {
      if (_keptFile.existsSync()) {
        for (final String line in _keptFile.readAsLinesSync()) {
          final String trimmed = line.trim();
          if (trimmed.isNotEmpty) {
            keptIds.add(trimmed);
          }
        }
      }
      if (_trashFile.existsSync()) {
        for (final String line in _trashFile.readAsLinesSync()) {
          final String trimmed = line.trim();
          if (trimmed.isNotEmpty) {
            trashedIds.add(trimmed);
          }
        }
      }
    } catch (e) {
      debugPrint('SwipeClean: Failed loading persisted state: $e');
    }

    // Ensure no asset resides in both states; trash takes precedence.
    keptIds.removeAll(trashedIds);

    return PersistedReviewState(
      keptIds: keptIds,
      trashedIds: trashedIds,
    );
  }

  /// Atomically writes kept and trashed IDs to disk.
  void saveSync({
    required Set<String> keptIds,
    required Set<String> trashedIds,
  }) {
    _writeAtomicallySync(_keptFile, keptIds.join('\n'));
    _writeAtomicallySync(_trashFile, trashedIds.join('\n'));
  }

  void _writeAtomicallySync(File target, String content) {
    final File tempFile = File('${target.path}.tmp');
    try {
      tempFile.writeAsStringSync(content, flush: true);
      if (target.existsSync()) {
        // Rename atomically replaces on POSIX/iOS; delete fallback handles edge cases.
        try {
          tempFile.renameSync(target.path);
          return;
        } catch (_) {
          target.writeAsStringSync(content, flush: true);
          if (tempFile.existsSync()) {
            tempFile.deleteSync();
          }
          return;
        }
      }
      tempFile.renameSync(target.path);
    } catch (e) {
      debugPrint('SwipeClean: Failed saving ${target.path}: $e');
      try {
        if (tempFile.existsSync()) {
          tempFile.deleteSync();
        }
      } catch (_) {}
    }
  }

  /// Resolves a collection of IDs against [AssetEntity.fromId] in bounded batches.
  Future<ValidatedIdsResult> validateIds(
    Iterable<String> ids, {
    int batchSize = 24,
  }) async {
    final List<String> idList = ids.toList(growable: false);
    if (idList.isEmpty) {
      return const ValidatedIdsResult(
        resolvedEntities: <AssetEntity>[],
        missingIds: <String>{},
      );
    }

    final List<AssetEntity> resolved = <AssetEntity>[];
    final Set<String> missing = <String>{};

    for (int offset = 0; offset < idList.length; offset += batchSize) {
      final int end =
          (offset + batchSize) > idList.length ? idList.length : offset + batchSize;
      final List<String> chunk = idList.sublist(offset, end);

      final List<MapEntry<String, AssetEntity?>> results = await Future.wait(
        chunk.map((String id) async {
          try {
            final AssetEntity? entity = await AssetEntity.fromId(id);
            return MapEntry<String, AssetEntity?>(id, entity);
          } catch (e) {
            debugPrint('SwipeClean: Asset lookup failed for $id: $e');
            return MapEntry<String, AssetEntity?>(id, null);
          }
        }),
      );

      for (final MapEntry<String, AssetEntity?> entry in results) {
        if (entry.value != null) {
          resolved.add(entry.value!);
        } else {
          missing.add(entry.key);
        }
      }
    }

    return ValidatedIdsResult(
      resolvedEntities: resolved,
      missingIds: missing,
    );
  }
}
