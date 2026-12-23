class GroupCandidate {
  final String id;
  final String name;
  final String username;
  final String? avatarUrl;

  const GroupCandidate({
    required this.id,
    required this.name,
    required this.username,
    this.avatarUrl,
  });

  factory GroupCandidate.fromMap(Map<String, dynamic> row) {
    final fullName = (row['full_name'] as String?)?.trim() ?? '';
    final username = row['username'] as String? ?? '';
    return GroupCandidate(
      id: row['id'] as String,
      name: fullName.isNotEmpty
          ? fullName
          : (username.isNotEmpty ? username : 'HolagramX User'),
      username: username,
      avatarUrl: row['avatar_url'] as String?,
    );
  }
}

class GroupSummary {
  final String id;
  final String name;
  final String createdBy;
  final int memberCount;
  final String myRole;
  final String lastMessage;
  final DateTime lastMessageAt;

  const GroupSummary({
    required this.id,
    required this.name,
    required this.createdBy,
    required this.memberCount,
    required this.myRole,
    required this.lastMessage,
    required this.lastMessageAt,
  });
}

class GroupChatMessage {
  final String id;
  final String groupId;
  final String senderId;
  final String senderName;
  final String? senderAvatar;
  final String content;
  final String messageType;
  final String? mediaPath;
  final DateTime createdAt;
  final bool isMe;

  const GroupChatMessage({
    required this.id,
    required this.groupId,
    required this.senderId,
    required this.senderName,
    required this.content,
    required this.messageType,
    required this.createdAt,
    required this.isMe,
    this.senderAvatar,
    this.mediaPath,
  });

  factory GroupChatMessage.fromMap(
    Map<String, dynamic> row, {
    required String currentUserId,
    String senderName = 'HolagramX User',
    String? senderAvatar,
  }) {
    final senderId = row['sender_id'] as String;
    return GroupChatMessage(
      id: row['id'] as String,
      groupId: row['group_id'] as String,
      senderId: senderId,
      senderName: senderName,
      senderAvatar: senderAvatar,
      content: row['content'] as String? ?? '',
      messageType: row['message_type'] as String? ?? 'text',
      mediaPath: row['media_path'] as String?,
      createdAt: DateTime.parse(row['created_at'] as String).toLocal(),
      isMe: senderId == currentUserId,
    );
  }
}
