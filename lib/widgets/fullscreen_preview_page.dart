import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:photo_manager/photo_manager.dart';

import '../models/gallery_models.dart';
import '../services/thumbnail_cache.dart';
import '../theme/app_theme.dart';
import 'glass_widgets.dart';

/// Action selected directly from the fullscreen inspection page.
enum FullscreenPreviewResult {
  none,
  keep,
  trash,
}

/// Interactive pinch-to-zoom and high-resolution preview for an active asset.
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
  }

  @override
  void dispose() {
    _zoomController.dispose();
    _transformationController.dispose();
    super.dispose();
  }

  Future<void> _loadHighRes({bool forceRetry = false}) async {
    if (mounted) {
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

  @override
  Widget build(BuildContext context) {
    final bool isVideo = widget.asset.type == AssetType.video;
    final Uint8List? bytes = _imageBytes;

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
                child: bytes != null
                    ? Image.memory(
                        bytes,
                        fit: BoxFit.contain,
                        gaplessPlayback: true,
                      )
                    : _failed
                        ? Column(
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
                          )
                        : const CircularProgressIndicator(),
              ),
            ),
          ),

          // Top frosted header
          AnimatedPositioned(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOut,
            top: _chromeVisible ? 0 : -110,
            left: 0,
            right: 0,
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
                                crossAxisAlignment: CrossAxisAlignment.start,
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
                                    isVideo
                                        ? 'Video frame • ${formatAssetDimensions(widget.asset)}'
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
                            if (_isLoadingHighRes) ...<Widget>[
                              const SizedBox(width: 8),
                              const SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(
                                  strokeWidth: 1.8,
                                ),
                              ),
                            ],
                            if (isVideo ||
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

          // Bottom quick decision bar
          AnimatedPositioned(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOut,
            bottom: _chromeVisible ? 0 : -120,
            left: 0,
            right: 0,
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 18),
                child: Row(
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
                            padding: EdgeInsets.symmetric(vertical: 14),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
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
                            padding: EdgeInsets.symmetric(vertical: 14),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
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
              ),
            ),
          ),
        ],
      ),
    );
  }
}
