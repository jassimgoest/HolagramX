import '../../../../shared/utils/formatters.dart';

/// A short vertical video.
class Pulse {
  final String id;
  final String userId;
  final String caption;
  final String videoPath;
  final String? thumbnailPath;
  final int? durationMs;
  final int? width;
  final int? height;
  final DateTime createdAt;
  final int likesCount;
  final int commentsCount;
  final bool isLiked;

  final String fullName;
  final String username;
  final String? avatarUrl;

  const Pulse({
    required this.id,
    required this.userId,
    required this.caption,
    required this.videoPath,
    required this.createdAt,
    this.thumbnailPath,
    this.durationMs,
    this.width,
    this.height,
    this.likesCount = 0,
    this.commentsCount = 0,
    this.isLiked = false,
    this.fullName = '',
    this.username = '',
    this.avatarUrl,
  });

  String get displayName => displayNameOf(fullName, username);

  /// width / height of the video, or a phone-portrait default.
  double get aspectRatio {
    final w = width;
    final h = height;

    if (w == null || h == null || w <= 0 || h <= 0) return 9 / 16;
    return w / h;
  }

  factory Pulse.fromRow(Map<String, dynamic> row) {
    return Pulse(
      id: row['id'] as String,
      userId: row['user_id'] as String,
      caption: row['caption'] as String? ?? '',
      videoPath: row['video_path'] as String,
      thumbnailPath: row['thumbnail_path'] as String?,
      durationMs: (row['duration_ms'] as num?)?.toInt(),
      width: (row['width'] as num?)?.toInt(),
      height: (row['height'] as num?)?.toInt(),
      createdAt: DateTime.parse(row['created_at'] as String).toLocal(),
      likesCount: (row['likes_count'] as num?)?.toInt() ?? 0,
      commentsCount: (row['comments_count'] as num?)?.toInt() ?? 0,
      isLiked: row['is_liked'] as bool? ?? false,
      fullName: row['full_name'] as String? ?? '',
      username: row['username'] as String? ?? '',
      avatarUrl: row['avatar_url'] as String?,
    );
  }

  Pulse copyWith({int? likesCount, int? commentsCount, bool? isLiked}) {
    return Pulse(
      id: id,
      userId: userId,
      caption: caption,
      videoPath: videoPath,
      thumbnailPath: thumbnailPath,
      durationMs: durationMs,
      width: width,
      height: height,
      createdAt: createdAt,
      likesCount: likesCount ?? this.likesCount,
      commentsCount: commentsCount ?? this.commentsCount,
      isLiked: isLiked ?? this.isLiked,
      fullName: fullName,
      username: username,
      avatarUrl: avatarUrl,
    );
  }
}
