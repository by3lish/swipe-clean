import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:photo_manager/photo_manager.dart';

import '../models/gallery_models.dart';
import '../services/thumbnail_cache.dart';
import '../theme/app_theme.dart';
import 'glass_widgets.dart';

/// Modal bottom sheet for reviewing kept items, trashing mistakes, or re-queuing.
class KeptReviewSheet extends StatefulWidget {
  final Set<String> keptIds;
  final Map<String, AssetEntity> entityCache;
  final ThumbnailCacheService thumbnailCache;
  final Future<bool> Function(String id, AssetEntity? resolved) onMoveToTrash;
  final Future<bool> Function(String id, AssetEntity? resolved) onReturnToDeck;
  final Future<void> Function() onResetAll;

  const KeptReviewSheet({
    super.key,
    required this.keptIds,
    required this.entityCache,
    required this.thumbnailCache,
    required this.onMoveToTrash,
    required this.onReturnToDeck,
    required this.onResetAll,
  });

  @override
  State<KeptReviewSheet> createState() => _KeptReviewSheetState();
}

class _KeptReviewSheetState extends State<KeptReviewSheet> {
  late final List<String> _displayIds;
  final Set<String> _busyIds = <String>{};
  bool _isResetting = false;

  @override
  void initState() {
    super.initState();
    _displayIds = widget.keptIds.toList().reversed.toList();
  }

  Future<void> _handleTapMoveToTrash(String id) async {
    if (_busyIds.contains(id) || _isResetting) return;
    setState(() => _busyIds.add(id));
    HapticFeedback.selectionClick();

    try {
      final AssetEntity? entity =
          widget.entityCache[id] ?? await AssetEntity.fromId(id);
      if (!mounted) return;
      if (entity != null) {
        widget.entityCache[id] = entity;
      }

      final bool moved = await widget.onMoveToTrash(id, entity);
      if (!mounted) return;

      if (moved) {
        setState(() {
          _displayIds.remove(id);
        });
        if (_displayIds.isEmpty) {
          Navigator.of(context).pop();
        }
      }
    } finally {
      if (mounted) {
        setState(() => _busyIds.remove(id));
      }
    }
  }

