import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:video_player/video_player.dart';

import '../models/gallery_models.dart';
import '../services/asset_video_loader.dart';
import '../services/thumbnail_cache.dart';
import '../theme/app_theme.dart';
import 'glass_widgets.dart';

/// Controller allowing external action buttons to trigger the card fly-off animation.
class SwipeDeckController {
  void Function(bool keep)? _triggerHandler;

  bool get isAttached => _triggerHandler != null;

  void triggerSwipe({required bool keep}) {
    _triggerHandler?.call(keep);
  }

  void _attach(void Function(bool keep) handler) {
    _triggerHandler = handler;
  }

  void _detach(void Function(bool keep) handler) {
    if (_triggerHandler == handler) {
      _triggerHandler = null;
    }
  }
}

/// Interactive 3-card deck with spring snap-back and velocity-aware fly-off physics.
class SwipeDeck extends StatefulWidget {
  final List<AssetEntity> visibleAssets;
  final ThumbnailCacheService thumbnailCache;
  final ValueNotifier<double> swipeProgressNotifier;
  final SwipeDeckController controller;
  final bool pauseActiveVideo;
  final void Function(AssetEntity asset, bool keep) onSwipeCommitted;
  final void Function(AssetEntity asset) onInspectAsset;

  const SwipeDeck({
    super.key,
    required this.visibleAssets,
    required this.thumbnailCache,
    required this.swipeProgressNotifier,
    required this.controller,
    this.pauseActiveVideo = false,
    required this.onSwipeCommitted,
    required this.onInspectAsset,
  });

  @override
  State<SwipeDeck> createState() => _SwipeDeckState();
}

class _SwipeDeckState extends State<SwipeDeck> with TickerProviderStateMixin {
  static const double _swipeThreshold = 115.0;
  static const double _velocityThreshold = 680.0;
  static const SpringDescription _snapBackSpring = SpringDescription(
    mass: 1.0,
    stiffness: 460.0,
    damping: 27.0,
  );

  late final AnimationController _snapController;
  late final AnimationController _exitController;

  Offset _dragOffset = Offset.zero;
  Offset _snapStartOffset = Offset.zero;
  Offset _exitStartOffset = Offset.zero;
  Offset _exitTargetOffset = Offset.zero;

  bool _isDragging = false;
  bool _isAnimatingOut = false;
  bool _crossedThreshold = false;
  bool _exitKeep = false;
  AssetEntity? _exitingAsset;

