import 'dart:async';
import 'dart:collection';

import 'package:flutter/widgets.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:image_picker/image_picker.dart';

import '../../data/repositories/chat_repository.dart';
import '../../domain/entities/chat_contact.dart';
import '../../domain/entities/chat_message.dart';

class _CachedMediaUrl {
  final Future<String> future;
  final DateTime expiresAt;

  const _CachedMediaUrl({required this.future, required this.expiresAt});
}

class ChatController extends ChangeNotifier with WidgetsBindingObserver {
  static const int messagesPageSize = 40;

  final ChatRepository repository;

  ChatController(this.repository) {
    WidgetsBinding.instance.addObserver(this);
  }

  final List<ChatContact> _contacts = [];
  final Map<String, List<ChatMessage>> _messages = {};
  final Map<String, Set<String>> _messageIds = {};
  final Map<String, ValueNotifier<int>> _messageRevisions = {};
  final Map<String, _CachedMediaUrl> _mediaUrlCache = {};
  final Set<String> _loadedConversations = {};
  final Set<String> _initialLoadingConversations = {};
  final Set<String> _loadingOlderConversations = {};
  final Map<String, bool> _hasMoreOlder = {};

  RealtimeChannel? _inboxChannel;
  final Map<String, Future<void>> _conversationRefreshes = {};
  final Map<String, Set<String>> _deletedDuringRefresh = {};
  final Map<String, ChatMessage> _synchronizedThrough = {};
  Future<void>? _synchronization;
  Timer? _messageSyncTimer;
  bool _isForeground = true;
  bool isLoading = false;
  bool _disposed = false;
  String? errorMessage;

  // The conversation whose screen is open right now. Messages that arrive
  // there are marked as read at once instead of adding to the unread badge.
  String? _activeConversationId;
  Timer? _markReadTimer;

  List<ChatContact> get contacts => List.unmodifiable(_contacts);

  /// Unread messages in all conversations (shown on the Messages tab).
  int get totalUnread =>
      _contacts.fold<int>(0, (sum, contact) => sum + contact.unreadCount);

  List<ChatMessage> messagesFor(String conversationId) {
    return UnmodifiableListView(
      _messages[conversationId] ?? const <ChatMessage>[],
    );
  }

  Listenable messagesListenableFor(String conversationId) {
    return _messageRevisions.putIfAbsent(
      conversationId,
      () => ValueNotifier<int>(0),
    );
  }

  void _notifyMessagesChanged(String conversationId) {
    final revision = _messageRevisions[conversationId];
    if (revision != null) revision.value++;
  }

  bool hasMoreOlderMessages(String conversationId) =>
      _hasMoreOlder[conversationId] ?? false;

  bool isLoadingOlderMessages(String conversationId) =>
      _loadingOlderConversations.contains(conversationId);

  bool isLoadingConversation(String conversationId) =>
      _initialLoadingConversations.contains(conversationId);

