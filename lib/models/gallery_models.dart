import 'package:photo_manager/photo_manager.dart';

/// Records a single user swipe action for session-level undo.
class SwipeAction {
  final AssetEntity asset;
  final bool markedForDeletion;

  const SwipeAction({
    required this.asset,
    required this.markedForDeletion,
  });

  SwipeAction copyWith({
    AssetEntity? asset,
    bool? markedForDeletion,
  }) {
    return SwipeAction(
      asset: asset ?? this.asset,
      markedForDeletion: markedForDeletion ?? this.markedForDeletion,
    );
  }
}

/// Pairs a non-empty device album with its latest known item count.
class AlbumInfo {
  final AssetPathEntity album;
  final int count;

  const AlbumInfo({
    required this.album,
    required this.count,
  });
}

/// Summary of queued items for pre-deletion confirmation.
class DeletionSummary {
  final int totalCount;
  final int imageCount;
  final int videoCount;

  const DeletionSummary({
    required this.totalCount,
    required this.imageCount,
    required this.videoCount,
  });

  factory DeletionSummary.fromAssets(Iterable<AssetEntity> assets) {
    int images = 0;
    int videos = 0;
    int total = 0;
    for (final AssetEntity asset in assets) {
      total++;
      if (asset.type == AssetType.video) {
        videos++;
      } else {
        images++;
      }
    }
    return DeletionSummary(
      totalCount: total,
      imageCount: images,
      videoCount: videos,
    );
  }

  String describeItems() {
    if (imageCount > 0 && videoCount > 0) {
      return '$imageCount ${_pluralize(imageCount, 'photo')} and '
          '$videoCount ${_pluralize(videoCount, 'video')}';
    }
    if (videoCount > 0) {
      return '$videoCount ${_pluralize(videoCount, 'video')}';
    }
    return '$totalCount ${_pluralize(totalCount, 'photo')}';
  }

  static String _pluralize(int count, String singular) {
    return count == 1 ? singular : '${singular}s';
  }
}

/// Shared request type covering both photos and videos.
final RequestType kGalleryMediaRequestType = RequestType.fromTypes(
  const <RequestType>[RequestType.image, RequestType.video],
);

/// Shared permission option aligned with [kGalleryMediaRequestType].
const PermissionRequestOption kGalleryPermissionOption = PermissionRequestOption(
  androidPermission: AndroidPermission(
    type: RequestType.common,
    mediaLocation: false,
  ),
);

/// Formats a video duration in seconds as `m:ss` or `h:mm:ss`.
String formatMediaDuration(int totalSeconds) {
  final int clamped = totalSeconds < 0 ? 0 : totalSeconds;
  final int hours = clamped ~/ 3600;
  final int minutes = (clamped % 3600) ~/ 60;
  final int seconds = clamped % 60;
  final String ss = seconds.toString().padLeft(2, '0');
  if (hours > 0) {
    final String mm = minutes.toString().padLeft(2, '0');
    return '$hours:$mm:$ss';
  }
  return '$minutes:$ss';
}

const List<String> _kMonthNames = <String>[
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

/// Formats an asset creation timestamp cleanly for display overlays.
String formatAssetTimestamp(DateTime dateTime) {
  final DateTime local = dateTime.toLocal();
  if (local.year <= 1971) {
    return 'Unknown date';
  }
  final String month = _kMonthNames[local.month - 1];
  final String hh = local.hour.toString().padLeft(2, '0');
  final String mm = local.minute.toString().padLeft(2, '0');
  return '$month ${local.day}, ${local.year} • $hh:$mm';
}

/// Formats asset pixel dimensions, handling missing/zero values gracefully.
String formatAssetDimensions(AssetEntity asset) {
  if (asset.width <= 0 || asset.height <= 0) {
    return 'Unknown size';
  }
  return '${asset.width} × ${asset.height}';
}
