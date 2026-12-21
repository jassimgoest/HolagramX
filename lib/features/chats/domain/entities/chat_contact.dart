class ChatContact {
  // معرّف المستخدم الآخر في Supabase
  final String id;

  // معرّف المحادثة في Supabase
  final String? conversationId;

  final String name;
  final String username;
  final String? avatarUrl;

  final String lastMessage;
  final DateTime lastMessageAt;
  final int unreadCount;

  const ChatContact({
    required this.id,
    required this.name,
    required this.lastMessage,
    required this.lastMessageAt,
    this.username = '',
    this.avatarUrl,
    this.conversationId,
    this.unreadCount = 0,
  });

  ChatContact copyWith({
    String? name,
    String? username,
    String? avatarUrl,
    String? conversationId,
    String? lastMessage,
    DateTime? lastMessageAt,
    int? unreadCount,
  }) {
    return ChatContact(
      id: id,
      name: name ?? this.name,
      username: username ?? this.username,
      avatarUrl: avatarUrl ?? this.avatarUrl,
      conversationId: conversationId ?? this.conversationId,
      lastMessage: lastMessage ?? this.lastMessage,
      lastMessageAt: lastMessageAt ?? this.lastMessageAt,
      unreadCount: unreadCount ?? this.unreadCount,
    );
  }
}