  Future<void> initialize() async {
    try {
      isLoading = true;
      errorMessage = null;
      notifyListeners();

      await repository.initialize();
      if (_disposed) return;
      await refreshContacts();
      if (_disposed) return;
      _subscribeToInbox();
      _messageSyncTimer ??= Timer.periodic(const Duration(seconds: 15), (_) {
        final conversationId = _activeConversationId;
        if (_disposed || !_isForeground || conversationId == null) return;
        unawaited(
          _requestConversationRefresh(
            conversationId,
            incremental: true,
          ).catchError((Object error) {
            debugPrint('Chat synchronization failed: $error');
          }),
        );
      });
    } catch (e) {
      errorMessage = e.toString();
    } finally {
      isLoading = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> refreshContacts() async {
    final freshContacts = await repository.getContacts();
    if (_disposed) return;
    final active = _activeConversationId;

    _contacts
      ..clear()
      ..addAll(
        active == null
            ? freshContacts
            : freshContacts.map(
                (contact) => contact.conversationId == active
                    ? contact.copyWith(unreadCount: 0)
                    : contact,
              ),
      );
    _sortContacts();
    notifyListeners();
  }

  /// Call when a chat screen opens: the chat becomes "active" and everything
  /// the other person sent is marked as read.
  void enterConversation(String conversationId) {
    _activeConversationId = conversationId;
    unawaited(markConversationRead(conversationId));
  }

  /// The contact of a conversation (used when a notification is tapped).
  Future<ChatContact?> contactForConversationId(String conversationId) async {
    for (final contact in _contacts) {
      if (contact.conversationId == conversationId) return contact;
    }

    try {
      return await repository.getContactForConversation(conversationId);
    } catch (e) {
      debugPrint('Could not load the conversation $conversationId: $e');
      return null;
    }
  }

  void leaveConversation(String conversationId) {
    if (_activeConversationId == conversationId) _activeConversationId = null;
  }

  Future<void> markConversationRead(String conversationId) async {
    final index = _contacts.indexWhere(
      (contact) => contact.conversationId == conversationId,
    );

    if (index != -1 && _contacts[index].unreadCount != 0) {
      _contacts[index] = _contacts[index].copyWith(unreadCount: 0);
      if (!_disposed) notifyListeners();
    }

    await repository.markConversationRead(conversationId);
  }

  void _scheduleMarkRead(String conversationId) {
    _markReadTimer?.cancel();
    _markReadTimer = Timer(const Duration(milliseconds: 350), () {
      if (_disposed) return;
      unawaited(repository.markConversationRead(conversationId));
    });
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

  Future<void> openConversation(String conversationId) =>
      _requestConversationRefresh(conversationId);

  Future<void> _requestConversationRefresh(
    String conversationId, {
    bool incremental = false,
  }) {
    if (_disposed) return Future.value();
    final pending = _conversationRefreshes[conversationId];
    if (pending != null) return pending;

    final refresh =
        _refreshConversation(
          conversationId,
          incremental: incremental,
        ).whenComplete(() {
          _conversationRefreshes.remove(conversationId);
        });
    _conversationRefreshes[conversationId] = refresh;
    return refresh;
  }

  Future<void> _refreshConversation(
    String conversationId, {
    required bool incremental,
  }) async {
    final initialLoad = !_loadedConversations.contains(conversationId);
    final previous = messagesFor(conversationId).toList();
    final oldest =
        incremental && _synchronizedThrough.containsKey(conversationId)
        ? _synchronizedThrough[conversationId]
        : previous.isEmpty
        ? null
        : previous.first;
    final previousIds = previous
        .where(
          (message) => oldest == null || _compareMessages(message, oldest) >= 0,
        )
        .map((message) => message.id)
        .toSet();
    final deletedDuringRefresh = <String>{};
    _deletedDuringRefresh[conversationId] = deletedDuringRefresh;
    if (initialLoad) _initialLoadingConversations.add(conversationId);
    if (!_disposed) notifyListeners();

    try {
      final fetched = <String, ChatMessage>{};
      ChatMessage? before;
      var reachedStart = false;
      var hasOlderThanCache = false;
      while (true) {
        final page = await repository.getMessages(
          conversationId,
          beforeMessage: before,
          limit: messagesPageSize,
        );
        if (_disposed) return;
        reachedStart = page.length < messagesPageSize;
        for (final message in page) {
          if (oldest == null || _compareMessages(message, oldest) >= 0) {
            fetched[message.id] = message;
          } else {
            hasOlderThanCache = true;
          }
        }
        if (page.isEmpty ||
            oldest == null ||
            reachedStart ||
            _compareMessages(page.first, oldest) <= 0) {
          break;
        }
        if (before != null && _compareMessages(page.first, before) >= 0) {
          throw StateError('Message pagination did not advance.');
        }
        before = page.first;
      }

      // Keep messages received through Realtime while the snapshot was loading.
      final merged = {
        for (final message in messagesFor(conversationId)) message.id: message,
      };
      for (final id in previousIds) {
        if (!fetched.containsKey(id)) merged.remove(id);
      }
      ChatMessage? synchronizedThrough;
      for (final message in fetched.values) {
        if (deletedDuringRefresh.contains(message.id)) continue;
        if (synchronizedThrough == null ||
            _compareMessages(message, synchronizedThrough) > 0) {
          synchronizedThrough = message;
        }
        final currentReadAt = merged[message.id]?.readAt;
        merged[message.id] =
            currentReadAt != null &&
                (message.readAt == null ||
                    currentReadAt.isAfter(message.readAt!))
            ? message.copyWith(readAt: currentReadAt)
            : message;
      }
      final messages = _messages.putIfAbsent(conversationId, () => []);
      messages
        ..clear()
        ..addAll(merged.values)
        ..sort(_compareMessages);
      _messageIds[conversationId] = merged.keys.toSet();
      if (initialLoad || (!incremental && reachedStart)) {
        _hasMoreOlder[conversationId] = !reachedStart || hasOlderThanCache;
      }
      if (synchronizedThrough == null) {
        _synchronizedThrough.remove(conversationId);
      } else {
        _synchronizedThrough[conversationId] = synchronizedThrough;
      }
      _loadedConversations.add(conversationId);
      _notifyMessagesChanged(conversationId);
      if (_isForeground && _activeConversationId == conversationId) {
        _scheduleMarkRead(conversationId);
      }
    } finally {
      _deletedDuringRefresh.remove(conversationId);
      _initialLoadingConversations.remove(conversationId);
      if (!_disposed) notifyListeners();
    }
  }

  static int _compareMessages(ChatMessage a, ChatMessage b) {
    final byTime = a.createdAt.compareTo(b.createdAt);
    return byTime != 0 ? byTime : a.id.compareTo(b.id);
  }

  /// Fetches one older page. Returns immediately if a request is already active.
  Future<void> loadOlderMessages(String conversationId) async {
    if (!_loadedConversations.contains(conversationId) ||
        !_hasMoreOlder.containsKey(conversationId) ||
        _hasMoreOlder[conversationId] != true ||
        _loadingOlderConversations.contains(conversationId)) {
      return;
    }

    final current = _messages[conversationId];
    if (current == null || current.isEmpty) {
      _hasMoreOlder[conversationId] = false;
      return;
    }

    _loadingOlderConversations.add(conversationId);
    if (!_disposed) notifyListeners();

    try {
      final oldest = current.first;
      final fetched = await repository.getMessages(
        conversationId,
        beforeMessage: oldest,
        limit: messagesPageSize,
      );

      if (_disposed) return;
      if (fetched.isEmpty) {
        _hasMoreOlder[conversationId] = false;
        return;
      }

      var added = false;
      for (final message in fetched) {
        added = _addMessageIfMissing(message) || added;
      }

      current.sort((a, b) {
        final byTime = a.createdAt.compareTo(b.createdAt);
        return byTime != 0 ? byTime : a.id.compareTo(b.id);
      });
      _hasMoreOlder[conversationId] = fetched.length == messagesPageSize;

      // A page containing only duplicates cannot make progress safely.
      if (!added) {
        _hasMoreOlder[conversationId] = false;
      } else {
        _notifyMessagesChanged(conversationId);
      }
    } finally {
      _loadingOlderConversations.remove(conversationId);
      if (!_disposed) notifyListeners();
    }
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
        .onPostgresChanges(
          event: PostgresChangeEvent.update,
          schema: 'public',
          table: 'messages',
          callback: (payload) {
            _handleMessageUpdated(payload.newRecord);
          },
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.delete,
          schema: 'public',
          table: 'messages',
          callback: (payload) {
            _handleDeletedMessage(payload.oldRecord);
          },
        )
        .subscribe((status, error) {
          if (_disposed) return;

          if (status == RealtimeSubscribeStatus.subscribed) {
            unawaited(synchronizeMessages());
          }
        });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _isForeground = state == AppLifecycleState.resumed;
    if (_isForeground && !_disposed) unawaited(synchronizeMessages());
  }

  Future<void> synchronizeMessages() {
    if (_disposed) return Future.value();
    final pending = _synchronization;
    if (pending != null) return pending;
    final synchronization = _synchronizeMessages().whenComplete(() {
      _synchronization = null;
    });
    _synchronization = synchronization;
    return synchronization;
  }

  Future<void> _synchronizeMessages() async {
    try {
      await refreshContacts();
    } catch (error) {
      debugPrint('Chat inbox synchronization failed: $error');
    }

    for (final conversationId in _loadedConversations.toList()) {
      if (_disposed) return;
      try {
        await openConversation(conversationId);
      } catch (error) {
        debugPrint('Chat synchronization failed for $conversationId: $error');
      }
    }
  }

  Future<void> _handleInboxMessage(Map<String, dynamic> row) async {
    try {
      if (_disposed) return;

      final conversationId = row['conversation_id'] as String?;
      final senderId = row['sender_id'] as String?;
      final messageId = row['id'] as String?;
      final createdAtValue = row['created_at'] as String?;
      if (conversationId == null ||
          senderId == null ||
          messageId == null ||
          createdAtValue == null) {
        return;
      }

      final userId = repository.currentUserId;
      final messageType = row['message_type'] as String? ?? 'text';
      final content = row['content'] as String? ?? '';
      final createdAt = DateTime.parse(createdAtValue).toLocal();

      final message = ChatMessage(
        id: messageId,
        text: content,
        isMe: senderId == userId,
        senderId: senderId,
        conversationId: conversationId,
        createdAt: createdAt,
        messageType: messageType,
        mediaPath: row['media_path'] as String?,
      );

      final isIncoming = senderId != userId;
      final isActiveChat = conversationId == _activeConversationId;

      // Keep timeline messages only for chats the user has opened. The inbox
      // realtime channel receives events for every conversation; caching all
      // of them here would grow memory use indefinitely in the background.
      final shouldCacheMessage =
          _loadedConversations.contains(conversationId) ||
          _initialLoadingConversations.contains(conversationId);
      final messageAdded = shouldCacheMessage
          ? _addMessageIfMissing(message)
          : false;

      // Most messages belong to an already-known conversation. Update that
      // contact from the realtime payload instead of making three extra
      // database requests for every incoming message.
      final contactIndex = _contacts.indexWhere(
        (item) => item.conversationId == conversationId,
      );

      bool contactChanged = false;
      if (contactIndex >= 0) {
        final old = _contacts[contactIndex];
        final preview = messageType == 'image'
            ? '📷 Photo'
            : messageType == 'video'
            ? '🎥 Video'
            : content;

        contactChanged = _upsertContact(
          old.copyWith(
            lastMessage: preview,
            lastMessageAt: createdAt,
            unreadCount: isIncoming && !isActiveChat
                ? old.unreadCount + 1
                : old.unreadCount,
          ),
        );
      } else {
        final contact = await repository.getContactForConversation(
          conversationId,
        );
        if (_disposed) return;
        if (contact != null) {
          contactChanged = _upsertContact(
            isActiveChat ? contact.copyWith(unreadCount: 0) : contact,
          );
        }
      }

      // The other person is looking at this chat right now: they have seen it.
      if (isIncoming && isActiveChat) _scheduleMarkRead(conversationId);

      if (messageAdded) _notifyMessagesChanged(conversationId);
      if (!_disposed && (messageAdded || contactChanged)) {
        notifyListeners();
      }
    } catch (e) {
      debugPrint('Inbox realtime error: $e');
    }
  }

  /// The other person read my messages (read_at was set by the database).
  void _handleMessageUpdated(Map<String, dynamic> row) {
    if (_disposed) return;

    final messageId = row['id'] as String?;
    final conversationId = row['conversation_id'] as String?;
    final readAtValue = row['read_at'] as String?;

    if (messageId == null || conversationId == null || readAtValue == null) {
      return;
    }

    final list = _messages[conversationId];
    if (list == null) return;

    final index = list.indexWhere((message) => message.id == messageId);
    if (index == -1 || list[index].isRead) return;

    list[index] = list[index].copyWith(
      readAt: DateTime.parse(readAtValue).toLocal(),
    );
    _notifyMessagesChanged(conversationId);
  }

  void _handleDeletedMessage(Map<String, dynamic> row) {
    final messageId = row['id'] as String?;
    if (messageId == null || _disposed) return;

    for (final deleted in _deletedDuringRefresh.values) {
      deleted.add(messageId);
    }
    var removed = false;
    final changedConversations = <String>[];
    for (final entry in _messages.entries) {
      final conversationMessages = entry.value;
      final previousLength = conversationMessages.length;
      conversationMessages.removeWhere((message) => message.id == messageId);
      if (conversationMessages.length != previousLength) {
        _messageIds[entry.key]?.remove(messageId);
        changedConversations.add(entry.key);
        removed = true;
      }
    }

    for (final conversationId in changedConversations) {
      _notifyMessagesChanged(conversationId);
    }
    if (removed && !_disposed) notifyListeners();

    // Also refresh when this conversation is not currently open: its inbox
    // preview may have been the message that was just deleted.
    unawaited(
      refreshContacts().catchError((Object error) {
        debugPrint('Could not refresh inbox after message deletion: $error');
      }),
    );
  }

  bool _addMessageIfMissing(ChatMessage message) {
    final conversationId = message.conversationId;
    if (conversationId == null) return false;

    final list = _messages.putIfAbsent(conversationId, () => []);
    final ids = _messageIds.putIfAbsent(conversationId, () => <String>{});
    if (!ids.add(message.id)) return false;

    list.add(message);
    list.sort((a, b) {
      final byTime = a.createdAt.compareTo(b.createdAt);
      return byTime != 0 ? byTime : a.id.compareTo(b.id);
    });
    return true;
  }

  bool _upsertContact(ChatContact contact) {
    final index = _contacts.indexWhere(
      (item) =>
          item.conversationId == contact.conversationId ||
          item.id == contact.id,
    );

    if (index == -1) {
      _contacts.add(contact);
      _sortContacts();
      return true;
    }

    final old = _contacts[index];

    // Realtime events can arrive out of order. Never let an older event
    // replace the preview of a newer message.
    final newestContact = contact.lastMessageAt.isBefore(old.lastMessageAt)
        ? contact.copyWith(
            lastMessage: old.lastMessage,
            lastMessageAt: old.lastMessageAt,
          )
        : contact;

    final changed =
        old.lastMessage != newestContact.lastMessage ||
        old.lastMessageAt != newestContact.lastMessageAt ||
        old.unreadCount != newestContact.unreadCount ||
        old.name != newestContact.name ||
        old.username != newestContact.username ||
        old.avatarUrl != newestContact.avatarUrl;

    if (changed) {
      _contacts[index] = newestContact;
      _sortContacts();
    }
    return changed;
  }

  void _sortContacts() {
    _contacts.sort((a, b) => b.lastMessageAt.compareTo(a.lastMessageAt));
  }

  Future<void> sendMessage(String conversationId, String text) async {
    final message = await repository.sendMessage(conversationId, text);
    if (_disposed) return;
    _addMessageIfMissing(message);
    _notifyMessagesChanged(conversationId);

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
    if (!_disposed) notifyListeners();
  }

  Future<void> sendMedia(
    String conversationId,
    XFile file,
    String mediaType,
  ) async {
    final message = await repository.sendMedia(conversationId, file, mediaType);
    if (_disposed) return;
    _addMessageIfMissing(message);
    _notifyMessagesChanged(conversationId);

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
    if (!_disposed) notifyListeners();
  }

  Future<void> deleteMessageForEveryone(
    String conversationId,
    ChatMessage message,
  ) async {
    if (message.conversationId != conversationId) {
      throw Exception('Message does not belong to this conversation.');
    }

    await repository.deleteMessageForEveryone(message);
    _deletedDuringRefresh[conversationId]?.add(message.id);

    // Realtime normally removes it too, but update this device immediately
    // rather than waiting for the network event to return to the sender.
    final messages = _messages[conversationId];
    messages?.removeWhere((item) => item.id == message.id);
    _messageIds[conversationId]?.remove(message.id);
    _notifyMessagesChanged(conversationId);
    if (!_disposed) notifyListeners();

    try {
      await refreshContacts();
    } catch (error) {
      debugPrint('Could not refresh contacts after deletion: $error');
    }
  }

  Future<String> getMediaUrl(String storagePath) {
    final now = DateTime.now();
    final cached = _mediaUrlCache[storagePath];
    if (cached != null && now.isBefore(cached.expiresAt)) return cached.future;

    final future = repository.getMediaUrl(storagePath);
    _mediaUrlCache[storagePath] = _CachedMediaUrl(
      future: future,
      expiresAt: now.add(const Duration(minutes: 50)),
    );

    future.then<void>(
      (_) {},
      onError: (Object error, StackTrace stackTrace) {
        final current = _mediaUrlCache[storagePath];
        if (current != null && identical(current.future, future)) {
          _mediaUrlCache.remove(storagePath);
        }
      },
    );
    return future;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _messageSyncTimer?.cancel();
    _markReadTimer?.cancel();
    _disposed = true;
    if (_inboxChannel != null) {
      repository.client.removeChannel(_inboxChannel!);
    }
    _mediaUrlCache.clear();
    for (final revision in _messageRevisions.values) {
      revision.dispose();
    }
    _messageRevisions.clear();
    _messageIds.clear();
    super.dispose();
  }
}
