import '../../../../shared/utils/formatters.dart';

/// One person in a followers / following list.
class FollowListUser {
  final String id;
  final String fullName;
  final String username;
  final String? avatarUrl;
  final bool isFollowing;
  final bool isRequested;
  final bool isMe;

  const FollowListUser({
    required this.id,
    required this.fullName,
    required this.username,
    this.avatarUrl,
    this.isFollowing = false,
    this.isRequested = false,
    this.isMe = false,
  });

  String get displayName => displayNameOf(fullName, username);

  factory FollowListUser.fromRow(Map<String, dynamic> row) {
    return FollowListUser(
      id: row['id'] as String,
      fullName: row['full_name'] as String? ?? '',
      username: row['username'] as String? ?? '',
      avatarUrl: row['avatar_url'] as String?,
      isFollowing: row['is_following'] as bool? ?? false,
      isRequested: row['is_requested'] as bool? ?? false,
      isMe: row['is_me'] as bool? ?? false,
    );
  }

  FollowListUser copyWith({bool? isFollowing, bool? isRequested}) {
    return FollowListUser(
      id: id,
      fullName: fullName,
      username: username,
      avatarUrl: avatarUrl,
      isFollowing: isFollowing ?? this.isFollowing,
      isRequested: isRequested ?? this.isRequested,
      isMe: isMe,
    );
  }
}