  Future<void> _handleLongPressReturnToDeck(String id) async {
    if (_busyIds.contains(id) || _isResetting) return;
    setState(() => _busyIds.add(id));
    HapticFeedback.heavyImpact();

    try {
      final AssetEntity? entity =
          widget.entityCache[id] ?? await AssetEntity.fromId(id);
      if (!mounted) return;
      if (entity != null) {
        widget.entityCache[id] = entity;
      }

      final bool returned = await widget.onReturnToDeck(id, entity);
      if (!mounted) return;

      if (returned) {
        Navigator.of(context).pop();
      } else {
        setState(() => _displayIds.remove(id));
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Item is no longer available in your photo library.'),
          ),
        );
        if (_displayIds.isEmpty) {
          Navigator.of(context).pop();
        }
      }
    } finally {
      if (mounted) {
        setState(() => _busyIds.remove(id));
      }
    }
  }

  Future<void> _confirmResetAll() async {
    if (_isResetting) return;
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) {
        return AlertDialog(
          backgroundColor: AppTheme.obsidianElevated,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(22),
            side: BorderSide(color: Colors.white.withAlpha(24)),
          ),
          title: const Text('Reset Kept History?'),
          content: Text(
            'This will clear ${_displayIds.length} kept '
            '${_displayIds.length == 1 ? 'item' : 'items'} so they appear in '
            'your review deck again. Nothing is deleted from your device.',
            style: TextStyle(color: Colors.white.withAlpha(190)),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: AppTheme.warningAccent,
                foregroundColor: Colors.black,
              ),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Reset All'),
            ),
          ],
        );
      },
    );

    if (confirmed != true || !mounted) return;
    setState(() => _isResetting = true);
    await widget.onResetAll();
    if (!mounted) return;
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppTheme.obsidianSurface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        border: Border(
          top: BorderSide(color: Colors.white.withAlpha(28), width: 1),
        ),
      ),
      child: DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.76,
        minChildSize: 0.45,
        maxChildSize: 0.93,
        builder: (BuildContext context, ScrollController scrollController) {
          return Column(
            children: <Widget>[
              const SizedBox(height: 12),
              Container(
                width: 42,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.white.withAlpha(55),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 12, 10),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            'Kept Items (${_displayIds.length})',
                            style: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'Tap to move to Trash • Hold to re-swipe',
                            style: TextStyle(
                              fontSize: 12,
                              color: Colors.white.withAlpha(140),
                            ),
                          ),
                        ],
                      ),
                    ),
                    TextButton.icon(
                      style: TextButton.styleFrom(
                        foregroundColor: AppTheme.warningAccent,
                      ),
                      onPressed: _isResetting ? null : _confirmResetAll,
                      icon: const Icon(Icons.refresh_rounded, size: 18),
                      label: const Text('Reset All'),
                    ),
                  ],
                ),
              ),
              Divider(color: Colors.white.withAlpha(20), height: 1),
              Expanded(
                child: GridView.builder(
                  controller: scrollController,
                  padding: const EdgeInsets.all(12),
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 3,
                    crossAxisSpacing: 8,
                    mainAxisSpacing: 8,
                  ),
                  itemCount: _displayIds.length,
                  itemBuilder: (BuildContext context, int index) {
                    final String id = _displayIds[index];
                    final AssetEntity? entity = widget.entityCache[id];
                    final bool isBusy = _busyIds.contains(id);

                    return GestureDetector(
                      key: ValueKey<String>('kept:$id'),
                      onTap: () => _handleTapMoveToTrash(id),
                      onLongPress: () => _handleLongPressReturnToDeck(id),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: Stack(
                          fit: StackFit.expand,
                          children: <Widget>[
                            CachedGridThumbnail(
                              key: ValueKey<String>('kept-thumb:$id'),
                              assetId: id,
                              initialEntity: entity,
                              thumbnailCache: widget.thumbnailCache,
                              onEntityResolved: (AssetEntity resolved) {
                                widget.entityCache[id] = resolved;
                                if (mounted) {
                                  setState(() {});
                                }
                              },
                            ),
                            if (entity != null)
                              Positioned(
                                bottom: 6,
                                left: 6,
                                child: MediaTypeBadge(
                                  asset: entity,
                                  compact: true,
                                ),
                              ),
                            Positioned(
                              top: 6,
                              right: 6,
                              child: Container(
                                padding: const EdgeInsets.all(5),
                                decoration: BoxDecoration(
                                  color: Colors.black.withAlpha(170),
                                  shape: BoxShape.circle,
                                ),
                                child: isBusy
                                    ? const SizedBox(
                                        width: 14,
                                        height: 14,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 1.8,
                                        ),
                                      )
                                    : const Icon(
                                        Icons.delete_outline_rounded,
                                        size: 15,
                                        color: AppTheme.trashAccent,
                                      ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Modal bottom sheet for inspecting queued deletions and confirming batch delete.
class TrashReviewSheet extends StatefulWidget {
  final List<AssetEntity> trashQueue;
  final ThumbnailCacheService thumbnailCache;
  final void Function(AssetEntity asset) onRestoreOne;
  final void Function() onKeepAll;
  final Future<List<String>?> Function(List<AssetEntity> targets)
      onExecuteBatchDelete;

  const TrashReviewSheet({
    super.key,
    required this.trashQueue,
    required this.thumbnailCache,
    required this.onRestoreOne,
    required this.onKeepAll,
    required this.onExecuteBatchDelete,
  });

  @override
  State<TrashReviewSheet> createState() => _TrashReviewSheetState();
}

class _TrashReviewSheetState extends State<TrashReviewSheet> {
  late final List<AssetEntity> _localQueue;
  bool _isDeleting = false;

  @override
  void initState() {
    super.initState();
    _localQueue = List<AssetEntity>.from(widget.trashQueue);
  }

  void _handleRestoreSingle(AssetEntity asset) {
    if (_isDeleting) return;
    HapticFeedback.selectionClick();
    widget.onRestoreOne(asset);
    setState(() {
      _localQueue.removeWhere((AssetEntity e) => e.id == asset.id);
    });
    if (_localQueue.isEmpty && mounted) {
      Navigator.of(context).pop();
    }
  }

  void _handleKeepAll() {
    if (_isDeleting) return;
    HapticFeedback.lightImpact();
    widget.onKeepAll();
    if (mounted) {
      Navigator.of(context).pop();
    }
  }

  Future<void> _handleConfirmAndDelete() async {
    if (_localQueue.isEmpty || _isDeleting) return;

    final DeletionSummary summary = DeletionSummary.fromAssets(_localQueue);
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) {
        return AlertDialog(
          backgroundColor: AppTheme.obsidianElevated,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(22),
            side: BorderSide(color: Colors.white.withAlpha(24)),
          ),
          title: Text('Delete ${summary.describeItems()}?'),
          content: Text(
            'Apple Photos will ask for final confirmation and move '
            '${summary.totalCount == 1 ? 'this item' : 'these items'} to your '
            'Recently Deleted album.',
            style: TextStyle(color: Colors.white.withAlpha(190)),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: AppTheme.trashAccent,
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              icon: const Icon(Icons.delete_forever_rounded, size: 18),
              label: const Text('Continue'),
            ),
          ],
        );
      },
    );

    if (confirmed != true || !mounted) return;

    setState(() => _isDeleting = true);
    final List<AssetEntity> targets = List<AssetEntity>.from(_localQueue);

    try {
      final List<String>? deletedIds =
          await widget.onExecuteBatchDelete(targets);
      if (!mounted) return;

      if (deletedIds != null && deletedIds.isNotEmpty) {
        final Set<String> deletedSet = deletedIds.toSet();
        setState(() {
          _localQueue.removeWhere((AssetEntity e) => deletedSet.contains(e.id));
        });
        if (_localQueue.isEmpty) {
          Navigator.of(context).pop();
        }
      }
    } finally {
      if (mounted) {
        setState(() => _isDeleting = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final DeletionSummary summary = DeletionSummary.fromAssets(_localQueue);

    return Container(
      decoration: BoxDecoration(
        color: AppTheme.obsidianSurface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        border: Border(
          top: BorderSide(color: Colors.white.withAlpha(28), width: 1),
        ),
      ),
      child: DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.74,
        minChildSize: 0.45,
        maxChildSize: 0.93,
        builder: (BuildContext context, ScrollController scrollController) {
          return Column(
            children: <Widget>[
              const SizedBox(height: 12),
              Container(
                width: 42,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.white.withAlpha(55),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 12, 10),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            'Trash Queue (${_localQueue.length})',
                            style: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'Tap any item to restore and keep it',
                            style: TextStyle(
                              fontSize: 12,
                              color: Colors.white.withAlpha(140),
                            ),
                          ),
                        ],
                      ),
                    ),
                    TextButton.icon(
                      style: TextButton.styleFrom(
                        foregroundColor: AppTheme.keepAccent,
                      ),
                      onPressed: _isDeleting ? null : _handleKeepAll,
                      icon: const Icon(Icons.restore_rounded, size: 18),
                      label: const Text('Keep All'),
                    ),
                  ],
                ),
              ),
              Divider(color: Colors.white.withAlpha(20), height: 1),
              Expanded(
                child: GridView.builder(
                  controller: scrollController,
                  padding: const EdgeInsets.all(12),
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 3,
                    crossAxisSpacing: 8,
                    mainAxisSpacing: 8,
                  ),
                  itemCount: _localQueue.length,
                  itemBuilder: (BuildContext context, int index) {
                    final AssetEntity asset = _localQueue[index];
                    return GestureDetector(
                      key: ValueKey<String>('trash:${asset.id}'),
                      onTap: () => _handleRestoreSingle(asset),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: Stack(
                          fit: StackFit.expand,
                          children: <Widget>[
                            CachedGridThumbnail(
                              key: ValueKey<String>('trash-thumb:${asset.id}'),
                              assetId: asset.id,
                              initialEntity: asset,
                              thumbnailCache: widget.thumbnailCache,
                            ),
                            Positioned(
                              bottom: 6,
                              left: 6,
                              child: MediaTypeBadge(
                                asset: asset,
                                compact: true,
                              ),
                            ),
                            Positioned(
                              top: 6,
                              right: 6,
                              child: Container(
                                padding: const EdgeInsets.all(5),
                                decoration: BoxDecoration(
                                  color: Colors.black.withAlpha(170),
                                  shape: BoxShape.circle,
                                ),
                                child: const Icon(
                                  Icons.undo_rounded,
                                  size: 15,
                                  color: AppTheme.keepAccent,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
              SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                  child: SizedBox(
                    width: double.infinity,
                    height: 54,
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: AppTheme.trashAccent,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                      ),
                      onPressed: _isDeleting ? null : _handleConfirmAndDelete,
                      icon: _isDeleting
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(Icons.delete_forever_rounded),
                      label: Text(
                        _isDeleting
                            ? 'Deleting...'
                            : 'Delete ${summary.describeItems()}',
                        style: const TextStyle(
                          fontSize: 15.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
