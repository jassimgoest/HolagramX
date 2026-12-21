
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:image_picker/image_picker.dart';

import '../../data/repositories/chat_repository.dart';
import '../../domain/entities/chat_contact.dart';
import '../../domain/entities/chat_message.dart';

class ChatController extends ChangeNotifier {
  final ChatRepository repository;

  ChatController(this.repository);

  final List<ChatContact> _contacts = [];
  final Map<String, List<ChatMessage>> _messages = {};
  final Map<String, RealtimeChannel> _channels = {};

  RealtimeChannel? _inboxChannel;

  bool isLoading = false;
  String? errorMessage;

  List<ChatContact> get contacts => List.unmodifiable(_contacts);

  List<ChatMessage> messagesFor(String conversationId) {
    return List.unmodifiable(_messages[conversationId] ?? []);
  }

  Future<void> initialize() async {
    try {
      isLoading = true;
      errorMessage = null;
      notifyListeners();

      await repository.initialize();
      await refreshContacts();
      _subscribeToInbox();
    } catch (e) {
      errorMessage = e.toString();
    } finally {
      isLoading = false;
      notifyListeners();
    }
  }

  Future<void> refreshContacts() async {
    final freshContacts = await repository.getContacts();

    _contacts
      ..clear()
      ..addAll(freshContacts);

    _sortContacts();
    notifyListeners();
  }

  Future<List<ChatContact>> searchUsers(String query) {
    return repository.searchUsers(query);
  }

  Future<ChatContact> startConversation(String otherUserId) async {
    final contact = await repository.getOrCreateConversation(otherUserId);
    _upsertContact(contact);
    notifyListeners();
    return contact;
  }

  Future<void> openConversation(String conversationId) async {
    _subscribeToConversation(conversationId);

    final fetchedMessages = await repository.getMessages(conversationId);
    final current = _messages.putIfAbsent(conversationId, () => []);

    for (final message in fetchedMessages) {
      if (!current.any((item) => item.id == message.id)) {
        current.add(message);
      }
    }

    current.sort((a, b) => a.createdAt.compareTo(b.createdAt));
    notifyListeners();
  }

  void _subscribeToInbox() {
    if (_inboxChannel != null) return;

    _inboxChannel = repository.client
        .channel('chat-inbox-${repository.currentUserId}')
        .onPostgresChanges(
          event: PostgresChangeEvent.insert,
          schema: 'public',
          table: 'messages',
          callback: (payload) {
            _handleInboxMessage(payload.newRecord);
          },
        )
        .subscribe();
  }

  Future<void> _handleInboxMessage(
    Map<String, dynamic> row,
  ) async {
    try {
      final conversationId = row['conversation_id'] as String?;
      final senderId = row['sender_id'] as String?;

      if (conversationId == null || senderId == null) return;

      final contact = await repository.getContactForConversation(
        conversationId,
      );

      if (contact == null) return;

      _upsertContact(contact);

      final userId = repository.currentUserId;

      final message = ChatMessage(
        id: row['id'] as String,
        text: row['content'] as String? ?? '',
        isMe: senderId == userId,
        senderId: senderId,
        conversationId: conversationId,
        createdAt: DateTime.parse(
          row['created_at'] as String,
        ).toLocal(),
        messageType: row['message_type'] as String? ?? 'text',
        mediaPath: row['media_path'] as String?,
      );

      _addMessageIfMissing(message);
      notifyListeners();
    } catch (e) {
      debugPrint('Inbox realtime error: $e');
    }
  }

  void _subscribeToConversation(String conversationId) {
    if (_channels.containsKey(conversationId)) return;

    final channel = repository.client
        .channel('chat-$conversationId')
        .onPostgresChanges(
          event: PostgresChangeEvent.insert,
          schema: 'public',
          table: 'messages',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'conversation_id',
            value: conversationId,
          ),
          callback: (payload) {
            final row = payload.newRecord;
            final senderId = row['sender_id'] as String?;
            if (senderId == null) return;

            final message = ChatMessage(
              id: row['id'] as String,
              text: row['content'] as String? ?? '',
              isMe: senderId == repository.currentUserId,
              senderId: senderId,
              conversationId: conversationId,
              createdAt: DateTime.parse(
                row['created_at'] as String,
              ).toLocal(),
              messageType: row['message_type'] as String? ?? 'text',
              mediaPath: row['media_path'] as String?,
            );

            _addMessageIfMissing(message);
            notifyListeners();
          },
        )
        .subscribe();

    _channels[conversationId] = channel;
  }

  void _addMessageIfMissing(ChatMessage message) {
    final conversationId = message.conversationId;
    if (conversationId == null) return;

    final list = _messages.putIfAbsent(conversationId, () => []);

    if (list.any((item) => item.id == message.id)) return;

    list.add(message);
    list.sort((a, b) => a.createdAt.compareTo(b.createdAt));
  }

  void _upsertContact(ChatContact contact) {
    final index = _contacts.indexWhere(
      (item) => item.conversationId == contact.conversationId ||
          item.id == contact.id,
    );

    if (index == -1) {
      _contacts.add(contact);
    } else {
      _contacts[index] = contact;
    }

    _sortContacts();
  }

  void _sortContacts() {
    _contacts.sort(
      (a, b) => b.lastMessageAt.compareTo(a.lastMessageAt),
    );
  }

  Future<void> sendMessage(
    String conversationId,
    String text,
  ) async {
    final message = await repository.sendMessage(
      conversationId,
      text,
    );

    _addMessageIfMissing(message);

    final index = _contacts.indexWhere(
      (item) => item.conversationId == conversationId,
    );

    if (index != -1) {
      _contacts[index] = _contacts[index].copyWith(
        lastMessage: message.text,
        lastMessageAt: message.createdAt,
      );
      _sortContacts();
    }

    notifyListeners();
  }

  Future<void> sendMedia(
    String conversationId,
    XFile file,
    String mediaType,
  ) async {
    final message = await repository.sendMedia(
      conversationId,
      file,
      mediaType,
    );

    _addMessageIfMissing(message);

    final index = _contacts.indexWhere(
      (item) => item.conversationId == conversationId,
    );

    if (index != -1) {
      _contacts[index] = _contacts[index].copyWith(
        lastMessage: mediaType == 'image' ? '📷 Photo' : '🎥 Video',
        lastMessageAt: message.createdAt,
      );
      _sortContacts();
    }

    notifyListeners();
  }

  Future<String> getMediaUrl(String storagePath) {
    return repository.getMediaUrl(storagePath);
  }

  @override
  void dispose() {
    if (_inboxChannel != null) {
      repository.client.removeChannel(_inboxChannel!);
    }

    for (final channel in _channels.values) {
      repository.client.removeChannel(channel);
    }

    _channels.clear();
    super.dispose();
  }
}
