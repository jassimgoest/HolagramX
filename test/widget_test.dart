import 'package:flutter_test/flutter_test.dart';

import 'package:holagramx/features/chats/domain/entities/chat_contact.dart';
import 'package:holagramx/features/chats/domain/entities/chat_message.dart';

void main() {
  group('ChatContact tests', () {
    test('Creates a contact with correct information', () {
      final contact = ChatContact(
        id: 'user-123',
        conversationId: 'conversation-123',
        name: 'Ahmed',
        username: 'ahmed',
        lastMessage: 'Hello',
        lastMessageAt: DateTime(2026, 12, 21),
      );

      expect(contact.id, 'user-123');
      expect(contact.conversationId, 'conversation-123');
      expect(contact.name, 'Ahmed');
      expect(contact.username, 'ahmed');
      expect(contact.lastMessage, 'Hello');
    });

    test('copyWith updates contact information', () {
      final contact = ChatContact(
        id: 'user-123',
        name: 'Ahmed',
        lastMessage: 'Hello',
        lastMessageAt: DateTime(2026, 12, 21),
      );

      final updated = contact.copyWith(lastMessage: 'New message');

      expect(updated.id, 'user-123');
      expect(updated.lastMessage, 'New message');
    });
  });

  group('ChatMessage tests', () {
    test('Creates a text message correctly', () {
      final message = ChatMessage(
        id: 'message-123',
        text: 'Hello HolagramX',
        isMe: true,
        createdAt: DateTime(2026, 12, 21),
        senderId: 'user-123',
        conversationId: 'conversation-123',
      );

      expect(message.id, 'message-123');
      expect(message.text, 'Hello HolagramX');
      expect(message.isMe, true);
      expect(message.senderId, 'user-123');
      expect(message.conversationId, 'conversation-123');
      expect(message.messageType, 'text');
    });
  });
}
