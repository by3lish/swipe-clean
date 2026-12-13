import 'dart:collection';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:photo_manager/photo_manager.dart';

import '../models/gallery_models.dart';
import '../services/gallery_storage.dart';
import '../services/thumbnail_cache.dart';
import '../theme/app_theme.dart';
import '../widgets/fullscreen_preview_page.dart';
import '../widgets/glass_widgets.dart';
import '../widgets/review_sheets.dart';
import '../widgets/swipe_deck.dart';

/// Main Swipe Clean experience combining dynamic dark glass chrome and spring physics.
class SwipeCleanerScreen extends StatefulWidget {
  const SwipeCleanerScreen({super.key});

  @override
  State<SwipeCleanerScreen> createState() => _SwipeCleanerScreenState();
}

class _SwipeCleanerScreenState extends State<SwipeCleanerScreen>
    with WidgetsBindingObserver {
  static const int _pageSize = 80;
  static const int _bufferTarget = 15;
  static const int _prefetchTrigger = 10;

  final GalleryStorage _storage = GalleryStorage();
  final ThumbnailCacheService _thumbnailCache = ThumbnailCacheService();
  final SwipeDeckController _deckController = SwipeDeckController();
  final ValueNotifier<double> _swipeProgressNotifier = ValueNotifier<double>(0);

  final List<AssetEntity> _assets = <AssetEntity>[];
  final List<AssetEntity> _trashQueue = <AssetEntity>[];
  final List<SwipeAction> _history = <SwipeAction>[];
  final Map<String, AssetEntity> _entityCache = <String, AssetEntity>{};
  final Set<String> _loadedIdsInAlbum = <String>{};

  final LinkedHashSet<String> _keptIds = LinkedHashSet<String>();
  final LinkedHashSet<String> _trashedIds = LinkedHashSet<String>();

  List<AlbumInfo> _albums = <AlbumInfo>[];
  AssetPathEntity? _currentAlbum;
  PermissionState? _permissionState;

  int _currentIndex = 0;
  int _currentPage = 0;
  int _albumLoadEpoch = 0;
  int _keptResetEpoch = 0;
  int _activeOverlayCount = 0;

  bool _isLoading = true;
  bool _isFetchingPage = false;
  bool _hasMore = true;
  bool _isResumingCheck = false;
  bool _isAppForeground = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initGallery();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _swipeProgressNotifier.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused) {
      if (_isAppForeground) {
        setState(() => _isAppForeground = false);
      }
      _saveStateToDiskSync();
    } else if (state == AppLifecycleState.resumed) {
      if (!_isAppForeground) {
        setState(() => _isAppForeground = true);
      }
      _handleAppResumed();
    }
  }

  void _saveStateToDiskSync() {
    _storage.saveSync(keptIds: _keptIds, trashedIds: _trashedIds);
  }

  // ---------------------------------------------------------------------------
  // Gallery Initialization, Permission Recovery & Pruning
  // ---------------------------------------------------------------------------

  Future<void> _initGallery() async {
    if (mounted && !_isLoading) {
      setState(() => _isLoading = true);
    }

    final PersistedReviewState persisted = _storage.loadSync();
    _keptIds
      ..clear()
      ..addAll(persisted.keptIds);
    _trashedIds
      ..clear()
      ..addAll(persisted.trashedIds);

    final PermissionState ps = await PhotoManager.requestPermissionExtend(
      requestOption: kGalleryPermissionOption,
    );
    if (!mounted) return;

    setState(() => _permissionState = ps);

    if (!ps.hasAccess) {
      setState(() => _isLoading = false);
      return;
    }

    await _restoreTrashQueueEntities();
    await _loadAlbumsAndFirstPage();
    _pruneMissingKeptIdsInBackground();
  }

  Future<void> _handleAppResumed() async {
    if (_isResumingCheck) return;
    _isResumingCheck = true;
    try {
      final PermissionState currentState =
          await PhotoManager.getPermissionState(
        requestOption: kGalleryPermissionOption,
      );
      if (!mounted) return;

      final bool hadAccess = _permissionState?.hasAccess ?? false;
      final bool nowHasAccess = currentState.hasAccess;
      final bool stateChanged = currentState != _permissionState;

      if (stateChanged) {
        setState(() => _permissionState = currentState);
      }

      if (!hadAccess && nowHasAccess) {
        setState(() => _isLoading = true);
        await _restoreTrashQueueEntities();
        await _loadAlbumsAndFirstPage();
        _pruneMissingKeptIdsInBackground();
      } else if (nowHasAccess && _albums.isEmpty) {
        setState(() => _isLoading = true);
        await _loadAlbumsAndFirstPage();
      }
    } finally {
      _isResumingCheck = false;
    }
  }

  Future<void> _openLimitedAccessPicker() async {
    HapticFeedback.selectionClick();
    await PhotoManager.presentLimited(type: kGalleryMediaRequestType);
    if (!mounted) return;
    setState(() => _isLoading = true);
    await _restoreTrashQueueEntities();
    await _loadAlbumsAndFirstPage(preferredAlbumId: _currentAlbum?.id);
  }

  Future<void> _restoreTrashQueueEntities() async {
    if (_trashedIds.isEmpty) return;
    final ValidatedIdsResult result = await _storage.validateIds(_trashedIds);
    if (!mounted) return;

    for (final AssetEntity entity in result.resolvedEntities) {
      _entityCache[entity.id] = entity;
      if (!_trashQueue.any((AssetEntity e) => e.id == entity.id)) {
        _trashQueue.add(entity);
      }
    }

    if (result.missingIds.isNotEmpty) {
      _trashedIds.removeAll(result.missingIds);
      _trashQueue.removeWhere(
        (AssetEntity e) => result.missingIds.contains(e.id),
      );
      _saveStateToDiskSync();
    }
  }

  /// Cleans up kept IDs that were deleted outside the app without delaying startup.
  Future<void> _pruneMissingKeptIdsInBackground() async {
    if (_keptIds.isEmpty) return;
    final int resetEpoch = _keptResetEpoch;
    final List<String> snapshot = _keptIds.toList(growable: false);
    final ValidatedIdsResult result = await _storage.validateIds(snapshot);

    if (!mounted || resetEpoch != _keptResetEpoch) return;

    for (final AssetEntity entity in result.resolvedEntities) {
      _entityCache[entity.id] = entity;
    }

    if (result.missingIds.isNotEmpty) {
      setState(() {
        _keptIds.removeAll(result.missingIds);
      });
      _saveStateToDiskSync();
    }
  }

  Future<List<AlbumInfo>> _fetchNonEmptyAlbums() async {
    final List<AssetPathEntity> rawAlbums = await PhotoManager.getAssetPathList(
      type: kGalleryMediaRequestType,
      onlyAll: false,
    );

    final List<AlbumInfo> nonEmpty = <AlbumInfo>[];
    for (final AssetPathEntity album in rawAlbums) {
      final int count = await album.assetCountAsync;
      if (count > 0) {
        nonEmpty.add(AlbumInfo(album: album, count: count));
      }
    }
    return nonEmpty;
  }

  Future<void> _loadAlbumsAndFirstPage({String? preferredAlbumId}) async {
    final List<AlbumInfo> albums = await _fetchNonEmptyAlbums();
    if (!mounted) return;

    if (albums.isEmpty) {
      setState(() {
        _albums = <AlbumInfo>[];
        _currentAlbum = null;
        _assets.clear();
        _loadedIdsInAlbum.clear();
        _currentIndex = 0;
        _hasMore = false;
        _isLoading = false;
      });
      return;
    }

    AlbumInfo selected = albums.first;
    if (preferredAlbumId != null) {
      for (final AlbumInfo info in albums) {
        if (info.album.id == preferredAlbumId) {
          selected = info;
          break;
        }
      }
    }

    _albums = albums;
    await _switchAlbum(selected.album, triggerHaptic: false);
  }

  Future<void> _refreshAlbumCounts() async {
    final List<AlbumInfo> updated = await _fetchNonEmptyAlbums();
    if (!mounted) return;

    AssetPathEntity? updatedCurrent;
    if (_currentAlbum != null) {
      for (final AlbumInfo info in updated) {
        if (info.album.id == _currentAlbum!.id) {
          updatedCurrent = info.album;
          break;
        }
      }
    }
    updatedCurrent ??= updated.isNotEmpty ? updated.first.album : null;

    setState(() {
      _albums = updated;
      _currentAlbum = updatedCurrent;
    });
  }

  Future<void> _switchAlbum(
    AssetPathEntity newAlbum, {
    bool triggerHaptic = true,
  }) async {
    if (triggerHaptic) {
      HapticFeedback.selectionClick();
    }

    _albumLoadEpoch++;
    _isFetchingPage = false;
    _swipeProgressNotifier.value = 0.0;

    setState(() {
      _currentAlbum = newAlbum;
      _assets.clear();
      _loadedIdsInAlbum.clear();
      _history.clear();
      _currentIndex = 0;
      _currentPage = 0;
      _hasMore = true;
      _isLoading = true;
    });

    await _loadNextPage();

    if (mounted) {
      setState(() => _isLoading = false);
    }
  }

  Future<void> _loadNextPage() async {
    final AssetPathEntity? album = _currentAlbum;
    if (album == null || !_hasMore || _isFetchingPage) return;

    final int epoch = _albumLoadEpoch;
    _isFetchingPage = true;

    try {
      while (_assets.length - _currentIndex < _bufferTarget && _hasMore) {
        if (!mounted || epoch != _albumLoadEpoch) return;

        final List<AssetEntity> pageAssets = await album.getAssetListPaged(
          page: _currentPage,
          size: _pageSize,
        );

        if (!mounted || epoch != _albumLoadEpoch) return;

        if (pageAssets.isEmpty) {
          _hasMore = false;
          break;
        }

        _currentPage++;
        if (pageAssets.length < _pageSize) {
          _hasMore = false;
        }

        final List<AssetEntity> newUnreviewed = <AssetEntity>[];
        for (final AssetEntity asset in pageAssets) {
          _entityCache[asset.id] = asset;
          if (_loadedIdsInAlbum.add(asset.id) &&
              !_keptIds.contains(asset.id) &&
              !_trashedIds.contains(asset.id)) {
            newUnreviewed.add(asset);
          }
        }

        if (newUnreviewed.isNotEmpty) {
          setState(() {
            _assets.addAll(newUnreviewed);
            if (_isLoading) {
              _isLoading = false;
            }
          });
          _preloadCardThumbnails(_currentIndex);
        }
      }
    } catch (e) {
      debugPrint('SwipeClean: Failed fetching album page: $e');
    } finally {
      if (epoch == _albumLoadEpoch) {
        _isFetchingPage = false;
        if (mounted && _isLoading) {
          setState(() => _isLoading = false);
        }
      }
    }
  }

  void _preloadCardThumbnails(int startIndex) {
    final int limit = startIndex + 4;
    for (int i = startIndex; i < limit && i < _assets.length; i++) {
      _thumbnailCache.loadThumbnail(_assets[i], ThumbnailTier.card);
    }
  }

  // ---------------------------------------------------------------------------
  // Swipe Commit, Undo & History Synchronization
  // ---------------------------------------------------------------------------

  void _onSwipeCommitted(AssetEntity asset, bool keep) {
    if (!mounted) return;
    if (_currentIndex >= _assets.length || _assets[_currentIndex].id != asset.id) {
      return;
    }

    _entityCache[asset.id] = asset;

    setState(() {
      _history.add(SwipeAction(asset: asset, markedForDeletion: !keep));
      if (keep) {
        _trashedIds.remove(asset.id);
        _trashQueue.removeWhere((AssetEntity e) => e.id == asset.id);
        // Re-insert so the most recently kept ID stays at the end.
        _keptIds.remove(asset.id);
        _keptIds.add(asset.id);
      } else {
        _keptIds.remove(asset.id);
        _trashedIds.add(asset.id);
        if (!_trashQueue.any((AssetEntity e) => e.id == asset.id)) {
          _trashQueue.add(asset);
        }
      }
      _currentIndex++;
    });

    _saveStateToDiskSync();
    _preloadCardThumbnails(_currentIndex);

    if (_assets.length - _currentIndex <= _prefetchTrigger) {
      _loadNextPage();
    }
  }

  void _undoLastSwipe() {
    if (_history.isEmpty) return;

    HapticFeedback.selectionClick();
    final SwipeAction lastAction = _history.removeLast();
    final AssetEntity asset = lastAction.asset;

    setState(() {
      _keptIds.remove(asset.id);
      _trashedIds.remove(asset.id);
      _trashQueue.removeWhere((AssetEntity e) => e.id == asset.id);

      _removeAssetOccurrencesAndAdjustIndex(asset.id);
      final int insertAt = _currentIndex.clamp(0, _assets.length);
      _assets.insert(insertAt, asset);
      _currentIndex = insertAt;
    });

    _saveStateToDiskSync();
    _preloadCardThumbnails(_currentIndex);
  }

  /// Removes any occurrences of [assetId] from [_assets] while keeping [_currentIndex] valid.
  void _removeAssetOccurrencesAndAdjustIndex(String assetId) {
    for (int i = _assets.length - 1; i >= 0; i--) {
      if (_assets[i].id == assetId) {
        _assets.removeAt(i);
        if (i < _currentIndex) {
          _currentIndex--;
        }
      }
    }
    _currentIndex = _currentIndex.clamp(0, _assets.length);
  }

  void _updateHistoryDisposition(String assetId, {required bool markedForDeletion}) {
    for (int i = _history.length - 1; i >= 0; i--) {
      if (_history[i].asset.id == assetId) {
        _history[i] =
            _history[i].copyWith(markedForDeletion: markedForDeletion);
      }
    }
  }

  // ---------------------------------------------------------------------------
  // Fullscreen Preview & Review Sheets
  // ---------------------------------------------------------------------------

  Future<void> _openFullscreenPreview(AssetEntity asset) async {
    HapticFeedback.selectionClick();
    setState(() => _activeOverlayCount++);

    FullscreenPreviewResult? result;
    try {
      result = await Navigator.of(context).push<FullscreenPreviewResult>(
        PageRouteBuilder<FullscreenPreviewResult>(
          opaque: false,
          transitionDuration: const Duration(milliseconds: 220),
          reverseTransitionDuration: const Duration(milliseconds: 180),
          pageBuilder: (BuildContext context, Animation<double> animation, _) {
            return FadeTransition(
              opacity: animation,
              child: FullscreenPreviewPage(
                asset: asset,
                thumbnailCache: _thumbnailCache,
              ),
            );
          },
        ),
      );
    } finally {
      if (mounted) {
        setState(() {
          _activeOverlayCount = (_activeOverlayCount - 1).clamp(0, 99);
        });
      }
    }

    if (!mounted || result == null || result == FullscreenPreviewResult.none) {
      return;
    }

    if (result == FullscreenPreviewResult.keep) {
      _deckController.triggerSwipe(keep: true);
    } else if (result == FullscreenPreviewResult.trash) {
      _deckController.triggerSwipe(keep: false);
    }
  }

  void _showKeptReviewSheet() {
    if (_keptIds.isEmpty) return;
    HapticFeedback.mediumImpact();
    setState(() => _activeOverlayCount++);

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (BuildContext sheetContext) {
        return KeptReviewSheet(
          keptIds: _keptIds,
          entityCache: _entityCache,
          thumbnailCache: _thumbnailCache,
          onMoveToTrash: (String id, AssetEntity? resolved) async {
            if (!mounted) return false;
            setState(() {
              _keptIds.remove(id);
              if (resolved != null) {
                _entityCache[id] = resolved;
                _trashedIds.add(id);
                if (!_trashQueue.any((AssetEntity e) => e.id == id)) {
                  _trashQueue.add(resolved);
                }
                _updateHistoryDisposition(id, markedForDeletion: true);
              } else {
                _history.removeWhere((SwipeAction h) => h.asset.id == id);
                _removeAssetOccurrencesAndAdjustIndex(id);
              }
            });
            _saveStateToDiskSync();
            return true;
          },
          onReturnToDeck: (String id, AssetEntity? resolved) async {
            if (!mounted) return false;
            if (resolved == null) {
              setState(() {
                _keptIds.remove(id);
                _history.removeWhere((SwipeAction h) => h.asset.id == id);
                _removeAssetOccurrencesAndAdjustIndex(id);
              });
              _saveStateToDiskSync();
              return false;
            }

            setState(() {
              _keptIds.remove(id);
              _history.removeWhere((SwipeAction h) => h.asset.id == id);
              _removeAssetOccurrencesAndAdjustIndex(id);
              final int insertAt = _currentIndex.clamp(0, _assets.length);
              _assets.insert(insertAt, resolved);
              _currentIndex = insertAt;
            });
            _saveStateToDiskSync();
            _preloadCardThumbnails(_currentIndex);
            return true;
          },
          onResetAll: () async {
            if (!mounted) return;
            _keptResetEpoch++;
            setState(() {
              _keptIds.clear();
            });
            _saveStateToDiskSync();
            if (_currentAlbum != null) {
              await _switchAlbum(_currentAlbum!, triggerHaptic: false);
            }
          },
        );
      },
    ).whenComplete(() {
      if (mounted) {
        setState(() {
          _activeOverlayCount = (_activeOverlayCount - 1).clamp(0, 99);
        });
      }
    });
  }

  void _showTrashReviewSheet() {
    if (_trashQueue.isEmpty) return;
    HapticFeedback.mediumImpact();
    setState(() => _activeOverlayCount++);

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (BuildContext sheetContext) {
        return TrashReviewSheet(
          trashQueue: _trashQueue,
          thumbnailCache: _thumbnailCache,
          onRestoreOne: (AssetEntity asset) {
            if (!mounted) return;
            setState(() {
              _trashedIds.remove(asset.id);
              _trashQueue.removeWhere((AssetEntity e) => e.id == asset.id);
              _keptIds.remove(asset.id);
              _keptIds.add(asset.id);
              _updateHistoryDisposition(asset.id, markedForDeletion: false);
            });
            _saveStateToDiskSync();
          },
          onKeepAll: () {
            if (!mounted) return;
            setState(() {
              for (final AssetEntity asset in _trashQueue) {
                _trashedIds.remove(asset.id);
                _keptIds.remove(asset.id);
                _keptIds.add(asset.id);
                _updateHistoryDisposition(asset.id, markedForDeletion: false);
              }
              _trashQueue.clear();
            });
            _saveStateToDiskSync();
          },
          onExecuteBatchDelete: _commitTrashDeletion,
        );
      },
    ).whenComplete(() {
      if (mounted) {
        setState(() {
          _activeOverlayCount = (_activeOverlayCount - 1).clamp(0, 99);
        });
      }
    });
  }

  Future<List<String>?> _commitTrashDeletion(List<AssetEntity> targets) async {
    if (targets.isEmpty) return null;
    final List<String> idsToDelete =
        targets.map((AssetEntity e) => e.id).toList(growable: false);

    try {
      final List<String> deletedIds =
          await PhotoManager.editor.deleteWithIds(idsToDelete);

      if (!mounted) return deletedIds;

      if (deletedIds.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Deletion cancelled. Trash queue was preserved.'),
          ),
        );
        return deletedIds;
      }

      HapticFeedback.mediumImpact();
      final Set<String> deletedSet = deletedIds.toSet();

      setState(() {
        _trashedIds.removeAll(deletedSet);
        _keptIds.removeAll(deletedSet);
        _trashQueue.removeWhere((AssetEntity e) => deletedSet.contains(e.id));
        _history.removeWhere(
          (SwipeAction h) => deletedSet.contains(h.asset.id),
        );
        _loadedIdsInAlbum.removeAll(deletedSet);
        for (final String id in deletedSet) {
          _entityCache.remove(id);
          _thumbnailCache.removeAsset(id);
          _removeAssetOccurrencesAndAdjustIndex(id);
        }
      });

      _saveStateToDiskSync();
      await _refreshAlbumCounts();

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Moved ${deletedIds.length} '
              '${deletedIds.length == 1 ? 'item' : 'items'} to Recently Deleted',
            ),
          ),
        );
      }

      return deletedIds;
    } catch (e) {
      debugPrint('SwipeClean: Batch deletion failed: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Could not delete items. Check photo permissions and try again.',
            ),
          ),
        );
      }
      return null;
    }
  }

  // ---------------------------------------------------------------------------
  // UI Builders
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.obsidianBackground,
      body: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          _buildReactiveAmbientBackdrop(),
          SafeArea(
            child: Column(
              children: <Widget>[
                _buildTopBar(),
                Expanded(child: _buildBody()),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildReactiveAmbientBackdrop() {
    return IgnorePointer(
      child: ValueListenableBuilder<double>(
        valueListenable: _swipeProgressNotifier,
        builder: (BuildContext context, double progress, _) {
          final double absProgress = progress.abs();
          final Color directionalColor = progress >= 0
              ? AppTheme.keepAccent
              : AppTheme.trashAccent;

          return Stack(
            fit: StackFit.expand,
            children: <Widget>[
              // Subtle ambient top-center indigo aura
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    center: const Alignment(0.0, -0.65),
                    radius: 1.15,
                    colors: <Color>[
                      const Color(0xFF1F2442).withAlpha(110),
                      AppTheme.obsidianBackground,
                    ],
                  ),
                ),
              ),
              // Swipe-reactive directional glow behind card stack
              if (absProgress > 0.03)
                DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: RadialGradient(
                      center: Alignment(progress * 0.55, 0.0),
                      radius: 0.95,
                      colors: <Color>[
                        directionalColor.withAlpha((absProgress * 70).round()),
                        Colors.transparent,
                      ],
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildTopBar() {
    final bool isLimited = _permissionState == PermissionState.limited;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 6),
      child: Row(
        children: <Widget>[
          Flexible(
            child: _buildAlbumDropdown(),
          ),
          const SizedBox(width: 8),
          if (isLimited)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: Tooltip(
                message: 'Manage limited photo selection',
                child: GlassSurface(
                  borderRadius: 999,
                  backgroundAlpha: 165,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(999),
                    onTap: _openLimitedAccessPicker,
                    child: const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                      child: Icon(
                        Icons.add_photo_alternate_outlined,
                        size: 18,
                        color: AppTheme.warningAccent,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          if (_keptIds.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: _TopCounterPill(
                icon: Icons.favorite_rounded,
                count: _keptIds.length,
                accentColor: AppTheme.keepAccent,
                onTap: _showKeptReviewSheet,
              ),
            ),
          if (_trashQueue.isNotEmpty)
            _TopCounterPill(
              icon: Icons.delete_outline_rounded,
              count: _trashQueue.length,
              accentColor: AppTheme.trashAccent,
              onTap: _showTrashReviewSheet,
            ),
        ],
      ),
    );
  }

  Widget _buildAlbumDropdown() {
    if (_albums.isEmpty || _currentAlbum == null) {
      return GlassSurface(
        borderRadius: 999,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        child: const Text(
          'Swipe Clean',
          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
        ),
      );
    }

    final String progressText = _assets.isEmpty
        ? '0 left'
        : '${_currentIndex + 1} / ${_assets.length}${_hasMore ? '+' : ''}';

    return PopupMenuButton<AssetPathEntity>(
      onSelected: (AssetPathEntity selected) => _switchAlbum(selected),
      color: AppTheme.obsidianElevated,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: Colors.white.withAlpha(24)),
      ),
      itemBuilder: (BuildContext context) {
        return _albums.map((AlbumInfo info) {
          final bool isSelected = info.album.id == _currentAlbum?.id;
          return PopupMenuItem<AssetPathEntity>(
            value: info.album,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: <Widget>[
                Flexible(
                  child: Text(
                    info.album.name,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontWeight:
                          isSelected ? FontWeight.w700 : FontWeight.normal,
                      color: isSelected ? AppTheme.keepAccent : Colors.white,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Text(
                  '${info.count}',
                  style: TextStyle(
                    color: Colors.white.withAlpha(140),
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          );
        }).toList();
      },
      child: GlassSurface(
        borderRadius: 999,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Flexible(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Flexible(
                        child: Text(
                          _currentAlbum!.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      const SizedBox(width: 3),
                      const Icon(Icons.keyboard_arrow_down_rounded, size: 18),
                    ],
                  ),
                  Text(
                    progressText,
                    style: TextStyle(
                      fontSize: 11,
                      color: Colors.white.withAlpha(145),
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBody() {
    if (_isLoading) {
      return Center(
        child: GlassSurface(
          borderRadius: 24,
          padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              const CircularProgressIndicator(strokeWidth: 2.4),
              const SizedBox(height: 16),
              Text(
                'Loading library...',
                style: TextStyle(
                  color: Colors.white.withAlpha(200),
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      );
    }

    final bool hasAccess = _permissionState?.hasAccess ?? false;
    if (!hasAccess) {
      return _buildPermissionDeniedState();
    }

    if (_albums.isEmpty) {
      return _buildEmptyLibraryState();
    }

    if (_currentIndex >= _assets.length) {
      return _buildCaughtUpState();
    }

    final List<AssetEntity> visibleSlice =
        _assets.sublist(_currentIndex, (_currentIndex + 3).clamp(0, _assets.length));

    return Column(
      children: <Widget>[
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: SwipeDeck(
              visibleAssets: visibleSlice,
              thumbnailCache: _thumbnailCache,
              swipeProgressNotifier: _swipeProgressNotifier,
              controller: _deckController,
              pauseActiveVideo: !_isAppForeground || _activeOverlayCount > 0,
              onSwipeCommitted: _onSwipeCommitted,
              onInspectAsset: _openFullscreenPreview,
            ),
          ),
        ),
        _buildBottomActionDock(),
      ],
    );
  }

  Widget _buildPermissionDeniedState() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: GlassSurface(
          borderRadius: 28,
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: AppTheme.trashAccent.withAlpha(32),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.photo_library_outlined,
                  size: 36,
                  color: AppTheme.trashAccent,
                ),
              ),
              const SizedBox(height: 18),
              const Text(
                'Photo Library Access Required',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              Text(
                'Allow access to your photos and videos in iOS Settings so '
                'Swipe Clean can display albums and clean up unwanted media.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13.5,
                  color: Colors.white.withAlpha(170),
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 22),
              FilledButton.icon(
                onPressed: () => PhotoManager.openSetting(),
                icon: const Icon(Icons.settings_rounded, size: 18),
                label: const Text('Open iOS Settings'),
              ),
              const SizedBox(height: 10),
              TextButton(
                onPressed: _initGallery,
                child: const Text('Check Access Again'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildEmptyLibraryState() {
    final bool isLimited = _permissionState == PermissionState.limited;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: GlassSurface(
          borderRadius: 28,
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(
                Icons.collections_outlined,
                size: 48,
                color: Colors.white.withAlpha(180),
              ),
              const SizedBox(height: 16),
              Text(
                isLimited ? 'No Selected Items' : 'No Photos or Videos Found',
                textAlign: TextAlign.center,
                style:
                    const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              Text(
                isLimited
                    ? 'You granted limited access without selecting items yet. '
                        'Choose photos and videos to start reviewing.'
                    : 'Your accessible library does not contain any photos or videos.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13.5,
                  color: Colors.white.withAlpha(165),
                  height: 1.4,
                ),
              ),
              if (isLimited) ...<Widget>[
                const SizedBox(height: 20),
                FilledButton.icon(
                  onPressed: _openLimitedAccessPicker,
                  icon: const Icon(Icons.add_photo_alternate_rounded, size: 18),
                  label: const Text('Select Photos & Videos'),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCaughtUpState() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: GlassSurface(
          borderRadius: 28,
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: AppTheme.keepAccent.withAlpha(32),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.check_rounded,
                  size: 40,
                  color: AppTheme.keepAccent,
                ),
              ),
              const SizedBox(height: 18),
              Text(
                'All caught up in ${_currentAlbum?.name ?? "this album"}!',
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 19,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'Review your queued deletions or switch to another album.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13.5,
                  color: Colors.white.withAlpha(160),
                ),
              ),
              const SizedBox(height: 22),
              if (_trashQueue.isNotEmpty) ...<Widget>[
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: AppTheme.trashAccent,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                    ),
                    onPressed: _showTrashReviewSheet,
                    icon: const Icon(Icons.delete_sweep_rounded),
                    label: Text('Review & Delete (${_trashQueue.length})'),
                  ),
                ),
                const SizedBox(height: 10),
              ],
              if (_keptIds.isNotEmpty) ...<Widget>[
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      side: BorderSide(color: Colors.white.withAlpha(38)),
                      padding: const EdgeInsets.symmetric(vertical: 13),
                    ),
                    onPressed: _showKeptReviewSheet,
                    icon: const Icon(
                      Icons.favorite_border_rounded,
                      size: 18,
                      color: AppTheme.keepAccent,
                    ),
                    label: Text('Review Kept (${_keptIds.length})'),
                  ),
                ),
                const SizedBox(height: 10),
              ],
              if (_history.isNotEmpty)
                TextButton.icon(
                  onPressed: _undoLastSwipe,
                  icon: const Icon(Icons.undo_rounded, size: 18),
                  label: const Text('Undo Last Swipe'),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBottomActionDock() {
    final bool canUndo = _history.isNotEmpty;

    return Padding(
      padding: const EdgeInsets.fromLTRB(28, 4, 28, 16),
      child: GlassSurface(
        borderRadius: 999,
        backgroundAlpha: 175,
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            _DockActionButton(
              icon: Icons.close_rounded,
              color: AppTheme.trashAccent,
              size: 58,
              iconSize: 28,
              tooltip: 'Move to Trash',
              onPressed: () => _deckController.triggerSwipe(keep: false),
            ),
            const SizedBox(width: 18),
            _DockActionButton(
              icon: Icons.undo_rounded,
              color: AppTheme.undoAccent,
              size: 46,
              iconSize: 21,
              tooltip: 'Undo last swipe',
              onPressed: canUndo ? _undoLastSwipe : null,
            ),
            const SizedBox(width: 18),
            _DockActionButton(
              icon: Icons.favorite_rounded,
              color: AppTheme.keepAccent,
              size: 58,
              iconSize: 27,
              tooltip: 'Keep',
              onPressed: () => _deckController.triggerSwipe(keep: true),
            ),
          ],
        ),
      ),
    );
  }
}

class _TopCounterPill extends StatelessWidget {
  final IconData icon;
  final int count;
  final Color accentColor;
  final VoidCallback onTap;

  const _TopCounterPill({
    required this.icon,
    required this.count,
    required this.accentColor,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GlassSurface(
      borderRadius: 999,
      tint: accentColor,
      borderColor: accentColor,
      backgroundAlpha: 42,
      borderAlpha: 95,
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(icon, size: 15, color: accentColor),
              const SizedBox(width: 5),
              Text(
                '$count',
                style: TextStyle(
                  color: accentColor,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DockActionButton extends StatelessWidget {
  final IconData icon;
  final Color color;
  final double size;
  final double iconSize;
  final String tooltip;
  final VoidCallback? onPressed;

  const _DockActionButton({
    required this.icon,
    required this.color,
    required this.size,
    required this.iconSize,
    required this.tooltip,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final bool enabled = onPressed != null;

    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onPressed,
          child: AnimatedOpacity(
            duration: const Duration(milliseconds: 160),
            opacity: enabled ? 1.0 : 0.32,
            child: Container(
              width: size,
              height: size,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: color.withAlpha(36),
                border: Border.all(
                  color: color.withAlpha(115),
                  width: 1.2,
                ),
                boxShadow: enabled
                    ? <BoxShadow>[
                        BoxShadow(
                          color: color.withAlpha(42),
                          blurRadius: 16,
                        ),
                      ]
                    : null,
              ),
              child: Icon(
                icon,
                color: color,
                size: iconSize,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
