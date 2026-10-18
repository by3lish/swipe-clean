import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:photo_manager/photo_manager.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const GalleryCleanerApp());
}

class GalleryCleanerApp extends StatelessWidget {
  const GalleryCleanerApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Swipe Clean',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark(useMaterial3: true).copyWith(
        scaffoldBackgroundColor: const Color(0xFF0F0F12),
      ),
      home: const SwipeCleanerScreen(),
    );
  }
}

class SwipeAction {
  final AssetEntity asset;
  final bool markedForDeletion;
  SwipeAction({required this.asset, required this.markedForDeletion});
}

class AlbumInfo {
  final AssetPathEntity album;
  final int count;
  AlbumInfo({required this.album, required this.count});
}

class SwipeCleanerScreen extends StatefulWidget {
  const SwipeCleanerScreen({super.key});

  @override
  State<SwipeCleanerScreen> createState() => _SwipeCleanerScreenState();
}

class _SwipeCleanerScreenState extends State<SwipeCleanerScreen>
    with WidgetsBindingObserver {
  final List<AssetEntity> _assets = [];
  final List<AssetEntity> _trashQueue = [];
  final List<SwipeAction> _history = [];
  final Map<String, Uint8List> _thumbCache = {};
  final Map<String, AssetEntity> _entityCache = {};

  final Set<String> _keptIds = {};
  final Set<String> _trashedIds = {};

  List<AlbumInfo> _albums = [];
  AssetPathEntity? _currentAlbum;

  int _currentIndex = 0;
  int _currentPage = 0;
  bool _isLoading = true;
  bool _isFetchingPage = false;
  bool _hasMore = true;

  Offset _dragOffset = Offset.zero;
  bool _isDragging = false;

  static const int _pageSize = 80;
  static const double _swipeThreshold = 110.0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initGallery();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused) {
      _saveStateToDiskSync();
    }
  }

  // ---------------------------------------------------------------------------
  // Guaranteed iOS Sandbox Storage
  // ---------------------------------------------------------------------------

  Directory _getSandboxDocumentsDir() {
    final String sandboxRoot =
        Platform.environment['HOME'] ?? Directory.systemTemp.parent.path;
    final Directory docsDir = Directory('$sandboxRoot/Documents');
    if (!docsDir.existsSync()) {
      docsDir.createSync(recursive: true);
    }
    return docsDir;
  }

  File get _keptFile => File('${_getSandboxDocumentsDir().path}/kept_ids.txt');
  File get _trashFile =>
      File('${_getSandboxDocumentsDir().path}/trash_ids.txt');

  void _loadPersistedIdsSync() {
    try {
      if (_keptFile.existsSync()) {
        final lines = _keptFile.readAsLinesSync();
        _keptIds.addAll(lines.map((e) => e.trim()).where((e) => e.isNotEmpty));
      }
      if (_trashFile.existsSync()) {
        final lines = _trashFile.readAsLinesSync();
        _trashedIds
            .addAll(lines.map((e) => e.trim()).where((e) => e.isNotEmpty));
      }
    } catch (_) {
      // Ignore read errors on fresh install
    }
  }

  void _saveStateToDiskSync() {
    try {
      _keptFile.writeAsStringSync(_keptIds.join('\n'), flush: true);
      _trashFile.writeAsStringSync(_trashedIds.join('\n'), flush: true);
    } catch (_) {
      // Ignore write errors
    }
  }

  Future<void> _restoreTrashQueueEntities() async {
    if (_trashedIds.isEmpty) return;
    final List<String> missingIds = [];

    for (final String id in _trashedIds) {
      final AssetEntity? entity = await AssetEntity.fromId(id);
      if (entity != null) {
        _entityCache[id] = entity;
        if (!_trashQueue.any((e) => e.id == entity.id)) {
          _trashQueue.add(entity);
        }
      } else {
        missingIds.add(id);
      }
    }

    if (missingIds.isNotEmpty) {
      _trashedIds.removeAll(missingIds);
      _saveStateToDiskSync();
    }
  }

  Future<void> _resetKeptHistory() async {
    HapticFeedback.mediumImpact();
    _keptIds.clear();
    _saveStateToDiskSync();
    if (_currentAlbum != null) {
      await _switchAlbum(_currentAlbum!);
    }
  }

  // ---------------------------------------------------------------------------
  // Gallery & Album Initialization
  // ---------------------------------------------------------------------------

  Future<void> _initGallery() async {
    _loadPersistedIdsSync();

    final PermissionState ps = await PhotoManager.requestPermissionExtend();
    if (!ps.hasAccess) {
      setState(() => _isLoading = false);
      return;
    }

    await _restoreTrashQueueEntities();

    final List<AssetPathEntity> rawAlbums = await PhotoManager.getAssetPathList(
      type: RequestType.image,
      onlyAll: false,
    );

    final List<AlbumInfo> nonEmptyAlbums = [];
    for (final album in rawAlbums) {
      final int count = await album.assetCountAsync;
      if (count > 0) {
        nonEmptyAlbums.add(AlbumInfo(album: album, count: count));
      }
    }

    if (nonEmptyAlbums.isNotEmpty) {
      _albums = nonEmptyAlbums;
      _currentAlbum = nonEmptyAlbums.first.album;
      await _loadNextPage();
    }

    if (mounted) {
      setState(() => _isLoading = false);
    }
  }

  Future<void> _switchAlbum(AssetPathEntity newAlbum) async {
    HapticFeedback.selectionClick();
    setState(() {
      _currentAlbum = newAlbum;
      _assets.clear();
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
    if (_currentAlbum == null || !_hasMore || _isFetchingPage) return;
    _isFetchingPage = true;

    try {
      while (_assets.length - _currentIndex < 15 && _hasMore) {
        final List<AssetEntity> pageAssets =
        await _currentAlbum!.getAssetListPaged(
          page: _currentPage,
          size: _pageSize,
        );

        if (pageAssets.isEmpty) {
          _hasMore = false;
          break;
        }

        _currentPage++;
        if (pageAssets.length < _pageSize) {
          _hasMore = false;
        }

        for (final asset in pageAssets) {
          _entityCache[asset.id] = asset;
        }

        final List<AssetEntity> unreviewed = pageAssets.where((asset) {
          return !_keptIds.contains(asset.id) &&
              !_trashedIds.contains(asset.id);
        }).toList();

        _assets.addAll(unreviewed);
      }

      if (mounted) {
        setState(() {});
        _preloadThumbnails(_currentIndex);
      }
    } finally {
      _isFetchingPage = false;
    }
  }

  Future<void> _preloadThumbnails(int startIndex) async {
    for (int i = startIndex; i < startIndex + 4 && i < _assets.length; i++) {
      final asset = _assets[i];
      if (!_thumbCache.containsKey(asset.id)) {
        final bytes = await asset.thumbnailDataWithSize(
          const ThumbnailSize(900, 900),
          quality: 85,
        );
        if (bytes != null && mounted) {
          setState(() => _thumbCache[asset.id] = bytes);
        }
      }
    }

    if (_currentIndex > 6) {
      final oldId = _assets[_currentIndex - 6].id;
      _thumbCache.remove(oldId);
    }
  }

  // ---------------------------------------------------------------------------
  // Swipe Gestures & Immediate Persistence
  // ---------------------------------------------------------------------------

  void _onPanStart(DragStartDetails details) {
    setState(() => _isDragging = true);
  }

  void _onPanUpdate(DragUpdateDetails details) {
    final bool wasOverThreshold = _dragOffset.dx.abs() >= _swipeThreshold;
    setState(() => _dragOffset += details.delta);
    final bool isOverThreshold = _dragOffset.dx.abs() >= _swipeThreshold;

    if (!wasOverThreshold && isOverThreshold) {
      HapticFeedback.selectionClick();
    }
  }

  void _onPanEnd(DragEndDetails details) {
    final double velocityX = details.velocity.pixelsPerSecond.dx;

    if (_dragOffset.dx > _swipeThreshold || velocityX > 700) {
      _completeSwipe(keep: true);
    } else if (_dragOffset.dx < -_swipeThreshold || velocityX < -700) {
      _completeSwipe(keep: false);
    } else {
      setState(() {
        _dragOffset = Offset.zero;
        _isDragging = false;
      });
    }
  }

  void _completeSwipe({required bool keep}) {
    if (_currentIndex >= _assets.length) return;

    HapticFeedback.lightImpact();
    final currentAsset = _assets[_currentIndex];
    _entityCache[currentAsset.id] = currentAsset;

    setState(() {
      _history.add(SwipeAction(
        asset: currentAsset,
        markedForDeletion: !keep,
      ));

      if (keep) {
        // Re-insert so the most recently kept ID is always at the end of the Set
        _keptIds.remove(currentAsset.id);
        _keptIds.add(currentAsset.id);
      } else {
        _trashedIds.add(currentAsset.id);
        if (!_trashQueue.any((e) => e.id == currentAsset.id)) {
          _trashQueue.add(currentAsset);
        }
      }

      _currentIndex++;
      _dragOffset = Offset.zero;
      _isDragging = false;
    });

    _saveStateToDiskSync();
    _preloadThumbnails(_currentIndex);

    if (_assets.length - _currentIndex <= 10) {
      _loadNextPage();
    }
  }

  void _undoLastSwipe() {
    if (_history.isEmpty) return;

    HapticFeedback.selectionClick();
    final lastAction = _history.removeLast();

    setState(() {
      _currentIndex--;
      if (lastAction.markedForDeletion) {
        _trashedIds.remove(lastAction.asset.id);
        _trashQueue.removeWhere((e) => e.id == lastAction.asset.id);
      } else {
        _keptIds.remove(lastAction.asset.id);
      }
    });

    _saveStateToDiskSync();
  }

  // ---------------------------------------------------------------------------
  // NEW: Kept Photos Review Bottom Sheet (Move Kept -> Trash or Back to Deck)
  // ---------------------------------------------------------------------------

  void _showKeptReviewSheet() {
    if (_keptIds.isEmpty) return;
    HapticFeedback.mediumImpact();

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF16161C),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            // Most recently kept photos appear first
            final List<String> reversedKeptIds =
            _keptIds.toList().reversed.toList();

            return DraggableScrollableSheet(
              expand: false,
              initialChildSize: 0.75,
              minChildSize: 0.45,
              maxChildSize: 0.92,
              builder: (context, scrollController) {
                return Column(
                  children: [
                    const SizedBox(height: 12),
                    Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: Colors.white24,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 16, 12, 8),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Kept Photos (${reversedKeptIds.length})',
                                  style: const TextStyle(
                                    fontSize: 18,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                const Text(
                                  'Tap to move to Trash • Hold to re-swipe',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: Colors.white54,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          TextButton.icon(
                            style: TextButton.styleFrom(
                              foregroundColor: Colors.orangeAccent,
                            ),
                            onPressed: () {
                              Navigator.pop(sheetContext);
                              _resetKeptHistory();
                            },
                            icon: const Icon(Icons.refresh_rounded, size: 18),
                            label: const Text('Reset All'),
                          ),
                        ],
                      ),
                    ),
                    const Divider(color: Colors.white12, height: 1),
                    Expanded(
                      child: GridView.builder(
                        controller: scrollController,
                        padding: const EdgeInsets.all(12),
                        gridDelegate:
                        const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 3,
                          crossAxisSpacing: 8,
                          mainAxisSpacing: 8,
                        ),
                        itemCount: reversedKeptIds.length,
                        itemBuilder: (context, index) {
                          final String id = reversedKeptIds[index];
                          return GestureDetector(
                            // Tap: Move directly from Kept -> Trash Queue
                            onTap: () async {
                              HapticFeedback.selectionClick();
                              final AssetEntity? entity = _entityCache[id] ??
                                  await AssetEntity.fromId(id);

                              setState(() {
                                _keptIds.remove(id);
                                if (entity != null) {
                                  _entityCache[id] = entity;
                                  _trashedIds.add(id);
                                  if (!_trashQueue.any((e) => e.id == id)) {
                                    _trashQueue.add(entity);
                                  }
                                }
                              });
                              _saveStateToDiskSync();
                              setSheetState(() {});

                              if (_keptIds.isEmpty && sheetContext.mounted) {
                                Navigator.pop(sheetContext);
                              }
                            },
                            // Long-press: Put photo right back onto active card deck
                            onLongPress: () async {
                              HapticFeedback.heavyImpact();
                              final AssetEntity? entity = _entityCache[id] ??
                                  await AssetEntity.fromId(id);

                              if (entity != null) {
                                setState(() {
                                  _keptIds.remove(id);
                                  _assets.insert(
                                    _currentIndex.clamp(0, _assets.length),
                                    entity,
                                  );
                                });
                                _saveStateToDiskSync();
                                _preloadThumbnails(_currentIndex);
                                if (sheetContext.mounted) {
                                  Navigator.pop(sheetContext);
                                }
                              }
                            },
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(10),
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  _buildGridThumbnailById(id),
                                  Positioned(
                                    top: 6,
                                    right: 6,
                                    child: Container(
                                      padding: const EdgeInsets.all(4),
                                      decoration: BoxDecoration(
                                        color: Colors.black.withAlpha(170),
                                        shape: BoxShape.circle,
                                      ),
                                      child: const Icon(
                                        Icons.delete_outline_rounded,
                                        size: 16,
                                        color: Colors.redAccent,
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
            );
          },
        );
      },
    );
  }

  // ---------------------------------------------------------------------------
  // Trash Review Bottom Sheet & Batch Deletion
  // ---------------------------------------------------------------------------

  void _showTrashReviewSheet() {
    if (_trashQueue.isEmpty) return;
    HapticFeedback.mediumImpact();

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF16161C),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            return DraggableScrollableSheet(
              expand: false,
              initialChildSize: 0.72,
              minChildSize: 0.45,
              maxChildSize: 0.92,
              builder: (context, scrollController) {
                return Column(
                  children: [
                    const SizedBox(height: 12),
                    Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: Colors.white24,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 16, 12, 8),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Trash Queue (${_trashQueue.length})',
                                style: const TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              const Text(
                                'Tap any photo to keep it instead',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: Colors.white54,
                                ),
                              ),
                            ],
                          ),
                          TextButton.icon(
                            onPressed: () {
                              HapticFeedback.lightImpact();
                              setState(() {
                                for (final asset in _trashQueue) {
                                  _trashedIds.remove(asset.id);
                                  _keptIds.add(asset.id);
                                }
                                _trashQueue.clear();
                              });
                              _saveStateToDiskSync();
                              Navigator.pop(sheetContext);
                            },
                            icon: const Icon(Icons.restore_rounded, size: 18),
                            label: const Text('Keep All'),
                          ),
                        ],
                      ),
                    ),
                    const Divider(color: Colors.white12, height: 1),
                    Expanded(
                      child: GridView.builder(
                        controller: scrollController,
                        padding: const EdgeInsets.all(12),
                        gridDelegate:
                        const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 3,
                          crossAxisSpacing: 8,
                          mainAxisSpacing: 8,
                        ),
                        itemCount: _trashQueue.length,
                        itemBuilder: (context, index) {
                          final asset = _trashQueue[index];
                          return GestureDetector(
                            onTap: () {
                              HapticFeedback.selectionClick();
                              setState(() {
                                _trashedIds.remove(asset.id);
                                _keptIds.add(asset.id);
                                _trashQueue.removeAt(index);
                              });
                              _saveStateToDiskSync();
                              setSheetState(() {});
                              if (_trashQueue.isEmpty) {
                                Navigator.pop(sheetContext);
                              }
                            },
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(10),
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  _buildGridThumbnail(asset),
                                  Positioned(
                                    top: 6,
                                    right: 6,
                                    child: Container(
                                      padding: const EdgeInsets.all(4),
                                      decoration: BoxDecoration(
                                        color: Colors.black.withAlpha(170),
                                        shape: BoxShape.circle,
                                      ),
                                      child: const Icon(
                                        Icons.undo_rounded,
                                        size: 16,
                                        color: Colors.greenAccent,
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
                          height: 52,
                          child: FilledButton.icon(
                            style: FilledButton.styleFrom(
                              backgroundColor: Colors.redAccent,
                              foregroundColor: Colors.white,
                            ),
                            onPressed: () {
                              Navigator.pop(sheetContext);
                              _commitTrashDeletion();
                            },
                            icon: const Icon(Icons.delete_forever_rounded),
                            label: Text(
                              'Delete ${_trashQueue.length} Photos',
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                );
              },
            );
          },
        );
      },
    );
  }

  Widget _buildGridThumbnailById(String id) {
    final Uint8List? cached = _thumbCache[id];
    if (cached != null) {
      return Image.memory(cached, fit: BoxFit.cover);
    }
    return FutureBuilder<Uint8List?>(
      future: () async {
        final AssetEntity? entity =
            _entityCache[id] ?? await AssetEntity.fromId(id);
        if (entity == null) return null;
        _entityCache[id] = entity;
        return entity.thumbnailDataWithSize(
          const ThumbnailSize(300, 300),
          quality: 75,
        );
      }(),
      builder: (context, snapshot) {
        if (snapshot.data != null) {
          _thumbCache[id] = snapshot.data!;
          return Image.memory(snapshot.data!, fit: BoxFit.cover);
        }
        return Container(color: Colors.white10);
      },
    );
  }

  Widget _buildGridThumbnail(AssetEntity asset) {
    final Uint8List? cached = _thumbCache[asset.id];
    if (cached != null) {
      return Image.memory(cached, fit: BoxFit.cover);
    }
    return FutureBuilder<Uint8List?>(
      future: asset.thumbnailDataWithSize(
        const ThumbnailSize(300, 300),
        quality: 75,
      ),
      builder: (context, snapshot) {
        if (snapshot.data != null) {
          _thumbCache[asset.id] = snapshot.data!;
          return Image.memory(snapshot.data!, fit: BoxFit.cover);
        }
        return Container(color: Colors.white10);
      },
    );
  }

  Future<void> _commitTrashDeletion() async {
    if (_trashQueue.isEmpty) return;

    final List<String> idsToDelete = _trashQueue.map((e) => e.id).toList();
    final List<String> deletedIds =
    await PhotoManager.editor.deleteWithIds(idsToDelete);

    if (deletedIds.isNotEmpty && mounted) {
      HapticFeedback.mediumImpact();
      setState(() {
        _trashedIds.removeAll(deletedIds);
        _trashQueue.removeWhere((e) => deletedIds.contains(e.id));
        _history.removeWhere((h) => deletedIds.contains(h.asset.id));
      });
      _saveStateToDiskSync();

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content:
          Text('Moved ${deletedIds.length} photos to Recently Deleted'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  // ---------------------------------------------------------------------------
  // UI Builders
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        title: _buildAlbumDropdown(),
        actions: [
          if (_history.isNotEmpty)
            IconButton(
              icon: const Icon(Icons.undo_rounded),
              tooltip: 'Undo last swipe',
              onPressed: _undoLastSwipe,
            ),
          if (_keptIds.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(right: 6.0),
              child: FilledButton.tonalIcon(
                style: FilledButton.styleFrom(
                  backgroundColor: Colors.greenAccent.withAlpha(38),
                  foregroundColor: Colors.greenAccent,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  minimumSize: const Size(0, 36),
                ),
                onPressed: _showKeptReviewSheet,
                icon: const Icon(Icons.favorite_rounded, size: 15),
                label: Text('${_keptIds.length}'),
              ),
            ),
          if (_trashQueue.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(right: 12.0),
              child: FilledButton.tonalIcon(
                style: FilledButton.styleFrom(
                  backgroundColor: Colors.redAccent.withAlpha(51),
                  foregroundColor: Colors.redAccent,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  minimumSize: const Size(0, 36),
                ),
                onPressed: _showTrashReviewSheet,
                icon: const Icon(Icons.delete_outline, size: 17),
                label: Text('${_trashQueue.length}'),
              ),
            ),
        ],
      ),
      body: _buildBody(),
    );
  }

  Widget _buildAlbumDropdown() {
    if (_albums.isEmpty || _currentAlbum == null) {
      return const Text(
        'Swipe Clean',
        style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
      );
    }

    final String progressText = _assets.isEmpty
        ? '0 left'
        : '${_currentIndex + 1} / ${_assets.length}${_hasMore ? '+' : ''}';

    return PopupMenuButton<AssetPathEntity>(
      onSelected: _switchAlbum,
      color: const Color(0xFF1E1E26),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      itemBuilder: (context) {
        return _albums.map((info) {
          final bool isSelected = info.album.id == _currentAlbum?.id;
          return PopupMenuItem<AssetPathEntity>(
            value: info.album,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Flexible(
                  child: Text(
                    info.album.name,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontWeight:
                      isSelected ? FontWeight.bold : FontWeight.normal,
                      color: isSelected ? Colors.greenAccent : Colors.white,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Text(
                  '${info.count}',
                  style: const TextStyle(color: Colors.white54, fontSize: 12),
                ),
              ],
            ),
          );
        }).toList();
      },
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: Text(
                        _currentAlbum!.name,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    const Icon(Icons.keyboard_arrow_down_rounded, size: 18),
                  ],
                ),
                Text(
                  progressText,
                  style: const TextStyle(fontSize: 11, color: Colors.white54),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBody() {
    if (_isLoading) {
      return const Center(child: CircularProgressIndicator());
    }

    if (_albums.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('No photos accessible or permission denied.'),
            const SizedBox(height: 12),
            ElevatedButton(
              onPressed: () => PhotoManager.openSetting(),
              child: const Text('Open iOS Settings'),
            ),
          ],
        ),
      );
    }

    if (_currentIndex >= _assets.length) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24.0),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.check_circle_outline,
                size: 64,
                color: Colors.greenAccent,
              ),
              const SizedBox(height: 16),
              Text(
                'All caught up in ${_currentAlbum?.name ?? "this album"}!',
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 24),
              if (_trashQueue.isNotEmpty) ...[
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: Colors.redAccent,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 24,
                      vertical: 14,
                    ),
                  ),
                  onPressed: _showTrashReviewSheet,
                  icon: const Icon(Icons.delete_sweep_rounded),
                  label: Text('Review & Delete (${_trashQueue.length})'),
                ),
                const SizedBox(height: 12),
              ],
              if (_keptIds.isNotEmpty)
                OutlinedButton.icon(
                  onPressed: _showKeptReviewSheet,
                  icon: const Icon(
                    Icons.favorite_border_rounded,
                    size: 18,
                    color: Colors.greenAccent,
                  ),
                  label: Text('Review Kept Photos (${_keptIds.length})'),
                ),
            ],
          ),
        ),
      );
    }

    return Column(
      children: [
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Stack(
              alignment: Alignment.center,
              children: [
                if (_currentIndex + 1 < _assets.length)
                  Transform.scale(
                    scale: (0.92 + (_dragOffset.distance / 3000))
                        .clamp(0.92, 1.0),
                    child: _buildPhotoCard(_assets[_currentIndex + 1]),
                  ),
                GestureDetector(
                  onPanStart: _onPanStart,
                  onPanUpdate: _onPanUpdate,
                  onPanEnd: _onPanEnd,
                  child: AnimatedContainer(
                    duration: _isDragging
                        ? Duration.zero
                        : const Duration(milliseconds: 220),
                    curve: Curves.easeOutCubic,
                    transformAlignment: Alignment.center,
                    transform: Matrix4.identity()
                      ..translate(_dragOffset.dx, _dragOffset.dy)
                      ..rotateZ(_dragOffset.dx * 0.0008),
                    child: Stack(
                      children: [
                        _buildPhotoCard(_assets[_currentIndex]),
                        _buildStampOverlay(),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        _buildBottomActionButtons(),
      ],
    );
  }

  Widget _buildPhotoCard(AssetEntity asset) {
    final Uint8List? bytes = _thumbCache[asset.id];

    return Container(
      width: double.infinity,
      height: double.infinity,
      decoration: BoxDecoration(
        color: const Color(0xFF1A1A20),
        borderRadius: BorderRadius.circular(20),
        boxShadow: const [
          BoxShadow(
            color: Colors.black54,
            blurRadius: 16,
            offset: Offset(0, 8),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (bytes != null)
            Image.memory(bytes, fit: BoxFit.contain)
          else
            const Center(child: CircularProgressIndicator(strokeWidth: 2)),
          Positioned(
            bottom: 0,
            left: 0,
            right: 0,
            child: Container(
              padding: const EdgeInsets.all(16),
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.bottomCenter,
                  end: Alignment.topCenter,
                  colors: [Colors.black87, Colors.transparent],
                ),
              ),
              child: Text(
                '${asset.createDateTime.toLocal().toString().split('.').first} • ${asset.width}x${asset.height}',
                style: const TextStyle(color: Colors.white70, fontSize: 13),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStampOverlay() {
    final double dx = _dragOffset.dx;
    if (dx.abs() < 25) return const SizedBox.shrink();

    final bool isKeep = dx > 0;
    final double opacity = (dx.abs() / _swipeThreshold).clamp(0.0, 1.0);

    return Positioned(
      top: 36,
      left: isKeep ? 28 : null,
      right: isKeep ? null : 28,
      child: Opacity(
        opacity: opacity,
        child: Transform.rotate(
          angle: isKeep ? -0.2 : 0.2,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            decoration: BoxDecoration(
              border: Border.all(
                color: isKeep ? Colors.greenAccent : Colors.redAccent,
                width: 3.5,
              ),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              isKeep ? 'KEEP' : 'DELETE',
              style: TextStyle(
                color: isKeep ? Colors.greenAccent : Colors.redAccent,
                fontSize: 26,
                fontWeight: FontWeight.w900,
                letterSpacing: 2,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildBottomActionButtons() {
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 48),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            IconButton.filledTonal(
              style: IconButton.styleFrom(
                backgroundColor: Colors.redAccent.withAlpha(38),
                foregroundColor: Colors.redAccent,
                padding: const EdgeInsets.all(18),
              ),
              iconSize: 30,
              icon: const Icon(Icons.close_rounded),
              onPressed: () => _completeSwipe(keep: false),
            ),
            IconButton.filledTonal(
              style: IconButton.styleFrom(
                backgroundColor: Colors.greenAccent.withAlpha(38),
                foregroundColor: Colors.greenAccent,
                padding: const EdgeInsets.all(18),
              ),
              iconSize: 30,
              icon: const Icon(Icons.favorite_rounded),
              onPressed: () => _completeSwipe(keep: true),
            ),
          ],
        ),
      ),
    );
  }
}