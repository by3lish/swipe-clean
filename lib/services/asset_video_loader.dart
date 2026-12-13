import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:video_player/video_player.dart';

/// Creates and initializes a [VideoPlayerController] for a photo-library video.
///
/// Prefers [AssetEntity.getMediaUrl] to avoid duplicating large videos on iOS,
/// falling back to [AssetEntity.file] if direct media URL playback fails.
Future<VideoPlayerController?> createAssetVideoController(
  AssetEntity asset, {
  bool mixWithOthers = true,
}) async {
  if (asset.type != AssetType.video) return null;

  final VideoPlayerOptions options = VideoPlayerOptions(
    mixWithOthers: mixWithOthers,
  );

  try {
    final String? mediaUrl = await asset.getMediaUrl();
    if (mediaUrl != null && mediaUrl.isNotEmpty) {
      final VideoPlayerController? urlController = await _tryInitFromPathOrUrl(
        mediaUrl,
        options,
      );
      if (urlController != null) {
        return urlController;
      }
    }
  } catch (e) {
    debugPrint('SwipeClean: getMediaUrl failed for ${asset.id}: $e');
  }

  try {
    final File? file = await asset.file;
    if (file != null) {
      final VideoPlayerController controller = VideoPlayerController.file(
        file,
        videoPlayerOptions: options,
      );
      try {
        await controller.initialize();
        return controller;
      } catch (e) {
        await controller.dispose();
        debugPrint('SwipeClean: Video file init failed for ${asset.id}: $e');
      }
    }
  } catch (e) {
    debugPrint('SwipeClean: asset.file lookup failed for ${asset.id}: $e');
  }

  return null;
}

Future<VideoPlayerController?> _tryInitFromPathOrUrl(
  String rawUrl,
  VideoPlayerOptions options,
) async {
  final Uri? uri = Uri.tryParse(rawUrl);
  final VideoPlayerController controller;

  if (uri != null && uri.scheme == 'file') {
    controller = VideoPlayerController.file(
      File.fromUri(uri),
      videoPlayerOptions: options,
    );
  } else if (uri != null &&
      (uri.scheme == 'http' || uri.scheme == 'https')) {
    controller = VideoPlayerController.networkUrl(
      uri,
      videoPlayerOptions: options,
    );
  } else {
    controller = VideoPlayerController.file(
      File(rawUrl),
      videoPlayerOptions: options,
    );
  }

  try {
    await controller.initialize();
    return controller;
  } catch (e) {
    await controller.dispose();
    debugPrint('SwipeClean: Direct mediaUrl init failed ($rawUrl): $e');
    return null;
  }
}