  @override
  void initState() {
    super.initState();
    _snapController = AnimationController.unbounded(vsync: this)
      ..addListener(_onSnapTick);
    _exitController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 260),
    )
      ..addListener(_onExitTick)
      ..addStatusListener(_onExitStatusChanged);

    widget.controller._attach(_handleExternalSwipe);
  }

  @override
  void didUpdateWidget(covariant SwipeDeck oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller._detach(_handleExternalSwipe);
      widget.controller._attach(_handleExternalSwipe);
    }

    final String? oldTopId = oldWidget.visibleAssets.isNotEmpty
        ? oldWidget.visibleAssets.first.id
        : null;
    final String? newTopId =
        widget.visibleAssets.isNotEmpty ? widget.visibleAssets.first.id : null;

    if (oldTopId != newTopId) {
      _snapController.stop();
      _exitController.stop();
      _dragOffset = Offset.zero;
      _isDragging = false;
      _isAnimatingOut = false;
      _crossedThreshold = false;
      _exitingAsset = null;
      widget.swipeProgressNotifier.value = 0.0;
    }
  }

  @override
  void dispose() {
    widget.controller._detach(_handleExternalSwipe);
    _snapController.dispose();
    _exitController.dispose();
    super.dispose();
  }

  void _onSnapTick() {
    if (!mounted) return;
    final double t = _snapController.value;
    setState(() {
      _dragOffset = Offset.lerp(_snapStartOffset, Offset.zero, t) ?? Offset.zero;
    });
    _syncProgressNotifier();
  }

  void _onExitTick() {
    if (!mounted) return;
    final double curvedT = Curves.easeOutCubic.transform(_exitController.value);
    setState(() {
      _dragOffset =
          Offset.lerp(_exitStartOffset, _exitTargetOffset, curvedT) ??
              _exitTargetOffset;
    });
    _syncProgressNotifier(
      forceDirection: _exitKeep ? 1.0 : -1.0,
      minFloor: curvedT,
    );
  }

  void _onExitStatusChanged(AnimationStatus status) {
    if (status != AnimationStatus.completed || !mounted) return;

    final AssetEntity? committedAsset = _exitingAsset;
    final bool keep = _exitKeep;

    setState(() {
      _isAnimatingOut = false;
      _isDragging = false;
      _crossedThreshold = false;
      _exitingAsset = null;
      _dragOffset = Offset.zero;
    });
    widget.swipeProgressNotifier.value = 0.0;

    if (committedAsset != null) {
      widget.onSwipeCommitted(committedAsset, keep);
    }
  }

  void _syncProgressNotifier({double? forceDirection, double minFloor = 0.0}) {
    final double raw = (_dragOffset.dx / _swipeThreshold).clamp(-1.0, 1.0);
    if (forceDirection != null) {
      final double target = forceDirection * math.max(raw.abs(), minFloor);
      widget.swipeProgressNotifier.value = target.clamp(-1.0, 1.0);
    } else {
      widget.swipeProgressNotifier.value = raw;
    }
  }

  void _handleExternalSwipe(bool keep) {
    if (_isAnimatingOut || widget.visibleAssets.isEmpty) return;
    _startFlyOff(keep: keep, velocityX: 0);
  }

  void _onPanStart(DragStartDetails details) {
    if (_isAnimatingOut || widget.visibleAssets.isEmpty) return;
    _snapController.stop();
    setState(() {
      _isDragging = true;
      _crossedThreshold = _dragOffset.dx.abs() >= _swipeThreshold;
    });
  }

  void _onPanUpdate(DragUpdateDetails details) {
    if (_isAnimatingOut || !_isDragging) return;

    final Offset dampedDelta = Offset(
      details.delta.dx,
      details.delta.dy * 0.45,
    );

    setState(() {
      _dragOffset += dampedDelta;
    });

    final bool nowOver = _dragOffset.dx.abs() >= _swipeThreshold;
    if (!_crossedThreshold && nowOver) {
      HapticFeedback.selectionClick();
    }
    _crossedThreshold = nowOver;
    _syncProgressNotifier();
  }

  void _onPanEnd(DragEndDetails details) {
    if (_isAnimatingOut || !_isDragging) return;
    final double vx = details.velocity.pixelsPerSecond.dx;

    if (_dragOffset.dx > _swipeThreshold ||
        (vx > _velocityThreshold && _dragOffset.dx > 24)) {
      _startFlyOff(keep: true, velocityX: vx);
    } else if (_dragOffset.dx < -_swipeThreshold ||
        (vx < -_velocityThreshold && _dragOffset.dx < -24)) {
      _startFlyOff(keep: false, velocityX: vx);
    } else {
      _startSpringSnapBack(velocityX: vx);
    }
  }

  void _onPanCancel() {
    if (_isAnimatingOut || !_isDragging) return;
    _startSpringSnapBack(velocityX: 0);
  }

  void _startSpringSnapBack({required double velocityX}) {
    _isDragging = false;
    _crossedThreshold = false;
    _snapStartOffset = _dragOffset;

    if (_snapStartOffset.distance < 0.5) {
      setState(() => _dragOffset = Offset.zero);
      widget.swipeProgressNotifier.value = 0.0;
      return;
    }

    final double normalizedVelocity = _snapStartOffset.dx.abs() > 1
        ? (-velocityX / _snapStartOffset.dx).clamp(-6.0, 6.0)
        : 0.0;

    final SpringSimulation simulation = SpringSimulation(
      _snapBackSpring,
      0.0,
      1.0,
      normalizedVelocity,
    );
    _snapController.animateWith(simulation);
  }

  void _startFlyOff({required bool keep, required double velocityX}) {
    if (widget.visibleAssets.isEmpty || _isAnimatingOut) return;

    _snapController.stop();
    HapticFeedback.lightImpact();

    final double screenWidth = MediaQuery.sizeOf(context).width;
    final double direction = keep ? 1.0 : -1.0;

    final double speedFactor =
        (velocityX.abs() / 1600.0).clamp(0.0, 1.0);
    final int durationMs = (260 - (speedFactor * 75)).round();

    setState(() {
      _isDragging = false;
      _isAnimatingOut = true;
      _exitKeep = keep;
      _exitingAsset = widget.visibleAssets.first;
      _exitStartOffset = _dragOffset;
      _exitTargetOffset = Offset(
        direction * (screenWidth * 1.42),
        _dragOffset.dy + 44.0,
      );
    });

    _exitController.duration = Duration(milliseconds: durationMs);
    _exitController.forward(from: 0.0);
  }

  @override
  Widget build(BuildContext context) {
    final List<AssetEntity> assets = widget.visibleAssets;
    if (assets.isEmpty) {
      return const SizedBox.shrink();
    }

    final double screenWidth = MediaQuery.sizeOf(context).width;
    final double progress = (_dragOffset.dx / _swipeThreshold).clamp(-1.0, 1.0);
    final double absProgress = progress.abs();
    final int stackCount = math.min(3, assets.length);

    final List<Widget> stackChildren = <Widget>[];

    for (int depth = stackCount - 1; depth >= 0; depth--) {
      final AssetEntity asset = assets[depth];

      if (depth == 0) {
        final double rotationAngle = (_dragOffset.dx / screenWidth) * 0.24;
        final double exitOpacity = _isAnimatingOut
            ? (1.0 - (_exitController.value * 0.65)).clamp(0.0, 1.0)
            : 1.0;

        stackChildren.add(
          GestureDetector(
            key: ValueKey<String>(asset.id),
            onTap: _isAnimatingOut || _isDragging
                ? null
                : () => widget.onInspectAsset(asset),
            onPanStart: _onPanStart,
            onPanUpdate: _onPanUpdate,
            onPanEnd: _onPanEnd,
            onPanCancel: _onPanCancel,
            child: Opacity(
              opacity: exitOpacity,
              child: Transform.translate(
                offset: _dragOffset,
                child: Transform.rotate(
                  angle: rotationAngle,
                  alignment: const Alignment(0.0, 0.35),
                  child: Stack(
                    fit: StackFit.expand,
                    children: <Widget>[
                      _DeckCardTile(
                        asset: asset,
                        thumbnailCache: widget.thumbnailCache,
                        isInteractiveTop: true,
                        isPlaybackAllowed:
                            !widget.pauseActiveVideo && !_isAnimatingOut,
                      ),
                      if (absProgress > 0.14)
                        _SwipeStampOverlay(
                          isKeep: progress > 0,
                          intensity: absProgress,
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      } else {
        final double baseScale = depth == 1 ? 0.94 : 0.88;
        final double targetScale = depth == 1 ? 1.0 : 0.94;
        final double baseOffsetY = depth == 1 ? 13.0 : 25.0;
        final double targetOffsetY = depth == 1 ? 0.0 : 13.0;
        final double baseOpacity = depth == 1 ? 0.80 : 0.54;
        final double targetOpacity = depth == 1 ? 1.0 : 0.80;

        final double scale =
            baseScale + (targetScale - baseScale) * absProgress;
        final double offsetY =
            baseOffsetY + (targetOffsetY - baseOffsetY) * absProgress;
        final double opacity =
            baseOpacity + (targetOpacity - baseOpacity) * absProgress;

        stackChildren.add(
          IgnorePointer(
            key: ValueKey<String>(asset.id),
            child: Opacity(
              opacity: opacity,
              child: Transform.translate(
                offset: Offset(0, offsetY),
                child: Transform.scale(
                  scale: scale,
                  child: _DeckCardTile(
                    asset: asset,
                    thumbnailCache: widget.thumbnailCache,
                    isInteractiveTop: false,
                    isPlaybackAllowed: false,
                  ),
                ),
              ),
            ),
          ),
        );
      }
    }

    return Stack(
      alignment: Alignment.center,
      clipBehavior: Clip.none,
      children: stackChildren,
    );
  }
}

class _DeckCardTile extends StatefulWidget {
  final AssetEntity asset;
  final ThumbnailCacheService thumbnailCache;
  final bool isInteractiveTop;
  final bool isPlaybackAllowed;

  const _DeckCardTile({
    required this.asset,
    required this.thumbnailCache,
    required this.isInteractiveTop,
    required this.isPlaybackAllowed,
  });

  @override
  State<_DeckCardTile> createState() => _DeckCardTileState();
}

class _DeckCardTileState extends State<_DeckCardTile> {
  Uint8List? _bytes;
  bool _failed = false;

  VideoPlayerController? _videoController;
  int _videoEpoch = 0;
  bool _isLoadingVideo = false;
  bool _isMuted = true;

  @override
  void initState() {
    super.initState();
    _ensureLoaded();
    if (widget.isInteractiveTop && widget.asset.type == AssetType.video) {
      _initVideo(notifyLoading: false);
    }
  }

  @override
  void didUpdateWidget(covariant _DeckCardTile oldWidget) {
    super.didUpdateWidget(oldWidget);

    final bool assetChanged = oldWidget.asset.id != widget.asset.id;
    final bool topChanged = oldWidget.isInteractiveTop != widget.isInteractiveTop;

    if (assetChanged) {
      _bytes = null;
      _failed = false;
      _ensureLoaded();
    }

    if (assetChanged || topChanged) {
      _disposeVideo(notify: false);
      if (widget.isInteractiveTop && widget.asset.type == AssetType.video) {
        _initVideo(notifyLoading: false);
      }
    } else if (oldWidget.isPlaybackAllowed != widget.isPlaybackAllowed) {
      _syncPlaybackState();
    }
  }

  @override
  void dispose() {
    _videoEpoch++;
    _disposeVideo(notify: false);
    super.dispose();
  }

  void _disposeVideo({bool notify = true}) {
    _videoEpoch++;
    final VideoPlayerController? controller = _videoController;
    _videoController = null;
    _isLoadingVideo = false;
    if (controller != null) {
      controller.dispose();
    }
    if (notify && mounted) {
      setState(() {});
    }
  }

  Future<void> _initVideo({bool notifyLoading = true}) async {
    if (!widget.isInteractiveTop || widget.asset.type != AssetType.video) return;
    final int epoch = ++_videoEpoch;
    final String targetAssetId = widget.asset.id;

    if (notifyLoading && mounted) {
      setState(() => _isLoadingVideo = true);
    } else {
      _isLoadingVideo = true;
    }

    final VideoPlayerController? controller =
        await createAssetVideoController(widget.asset, mixWithOthers: true);

    if (!mounted ||
        epoch != _videoEpoch ||
        !widget.isInteractiveTop ||
        widget.asset.id != targetAssetId) {
      await controller?.dispose();
      return;
    }

    if (controller == null) {
      setState(() => _isLoadingVideo = false);
      return;
    }

    await controller.setLooping(true);
    await controller.setVolume(_isMuted ? 0.0 : 1.0);
    if (widget.isPlaybackAllowed) {
      await controller.play();
    }

    if (!mounted || epoch != _videoEpoch) {
      await controller.dispose();
      return;
    }

    setState(() {
      _videoController = controller;
      _isLoadingVideo = false;
    });
  }

  Future<void> _syncPlaybackState() async {
    final VideoPlayerController? controller = _videoController;
    if (controller == null || !controller.value.isInitialized) return;
    if (widget.isPlaybackAllowed) {
      await controller.play();
    } else {
      await controller.pause();
    }
  }

  Future<void> _toggleMute() async {
    final VideoPlayerController? controller = _videoController;
    HapticFeedback.selectionClick();
    final bool nextMuted = !_isMuted;
    setState(() => _isMuted = nextMuted);
    if (controller != null && controller.value.isInitialized) {
      await controller.setVolume(nextMuted ? 0.0 : 1.0);
    }
  }

  Future<void> _ensureLoaded({bool forceRetry = false}) async {
    final Uint8List? exact =
        widget.thumbnailCache.getCached(widget.asset.id, ThumbnailTier.card);
    if (exact != null && !forceRetry) {
      if (mounted) {
        setState(() {
          _bytes = exact;
          _failed = false;
        });
      }
      return;
    }

    final Uint8List? fallback = widget.thumbnailCache
        .getBestAvailableCached(widget.asset.id, ThumbnailTier.card);
    if (fallback != null && mounted && _bytes == null) {
      setState(() => _bytes = fallback);
    }

    if (widget.thumbnailCache.hasFailed(widget.asset.id, ThumbnailTier.card) &&
        !forceRetry) {
      if (mounted && _bytes == null) {
        setState(() => _failed = true);
      }
      return;
    }

    final Uint8List? loaded = await widget.thumbnailCache.loadThumbnail(
      widget.asset,
      ThumbnailTier.card,
      forceRetry: forceRetry,
    );
    if (!mounted) return;
    setState(() {
      if (loaded != null) {
        _bytes = loaded;
        _failed = false;
      } else if (_bytes == null) {
        _failed = true;
      }
    });
  }

  Widget _buildMediaContent(Uint8List? bytes) {
    final VideoPlayerController? controller = _videoController;
    if (controller != null && controller.value.isInitialized) {
      final Size size = controller.value.size;
      if (size.width > 0 && size.height > 0) {
        return FittedBox(
          fit: BoxFit.contain,
          child: SizedBox(
            width: size.width,
            height: size.height,
            child: VideoPlayer(controller),
          ),
        );
      }
      return Center(
        child: AspectRatio(
          aspectRatio: controller.value.aspectRatio > 0
              ? controller.value.aspectRatio
              : 16 / 9,
          child: VideoPlayer(controller),
        ),
      );
    }

    if (bytes != null) {
      return Image.memory(
        bytes,
        fit: BoxFit.contain,
        gaplessPlayback: true,
      );
    }

    if (_failed) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(
                Icons.cloud_off_rounded,
                size: 40,
                color: Colors.white.withAlpha(130),
              ),
              const SizedBox(height: 10),
              Text(
                'Could not load preview',
                style: TextStyle(
                  color: Colors.white.withAlpha(190),
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Item may be stored in iCloud or unavailable offline.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12,
                  color: Colors.white.withAlpha(120),
                ),
              ),
              const SizedBox(height: 12),
              FilledButton.tonalIcon(
                onPressed: () => _ensureLoaded(forceRetry: true),
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: const Text('Retry'),
              ),
            ],
          ),
        ),
      );
    }

    return const Center(
      child: CircularProgressIndicator(strokeWidth: 2.2),
    );
  }

  @override
  Widget build(BuildContext context) {
    final Uint8List? bytes = _bytes;
    final bool isVideo = widget.asset.type == AssetType.video;

    return Container(
      width: double.infinity,
      height: double.infinity,
      decoration: BoxDecoration(
        color: AppTheme.cardBackground,
        borderRadius: BorderRadius.circular(28),
        border: Border.all(
          color: Colors.white.withAlpha(32),
          width: 1.0,
        ),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: Colors.black.withAlpha(155),
            blurRadius: 28,
            offset: const Offset(0, 14),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          _buildMediaContent(bytes),

          // Top-left media badge + top-right audio/zoom controls
          Positioned(
            top: 14,
            left: 14,
            right: 14,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: <Widget>[
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    MediaTypeBadge(asset: widget.asset),
                    if (isVideo && _isLoadingVideo) ...<Widget>[
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.all(5),
                        decoration: BoxDecoration(
                          color: Colors.black.withAlpha(155),
                          shape: BoxShape.circle,
                        ),
                        child: const SizedBox(
                          width: 12,
                          height: 12,
                          child: CircularProgressIndicator(strokeWidth: 1.8),
                        ),
                      ),
                    ],
                  ],
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    if (widget.isInteractiveTop &&
                        isVideo &&
                        _videoController != null) ...<Widget>[
                      GestureDetector(
                        onTap: _toggleMute,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 9,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.black.withAlpha(155),
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(
                              color: Colors.white.withAlpha(32),
                              width: 0.8,
                            ),
                          ),
                          child: Icon(
                            _isMuted
                                ? Icons.volume_off_rounded
                                : Icons.volume_up_rounded,
                            size: 15,
                            color: Colors.white.withAlpha(220),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                    ],
                    if (widget.isInteractiveTop &&
                        (bytes != null || _videoController != null))
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withAlpha(155),
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(
                            color: Colors.white.withAlpha(32),
                            width: 0.8,
                          ),
                        ),
                        child: Icon(
                          Icons.zoom_out_map_rounded,
                          size: 14,
                          color: Colors.white.withAlpha(210),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),

          // Compact metadata pill so card background stays a single uniform color
          Positioned(
            bottom: 14,
            left: 14,
            right: 14,
            child: Align(
              alignment: Alignment.centerLeft,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 11,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: Colors.black.withAlpha(165),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: Colors.white.withAlpha(28),
                    width: 0.8,
                  ),
                ),
                child: Text(
                  '${formatAssetTimestamp(widget.asset.createDateTime)} • '
                  '${formatAssetDimensions(widget.asset)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: Colors.white.withAlpha(225),
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SwipeStampOverlay extends StatelessWidget {
  final bool isKeep;
  final double intensity;

  const _SwipeStampOverlay({
    required this.isKeep,
    required this.intensity,
  });

  @override
  Widget build(BuildContext context) {
    final Color color = isKeep ? AppTheme.keepAccent : AppTheme.trashAccent;
    final double opacity = ((intensity - 0.14) / 0.86).clamp(0.0, 1.0);
    final double scale = 0.85 + (0.18 * opacity);

    return Positioned(
      top: 44,
      left: isKeep ? 24 : null,
      right: isKeep ? null : 24,
      child: Opacity(
        opacity: opacity,
        child: Transform.scale(
          scale: scale,
          child: Transform.rotate(
            angle: isKeep ? -0.18 : 0.18,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
              decoration: BoxDecoration(
                color: Colors.black.withAlpha(155),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: color,
                  width: 3,
                ),
                boxShadow: <BoxShadow>[
                  BoxShadow(
                    color: color.withAlpha(90),
                    blurRadius: 18,
                  ),
                ],
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Icon(
                    isKeep ? Icons.favorite_rounded : Icons.delete_rounded,
                    color: color,
                    size: 22,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    isKeep ? 'KEEP' : 'TRASH',
                    style: TextStyle(
                      color: color,
                      fontSize: 22,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 1.8,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
