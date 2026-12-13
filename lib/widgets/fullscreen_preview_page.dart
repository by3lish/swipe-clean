import 'dart:typed_data';
import 'dart:ui' show FontFeature;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:video_player/video_player.dart';

import '../models/gallery_models.dart';
import '../services/asset_video_loader.dart';
import '../services/thumbnail_cache.dart';
import '../theme/app_theme.dart';
import 'glass_widgets.dart';

/// Action selected directly from the fullscreen inspection page.
enum FullscreenPreviewResult {
  none,
  keep,
  trash,
}

/// Interactive pinch-to-zoom image preview and full playback video viewer.
class FullscreenPreviewPage extends StatefulWidget {
  final AssetEntity asset;
  final ThumbnailCacheService thumbnailCache;

  const FullscreenPreviewPage({
    super.key,
    required this.asset,
    required this.thumbnailCache,
  });

  @override
  State<FullscreenPreviewPage> createState() => _FullscreenPreviewPageState();
}

class _FullscreenPreviewPageState extends State<FullscreenPreviewPage>
    with SingleTickerProviderStateMixin {
  final TransformationController _transformationController =
      TransformationController();
  late final AnimationController _zoomController;
  Animation<Matrix4>? _zoomAnimation;

  Uint8List? _imageBytes;
  bool _isLoadingHighRes = true;
  bool _failed = false;
  bool _chromeVisible = true;
  TapDownDetails? _doubleTapDetails;

  VideoPlayerController? _videoController;
  bool _isLoadingVideo = false;
  bool _videoFailed = false;
  bool _isMuted = false;
  bool _isDisposed = false;

  bool get _isVideo => widget.asset.type == AssetType.video;

  @override
  void initState() {
    super.initState();
    _zoomController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 240),
    )..addListener(() {
        final Animation<Matrix4>? anim = _zoomAnimation;
        if (anim != null) {
          _transformationController.value = anim.value;
        }
      });

    _imageBytes = widget.thumbnailCache.getBestAvailableCached(
      widget.asset.id,
      ThumbnailTier.preview,
    );
    _loadHighRes();
    if (_isVideo) {
      _isLoadingVideo = true;
      _initVideo();
    }
  }

  @override
  void dispose() {
    _isDisposed = true;
    _videoController?.dispose();
    _zoomController.dispose();
    _transformationController.dispose();
    super.dispose();
  }

  Future<void> _initVideo() async {
    if (!_isVideo) return;
    if (mounted && !_isLoadingVideo) {
      setState(() {
        _isLoadingVideo = true;
        _videoFailed = false;
      });
    }

    final VideoPlayerController? controller =
        await createAssetVideoController(widget.asset, mixWithOthers: false);

    if (_isDisposed || !mounted) {
      await controller?.dispose();
      return;
    }

    if (controller == null) {
      setState(() {
        _isLoadingVideo = false;
        _videoFailed = true;
      });
      return;
    }

    await controller.setLooping(true);
    await controller.setVolume(_isMuted ? 0.0 : 1.0);
    await controller.play();

    if (_isDisposed || !mounted) {
      await controller.dispose();
      return;
    }

    setState(() {
      _videoController = controller;
      _isLoadingVideo = false;
      _videoFailed = false;
    });
  }

  Future<void> _togglePlayPause() async {
    final VideoPlayerController? controller = _videoController;
    if (controller == null || !controller.value.isInitialized) return;
    HapticFeedback.selectionClick();
    if (controller.value.isPlaying) {
      await controller.pause();
    } else {
      await controller.play();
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

  Future<void> _loadHighRes({bool forceRetry = false}) async {
    if (mounted && !_isLoadingHighRes) {
      setState(() {
        _isLoadingHighRes = true;
        if (forceRetry) _failed = false;
      });
    }

    final Uint8List? highRes = await widget.thumbnailCache.loadThumbnail(
      widget.asset,
      ThumbnailTier.preview,
      forceRetry: forceRetry,
    );

    if (!mounted) return;
    setState(() {
      _isLoadingHighRes = false;
      if (highRes != null) {
        _imageBytes = highRes;
        _failed = false;
      } else if (_imageBytes == null) {
        _failed = true;
      }
    });
  }

  void _handleDoubleTap() {
    final Matrix4 current = _transformationController.value;
    final bool isZoomed = current.getMaxScaleOnAxis() > 1.05;
    final Matrix4 target;

    if (isZoomed) {
      target = Matrix4.identity();
    } else {
      final Offset pos = _doubleTapDetails?.localPosition ?? Offset.zero;
      final Size? viewportSize = context.size;
      const double scale = 2.6;
      double tx = -pos.dx * (scale - 1);
      double ty = -pos.dy * (scale - 1);
      if (viewportSize != null) {
        tx = tx.clamp(-viewportSize.width * (scale - 1), 0.0);
        ty = ty.clamp(-viewportSize.height * (scale - 1), 0.0);
      }
      target = Matrix4.identity()
        ..setEntry(0, 0, scale)
        ..setEntry(1, 1, scale)
        ..setEntry(0, 3, tx)
        ..setEntry(1, 3, ty);
    }

    _zoomAnimation = Matrix4Tween(begin: current, end: target).animate(
      CurvedAnimation(parent: _zoomController, curve: Curves.easeOutCubic),
    );
    _zoomController.forward(from: 0.0);
    HapticFeedback.selectionClick();
  }

  Widget _buildCenterMedia(Uint8List? bytes) {
    final VideoPlayerController? controller = _videoController;
    if (_isVideo && controller != null && controller.value.isInitialized) {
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
      return AspectRatio(
        aspectRatio: controller.value.aspectRatio > 0
            ? controller.value.aspectRatio
            : 16 / 9,
        child: VideoPlayer(controller),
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
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(
            Icons.cloud_off_rounded,
            size: 44,
            color: Colors.white.withAlpha(140),
          ),
          const SizedBox(height: 12),
          const Text(
            'Preview unavailable',
            style: TextStyle(color: Colors.white70),
          ),
          const SizedBox(height: 12),
          FilledButton.tonal(
            onPressed: () => _loadHighRes(forceRetry: true),
            child: const Text('Retry'),
          ),
        ],
      );
    }

    return const CircularProgressIndicator();
  }

  Widget _buildVideoPlaybackBar(VideoPlayerController controller) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: GlassSurface(
        borderRadius: 20,
        backgroundAlpha: 175,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        child: ValueListenableBuilder<VideoPlayerValue>(
          valueListenable: controller,
          builder: (BuildContext context, VideoPlayerValue value, _) {
            final int totalSec = value.duration.inSeconds > 0
                ? value.duration.inSeconds
                : widget.asset.duration;
            final int currentSec =
                value.position.inSeconds.clamp(0, totalSec > 0 ? totalSec : 0);

            return Row(
              children: <Widget>[
                IconButton(
                  onPressed: _togglePlayPause,
                  visualDensity: VisualDensity.compact,
                  icon: Icon(
                    value.isPlaying
                        ? Icons.pause_rounded
                        : Icons.play_arrow_rounded,
                    color: Colors.white,
                  ),
                  tooltip: value.isPlaying ? 'Pause' : 'Play',
                ),
                Text(
                  formatMediaDuration(currentSec),
                  style: TextStyle(
                    fontSize: 11.5,
                    color: Colors.white.withAlpha(200),
                    fontFeatures: const <FontFeature>[
                      FontFeature.tabularFigures(),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: VideoProgressIndicator(
                    controller,
                    allowScrubbing: true,
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    colors: VideoProgressColors(
                      playedColor: AppTheme.keepAccent,
                      bufferedColor: Colors.white.withAlpha(65),
                      backgroundColor: Colors.white.withAlpha(30),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  formatMediaDuration(totalSec),
                  style: TextStyle(
                    fontSize: 11.5,
                    color: Colors.white.withAlpha(165),
                    fontFeatures: const <FontFeature>[
                      FontFeature.tabularFigures(),
                    ],
                  ),
                ),
                IconButton(
                  onPressed: _toggleMute,
                  visualDensity: VisualDensity.compact,
                  icon: Icon(
                    _isMuted
                        ? Icons.volume_off_rounded
                        : Icons.volume_up_rounded,
                    size: 20,
                    color: Colors.white.withAlpha(220),
                  ),
                  tooltip: _isMuted ? 'Unmute' : 'Mute',
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final Uint8List? bytes = _imageBytes;
    final VideoPlayerController? videoController = _videoController;
    final bool videoReady =
        _isVideo && videoController != null && videoController.value.isInitialized;

    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => setState(() => _chromeVisible = !_chromeVisible),
            onDoubleTapDown: (TapDownDetails details) =>
                _doubleTapDetails = details,
            onDoubleTap: _handleDoubleTap,
            child: InteractiveViewer(
              transformationController: _transformationController,
              minScale: 1.0,
              maxScale: 4.5,
              child: Center(
                child: _buildCenterMedia(bytes),
              ),
            ),
          ),

          // Center play/pause overlay for videos
          if (_isVideo && (videoReady || _isLoadingVideo || _videoFailed))
            Center(
              child: _isLoadingVideo
                  ? GlassSurface(
                      borderRadius: 999,
                      backgroundAlpha: 165,
                      padding: const EdgeInsets.all(16),
                      child: const SizedBox(
                        width: 28,
                        height: 28,
                        child: CircularProgressIndicator(strokeWidth: 2.4),
                      ),
                    )
                  : _videoFailed
                      ? GlassSurface(
                          borderRadius: 20,
                          backgroundAlpha: 175,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 12,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              Icon(
                                Icons.videocam_off_rounded,
                                size: 18,
                                color: Colors.white.withAlpha(200),
                              ),
                              const SizedBox(width: 8),
                              const Text('Could not play video'),
                              const SizedBox(width: 8),
                              TextButton(
                                onPressed: _initVideo,
                                child: const Text('Retry'),
                              ),
                            ],
                          ),
                        )
                      : videoReady && videoController != null
                          ? ValueListenableBuilder<VideoPlayerValue>(
                              valueListenable: videoController,
                              builder: (
                                BuildContext context,
                                VideoPlayerValue value,
                                _,
                              ) {
                                final bool showOverlay =
                                    !value.isPlaying || _chromeVisible;
                                return IgnorePointer(
                                  ignoring: !showOverlay,
                                  child: AnimatedOpacity(
                                    duration: const Duration(milliseconds: 180),
                                    opacity: showOverlay ? 1.0 : 0.0,
                                    child: GlassSurface(
                                      borderRadius: 999,
                                      backgroundAlpha: 155,
                                      child: IconButton(
                                        iconSize: 38,
                                        padding: const EdgeInsets.all(14),
                                        onPressed: _togglePlayPause,
                                        icon: Icon(
                                          value.isPlaying
                                              ? Icons.pause_rounded
                                              : Icons.play_arrow_rounded,
                                          color: Colors.white,
                                        ),
                                      ),
                                    ),
                                  ),
                                );
                              },
                            )
                          : const SizedBox.shrink(),
            ),

          // Top frosted header — slides & fades completely off-screen on all devices
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: IgnorePointer(
              ignoring: !_chromeVisible,
              child: AnimatedOpacity(
                duration: const Duration(milliseconds: 180),
                opacity: _chromeVisible ? 1.0 : 0.0,
                child: AnimatedSlide(
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  offset: _chromeVisible ? Offset.zero : const Offset(0, -1.35),
                  child: SafeArea(
                    bottom: false,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                      child: Row(
                        children: <Widget>[
                          GlassSurface(
                            borderRadius: 999,
                            backgroundAlpha: 170,
                            child: IconButton(
                              onPressed: () => Navigator.of(context)
                                  .pop(FullscreenPreviewResult.none),
                              icon: const Icon(Icons.close_rounded),
                              tooltip: 'Close preview',
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: GlassSurface(
                              borderRadius: 18,
                              backgroundAlpha: 165,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 10,
                              ),
                              child: Row(
                                children: <Widget>[
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      mainAxisSize: MainAxisSize.min,
                                      children: <Widget>[
                                        Text(
                                          formatAssetTimestamp(
                                            widget.asset.createDateTime,
                                          ),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          _isVideo
                                              ? 'Video • ${formatAssetDimensions(widget.asset)}'
                                              : '${formatAssetDimensions(widget.asset)} • Double-tap to zoom',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 11,
                                            color: Colors.white.withAlpha(155),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  if (!_isVideo &&
                                      _isLoadingHighRes) ...<Widget>[
                                    const SizedBox(width: 8),
                                    const SizedBox(
                                      width: 14,
                                      height: 14,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 1.8,
                                      ),
                                    ),
                                  ],
                                  if (_isVideo ||
                                      widget.asset.isLivePhoto) ...<Widget>[
                                    const SizedBox(width: 8),
                                    MediaTypeBadge(asset: widget.asset),
                                  ],
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),

          // Bottom playback controls + quick decision bar
          Positioned(
            bottom: 0,
            left: 0,
            right: 0,
            child: IgnorePointer(
              ignoring: !_chromeVisible,
              child: AnimatedOpacity(
                duration: const Duration(milliseconds: 180),
                opacity: _chromeVisible ? 1.0 : 0.0,
                child: AnimatedSlide(
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  offset: _chromeVisible ? Offset.zero : const Offset(0, 1.35),
                  child: SafeArea(
                    top: false,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(20, 0, 20, 18),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          if (videoReady)
                            _buildVideoPlaybackBar(videoController!),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: <Widget>[
                              Expanded(
                                child: GlassSurface(
                                  borderRadius: 999,
                                  tint: AppTheme.trashAccent,
                                  borderColor: AppTheme.trashAccent,
                                  backgroundAlpha: 55,
                                  borderAlpha: 110,
                                  child: InkWell(
                                    borderRadius: BorderRadius.circular(999),
                                    onTap: () {
                                      HapticFeedback.lightImpact();
                                      Navigator.of(context)
                                          .pop(FullscreenPreviewResult.trash);
                                    },
                                    child: const Padding(
                                      padding:
                                          EdgeInsets.symmetric(vertical: 14),
                                      child: Row(
                                        mainAxisAlignment:
                                            MainAxisAlignment.center,
                                        children: <Widget>[
                                          Icon(
                                            Icons.delete_outline_rounded,
                                            color: AppTheme.trashAccent,
                                          ),
                                          SizedBox(width: 8),
                                          Text(
                                            'Move to Trash',
                                            style: TextStyle(
                                              color: AppTheme.trashAccent,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 14),
                              Expanded(
                                child: GlassSurface(
                                  borderRadius: 999,
                                  tint: AppTheme.keepAccent,
                                  borderColor: AppTheme.keepAccent,
                                  backgroundAlpha: 55,
                                  borderAlpha: 110,
                                  child: InkWell(
                                    borderRadius: BorderRadius.circular(999),
                                    onTap: () {
                                      HapticFeedback.lightImpact();
                                      Navigator.of(context)
                                          .pop(FullscreenPreviewResult.keep);
                                    },
                                    child: const Padding(
                                      padding:
                                          EdgeInsets.symmetric(vertical: 14),
                                      child: Row(
                                        mainAxisAlignment:
                                            MainAxisAlignment.center,
                                        children: <Widget>[
                                          Icon(
                                            Icons.favorite_rounded,
                                            color: AppTheme.keepAccent,
                                          ),
                                          SizedBox(width: 8),
                                          Text(
                                            'Keep',
                                            style: TextStyle(
                                              color: AppTheme.keepAccent,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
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
