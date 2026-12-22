import 'package:flutter_test/flutter_test.dart';

import 'package:holagramx/features/chats/domain/entities/chat_contact.dart';
import 'package:holagramx/features/chats/domain/entities/chat_message.dart';
import 'package:holagramx/features/chats/domain/entities/group_chat.dart';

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

  group('Group chat entities', () {
    test('parses a mutual-follow candidate', () {
      final candidate = GroupCandidate.fromMap({
        'id': 'user-456',
        'full_name': 'Sara Ali',
        'username': 'sara',
        'avatar_url': null,
      });

      expect(candidate.id, 'user-456');
      expect(candidate.name, 'Sara Ali');
      expect(candidate.username, 'sara');
    });

    test('parses a group message and identifies its sender', () {
      final message = GroupChatMessage.fromMap(
        {
          'id': 'message-456',
          'group_id': 'group-123',
          'sender_id': 'user-456',
          'content': 'Hello everyone',
          'message_type': 'text',
          'media_path': null,
          'created_at': '2026-12-23T10:00:00.000Z',
        },
        currentUserId: 'user-456',
        senderName: 'Sara',
      );

      expect(message.groupId, 'group-123');
      expect(message.senderName, 'Sara');
      expect(message.isMe, isTrue);
      expect(message.content, 'Hello everyone');
    });
  });
}
