class Post {
  final String id;
  final String userId;
  final String caption;
  final String mediaPath;
  final String mediaType;
  final DateTime createdAt;
  final int likesCount;
  final int followersCount;
  final int commentsCount;

  final String mediaUrl;
  final String fullName;
  final String username;
  final String? avatarUrl;

  final bool isLiked;
  final bool isFollowing;
  final bool isFollowRequested;

  const Post({
    required this.id,
    required this.userId,
    required this.caption,
    required this.mediaPath,
    required this.mediaType,
    required this.createdAt,
    required this.likesCount,
    this.followersCount = 0,
    this.commentsCount = 0,
    this.mediaUrl = '',
    this.fullName = '',
    this.username = '',
    this.avatarUrl,
    this.isLiked = false,
    this.isFollowing = false,
    this.isFollowRequested = false,
  });
}
