import '../../../../shared/utils/formatters.dart';

/// What a comment is attached to.
enum CommentKind { post, pulse }

class Comment {
  final String id;
  final String userId;
  final String body;
  final DateTime createdAt;
  final String fullName;
  final String username;
  final String? avatarUrl;

  const Comment({
    required this.id,
    required this.userId,
    required this.body,
    required this.createdAt,
    this.fullName = '',
    this.username = '',
    this.avatarUrl,
  });

  String get displayName => displayNameOf(fullName, username);

  factory Comment.fromRow(Map<String, dynamic> row) {
    return Comment(
      id: row['id'] as String,
      userId: row['user_id'] as String,
      body: row['body'] as String? ?? '',
      createdAt: DateTime.parse(row['created_at'] as String).toLocal(),
      fullName: row['full_name'] as String? ?? '',
      username: row['username'] as String? ?? '',
      avatarUrl: row['avatar_url'] as String?,
    );
  }
}
