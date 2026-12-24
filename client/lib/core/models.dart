enum VideoQuality {
  high,
  low;

  String get key => name;
}

enum QualityPreference {
  auto,
  high,
  low;

  static QualityPreference fromString(String? raw) {
    switch (raw) {
      case 'high':
        return QualityPreference.high;
      case 'low':
        return QualityPreference.low;
      default:
        return QualityPreference.auto;
    }
  }
}

class MediaItem {
  const MediaItem({
    required this.id,
    required this.title,
    required this.description,
    required this.mediaType,
    required this.mediaPath,
    required this.mediaSize,
    this.mediaPathLow,
    this.mediaSizeLow,
    required this.coverPath,
    required this.durationSec,
    this.width,
    this.height,
    required this.authorName,
    required this.likeCount,
    required this.isLiked,
    required this.commentCount,
    required this.createdAt,
  });

  final String id;
  final String title;
  final String description;
  final String mediaType;
  final String mediaPath;
  final int mediaSize;
  final String? mediaPathLow;
  final int? mediaSizeLow;
  final String coverPath;
  final double durationSec;
  final int? width;
  final int? height;
  final String authorName;
  final int likeCount;
  final bool isLiked;
  final int commentCount;
  final String createdAt;

  double get aspectRatio {
    if (width != null && height != null && width! > 0 && height! > 0) {
      return width! / height!;
    }
    return 9 / 16;
  }

  /// Estimated average bitrate in bits per second for 720p stream.
  double get highBitrateBps {
    if (durationSec <= 0 || mediaSize <= 0) return 1_000_000;
    return (mediaSize * 8) / durationSec;
  }

  String pathForQuality(VideoQuality quality) {
    if (quality == VideoQuality.low && mediaPathLow != null && mediaPathLow!.isNotEmpty) {
      return mediaPathLow!;
    }
    return mediaPath;
  }

  int sizeForQuality(VideoQuality quality) {
    if (quality == VideoQuality.low && mediaSizeLow != null && mediaSizeLow! > 0) {
      return mediaSizeLow!;
    }
    return mediaSize;
  }

  MediaItem copyWith({
    int? likeCount,
    bool? isLiked,
    int? commentCount,
  }) {
    return MediaItem(
      id: id,
      title: title,
      description: description,
      mediaType: mediaType,
      mediaPath: mediaPath,
      mediaSize: mediaSize,
      mediaPathLow: mediaPathLow,
      mediaSizeLow: mediaSizeLow,
      coverPath: coverPath,
      durationSec: durationSec,
      width: width,
      height: height,
      authorName: authorName,
      likeCount: likeCount ?? this.likeCount,
      isLiked: isLiked ?? this.isLiked,
      commentCount: commentCount ?? this.commentCount,
      createdAt: createdAt,
    );
  }

  factory MediaItem.fromJson(Map<String, dynamic> json) {
    return MediaItem(
      id: json['id'] as String,
      title: json['title'] as String,
      description: (json['description'] as String?) ?? '',
      mediaType: json['media_type'] as String,
      mediaPath: json['media_path'] as String,
      mediaSize: (json['media_size'] as num).toInt(),
      mediaPathLow: json['media_path_low'] as String?,
      mediaSizeLow: (json['media_size_low'] as num?)?.toInt(),
      coverPath: json['cover_path'] as String,
      durationSec: (json['duration_sec'] as num).toDouble(),
      width: (json['width'] as num?)?.toInt(),
      height: (json['height'] as num?)?.toInt(),
      authorName: json['author_name'] as String,
      likeCount: (json['like_count'] as num).toInt(),
      isLiked: (json['is_liked'] as bool?) ?? false,
      commentCount: (json['comment_count'] as num).toInt(),
      createdAt: json['created_at'] as String,
    );
  }
}

class FeedPage {
  const FeedPage({required this.items, this.nextCursor});

  final List<MediaItem> items;
  final String? nextCursor;

  factory FeedPage.fromJson(Map<String, dynamic> json) {
    final raw = (json['items'] as List<dynamic>?) ?? const [];
    return FeedPage(
      items: raw.map((e) => MediaItem.fromJson(e as Map<String, dynamic>)).toList(),
      nextCursor: json['next_cursor'] as String?,
    );
  }
}

class LikeState {
  const LikeState({
    required this.mediaId,
    required this.isLiked,
    required this.likeCount,
  });

  final String mediaId;
  final bool isLiked;
  final int likeCount;

  factory LikeState.fromJson(Map<String, dynamic> json) {
    return LikeState(
      mediaId: json['media_id'] as String,
      isLiked: json['is_liked'] as bool,
      likeCount: (json['like_count'] as num).toInt(),
    );
  }
}

class CommentItem {
  const CommentItem({
    required this.id,
    required this.clientId,
    required this.mediaId,
    required this.authorName,
    required this.content,
    required this.createdAt,
  });

  final int id;
  final String clientId;
  final String mediaId;
  final String authorName;
  final String content;
  final String createdAt;

  factory CommentItem.fromJson(Map<String, dynamic> json) {
    return CommentItem(
      id: (json['id'] as num).toInt(),
      clientId: json['client_id'] as String,
      mediaId: json['media_id'] as String,
      authorName: json['author_name'] as String,
      content: json['content'] as String,
      createdAt: json['created_at'] as String,
    );
  }
}

class CommentPage {
  const CommentPage({required this.items, this.nextCursor});

  final List<CommentItem> items;
  final String? nextCursor;

  factory CommentPage.fromJson(Map<String, dynamic> json) {
    final raw = (json['items'] as List<dynamic>?) ?? const [];
    return CommentPage(
      items: raw.map((e) => CommentItem.fromJson(e as Map<String, dynamic>)).toList(),
      nextCursor: json['next_cursor'] as String?,
    );
  }
}
