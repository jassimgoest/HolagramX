class ChatMessage {
  final String id;
  final String text;
  final bool isMe;
  final DateTime createdAt;

  final String messageType;
  final String? mediaPath;

  final String? senderId;
  final String? conversationId;

  /// When the other person opened the chat and saw this message.
  final DateTime? readAt;

  const ChatMessage({
    required this.id,
    required this.text,
    required this.isMe,
    required this.createdAt,
    this.messageType = 'text',
    this.mediaPath,
    this.senderId,
    this.conversationId,
    this.readAt,
  });

  bool get isRead => readAt != null;

  ChatMessage copyWith({DateTime? readAt}) {
    return ChatMessage(
      id: id,
      text: text,
      isMe: isMe,
      createdAt: createdAt,
      messageType: messageType,
      mediaPath: mediaPath,
      senderId: senderId,
      conversationId: conversationId,
      readAt: readAt ?? this.readAt,
    );
  }
}
