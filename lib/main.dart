import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:photo_manager/photo_manager.dart';

void main() {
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

class SwipeCleanerScreen extends StatefulWidget {
  const SwipeCleanerScreen({super.key});

  @override
  State<SwipeCleanerScreen> createState() => _SwipeCleanerScreenState();
}

class _SwipeCleanerScreenState extends State<SwipeCleanerScreen> {
  final List<AssetEntity> _assets = [];
  final List<AssetEntity> _trashQueue = [];
  final List<SwipeAction> _history = [];
  final Map<String, Uint8List> _thumbCache = {};

  AssetPathEntity? _recentAlbum;
  int _currentIndex = 0;
  int _currentPage = 0;
  bool _isLoading = true;
  bool _hasMore = true;

  Offset _dragOffset = Offset.zero;
  bool _isDragging = false;

  static const int _pageSize = 50;
  static const double _swipeThreshold = 110.0;

  @override
  void initState() {
    super.initState();
    _initGallery();
  }

  Future<void> _initGallery() async {
    final PermissionState ps = await PhotoManager.requestPermissionExtend();
    if (!ps.hasAccess) {
      setState(() => _isLoading = false);
      return;
    }

    final List<AssetPathEntity> albums = await PhotoManager.getAssetPathList(
      type: RequestType.image,
      onlyAll: true,
    );

    if (albums.isNotEmpty) {
      _recentAlbum = albums.first;
      await _loadNextPage();
    }
    setState(() => _isLoading = false);
  }

  Future<void> _loadNextPage() async {
    if (_recentAlbum == null || !_hasMore) return;

    final List<AssetEntity> pageAssets = await _recentAlbum!.getAssetListPaged(
      page: _currentPage,
      size: _pageSize,
    );

    if (pageAssets.isEmpty) {
      setState(() => _hasMore = false);
      return;
    }

    setState(() {
      _assets.addAll(pageAssets);
      _currentPage++;
      if (pageAssets.length < _pageSize) _hasMore = false;
    });

    _preloadThumbnails(_currentIndex);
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

    if (_currentIndex > 5) {
      final oldId = _assets[_currentIndex - 5].id;
      _thumbCache.remove(oldId);
    }
  }

  void _onPanStart(DragStartDetails details) {
    setState(() => _isDragging = true);
  }

  void _onPanUpdate(DragUpdateDetails details) {
    setState(() => _dragOffset += details.delta);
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

    final currentAsset = _assets[_currentIndex];

    setState(() {
      _history.add(SwipeAction(
        asset: currentAsset,
        markedForDeletion: !keep,
      ));

      if (!keep) {
        _trashQueue.add(currentAsset);
      }

      _currentIndex++;
      _dragOffset = Offset.zero;
      _isDragging = false;
    });

    _preloadThumbnails(_currentIndex);

    if (_assets.length - _currentIndex <= 10) {
      _loadNextPage();
    }
  }

  void _undoLastSwipe() {
    if (_history.isEmpty) return;

    final lastAction = _history.removeLast();
    setState(() {
      _currentIndex--;
      if (lastAction.markedForDeletion) {
        _trashQueue.removeWhere((e) => e.id == lastAction.asset.id);
      }
    });
  }

  Future<void> _commitTrashDeletion() async {
    if (_trashQueue.isEmpty) return;

    final List<String> idsToDelete = _trashQueue.map((e) => e.id).toList();
    final List<String> deletedIds =
    await PhotoManager.editor.deleteWithIds(idsToDelete);

    if (deletedIds.isNotEmpty && mounted) {
      setState(() {
        _trashQueue.removeWhere((e) => deletedIds.contains(e.id));
        _history.removeWhere((h) => deletedIds.contains(h.asset.id));
      });

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Moved ${deletedIds.length} photos to Recently Deleted'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        title: Text(
          _assets.isEmpty
              ? 'Swipe Clean'
              : '${_currentIndex + 1} / ${_assets.length}${_hasMore ? '+' : ''}',
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
        ),
        actions: [
          if (_history.isNotEmpty)
            IconButton(
              icon: const Icon(Icons.undo_rounded),
              tooltip: 'Undo last swipe',
              onPressed: _undoLastSwipe,
            ),
          if (_trashQueue.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(right: 12.0),
              child: FilledButton.tonalIcon(
                style: FilledButton.styleFrom(
                  backgroundColor: Colors.redAccent.withAlpha(51),
                  foregroundColor: Colors.redAccent,
                ),
                onPressed: _commitTrashDeletion,
                icon: const Icon(Icons.delete_outline, size: 18),
                label: Text('Delete (${_trashQueue.length})'),
              ),
            ),
        ],
      ),
      body: _buildBody(),
    );
  }

  Widget _buildBody() {
    if (_isLoading) {
      return const Center(child: CircularProgressIndicator());
    }

    if (_assets.isEmpty) {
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
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.check_circle_outline, size: 64, color: Colors.greenAccent),
            const SizedBox(height: 16),
            const Text('All caught up!', style: TextStyle(fontSize: 20)),
            if (_trashQueue.isNotEmpty) ...[
              const SizedBox(height: 16),
              FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: Colors.redAccent),
                onPressed: _commitTrashDeletion,
                icon: const Icon(Icons.delete_forever),
                label: Text('Confirm Delete (${_trashQueue.length} photos)'),
              ),
            ],
          ],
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
                    scale: (0.92 + (_dragOffset.distance / 3000)).clamp(0.92, 1.0),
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
          BoxShadow(color: Colors.black54, blurRadius: 16, offset: Offset(0, 8)),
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