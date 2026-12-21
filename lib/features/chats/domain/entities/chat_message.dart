class ChatMessage {
  final String id;
  final String text;
  final bool isMe;
  final DateTime createdAt;

  final String messageType;
  final String? mediaPath;

  final String? senderId;
  final String? conversationId;

  const ChatMessage({
    required this.id,
    required this.text,
    required this.isMe,
    required this.createdAt,
    this.messageType = 'text',
    this.mediaPath,
    this.senderId,
    this.conversationId,
  });
}
