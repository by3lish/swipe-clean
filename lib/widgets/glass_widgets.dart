import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:photo_manager/photo_manager.dart';

import '../models/gallery_models.dart';
import '../services/thumbnail_cache.dart';
import '../theme/app_theme.dart';

/// Frosted dark-glass container used for floating bars, pills, and modals.
class GlassSurface extends StatelessWidget {
  final Widget child;
  final double borderRadius;
  final EdgeInsetsGeometry? padding;
  final Color? tint;
  final Color? borderColor;
  final int backgroundAlpha;
  final int borderAlpha;
  final double blurSigma;

  const GlassSurface({
    super.key,
    required this.child,
    this.borderRadius = 20,
    this.padding,
    this.tint,
    this.borderColor,
    this.backgroundAlpha = 185,
    this.borderAlpha = 28,
    this.blurSigma = 16,
  });

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(borderRadius),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma),
        child: Container(
          padding: padding,
          decoration: AppTheme.glassPanel(
            radius: borderRadius,
            tint: tint,
            borderColor: borderColor,
            backgroundAlpha: backgroundAlpha,
            borderAlpha: borderAlpha,
          ),
          child: Material(
            type: MaterialType.transparency,
            child: child,
          ),
        ),
      ),
    );
  }
}

/// Compact badge highlighting videos (with duration) or iOS Live Photos.
class MediaTypeBadge extends StatelessWidget {
  final AssetEntity asset;
  final bool compact;

  const MediaTypeBadge({
    super.key,
    required this.asset,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    final bool isVideo = asset.type == AssetType.video;
    final bool isLivePhoto = !isVideo && asset.isLivePhoto;

    if (!isVideo && !isLivePhoto) {
      return const SizedBox.shrink();
    }

    final IconData icon =
        isVideo ? Icons.play_arrow_rounded : Icons.motion_photos_on_rounded;
    final String label = isVideo
        ? formatMediaDuration(asset.duration)
        : (compact ? 'LIVE' : 'LIVE PHOTO');

    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 6 : 10,
        vertical: compact ? 3 : 5,
      ),
      decoration: BoxDecoration(
        color: Colors.black.withAlpha(175),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: Colors.white.withAlpha(36),
          width: 0.8,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(
            icon,
            size: compact ? 13 : 15,
            color: isVideo ? Colors.white : AppTheme.keepAccent,
          ),
          const SizedBox(width: 3),
          Text(
            label,
            style: TextStyle(
              color: Colors.white,
              fontSize: compact ? 10 : 11.5,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.3,
            ),
          ),
        ],
      ),
    );
  }
}

/// Flicker-free grid thumbnail widget backed by [ThumbnailCacheService].
class CachedGridThumbnail extends StatefulWidget {
  final String assetId;
  final AssetEntity? initialEntity;
  final ThumbnailCacheService thumbnailCache;
  final void Function(AssetEntity entity)? onEntityResolved;

  const CachedGridThumbnail({
    super.key,
    required this.assetId,
    this.initialEntity,
    required this.thumbnailCache,
    this.onEntityResolved,
  });

  @override
  State<CachedGridThumbnail> createState() => _CachedGridThumbnailState();
}

class _CachedGridThumbnailState extends State<CachedGridThumbnail> {
  Uint8List? _bytes;
  bool _failed = false;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant CachedGridThumbnail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.assetId != widget.assetId ||
        (oldWidget.initialEntity == null && widget.initialEntity != null)) {
      _bytes = null;
      _failed = false;
      _load();
    }
  }

  Future<void> _load() async {
    final Uint8List? cached =
        widget.thumbnailCache.getCached(widget.assetId, ThumbnailTier.grid);
    if (cached != null) {
      if (mounted) {
        setState(() {
          _bytes = cached;
          _failed = false;
        });
      }
      return;
    }

    if (_loading) return;
    _loading = true;

    try {
      final bool hadInitial = widget.initialEntity != null;
      AssetEntity? entity = widget.initialEntity;
      entity ??= await AssetEntity.fromId(widget.assetId);
      if (entity != null) {
        if (!hadInitial) {
          widget.onEntityResolved?.call(entity);
        }
        final Uint8List? loaded = await widget.thumbnailCache
            .loadThumbnail(entity, ThumbnailTier.grid);
        if (!mounted) return;
        setState(() {
          _bytes = loaded;
          _failed = loaded == null;
        });
      } else {
        if (!mounted) return;
        setState(() => _failed = true);
      }
    } catch (_) {
      if (mounted) {
        setState(() => _failed = true);
      }
    } finally {
      _loading = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final Uint8List? bytes = _bytes;
    if (bytes != null) {
      return Image.memory(
        bytes,
        fit: BoxFit.cover,
        gaplessPlayback: true,
      );
    }
    if (_failed) {
      return Container(
        color: AppTheme.obsidianElevated,
        alignment: Alignment.center,
        child: Icon(
          Icons.broken_image_outlined,
          color: Colors.white.withAlpha(80),
          size: 22,
        ),
      );
    }
    return Container(
      color: Colors.white.withAlpha(12),
    );
  }
}
