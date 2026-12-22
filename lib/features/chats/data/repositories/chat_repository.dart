import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../domain/entities/chat_contact.dart';
import '../../domain/entities/chat_message.dart';

class ChatRepository {
  final SupabaseClient client;

  ChatRepository({SupabaseClient? client})
    : client = client ?? Supabase.instance.client;

  static const String mediaBucket = 'chat-media';

  String get currentUserId {
    final user = client.auth.currentUser;
    if (user == null) {
      throw Exception('You must sign in first.');
    }
    return user.id;
  }

  Future<void> initialize() async {
    if (client.auth.currentUser == null) {
      throw Exception('No authenticated user.');
    }
  }

  Future<List<ChatContact>> getContacts() async {
    final userId = currentUserId;

    final conversationRows = await client
        .from('conversations')
        .select('id, user1_id, user2_id, created_at')
        .or('user1_id.eq.$userId,user2_id.eq.$userId');

    if (conversationRows.isEmpty) return [];

    final peerIds = <String>{};
    final conversationIds = <String>[];

    for (final row in conversationRows) {
      final firstUser = row['user1_id'] as String;
      final secondUser = row['user2_id'] as String;

      peerIds.add(firstUser == userId ? secondUser : firstUser);
      conversationIds.add(row['id'] as String);
    }

    final profileRows = await client
        .from('profiles')
        .select('id, full_name, username, avatar_url')
        .inFilter('id', peerIds.toList());

    final profilesById = <String, Map<String, dynamic>>{};

    for (final profile in profileRows) {
      profilesById[profile['id'] as String] = Map<String, dynamic>.from(
        profile,
      );
    }

    // Fetch only the latest message for each conversation. Downloading every
    // message in the inbox just to find the newest one makes the inbox slower
    // as the account grows.
    final latestMessages = <String, Map<String, dynamic>>{};

    // Limit parallel requests so a large inbox does not open hundreds of
    // simultaneous database requests.
    const batchSize = 8;
    for (var offset = 0; offset < conversationIds.length; offset += batchSize) {
      final batch = conversationIds.skip(offset).take(batchSize);
      final latestEntries = await Future.wait(
        batch.map((conversationId) async {
          final row = await client
              .from('messages')
              .select(
                'id, conversation_id, sender_id, content, message_type, created_at',
              )
              .eq('conversation_id', conversationId)
              .order('created_at', ascending: false)
              .limit(1)
              .maybeSingle();
          return MapEntry(
            conversationId,
            row == null ? null : Map<String, dynamic>.from(row),
          );
        }),
      );

      for (final entry in latestEntries) {
        if (entry.value != null) {
          latestMessages[entry.key] = entry.value!;
        }
      }
    }

    final contacts = <ChatContact>[];

    for (final row in conversationRows) {
      final conversationId = row['id'] as String;
      final firstUser = row['user1_id'] as String;
      final secondUser = row['user2_id'] as String;
      final peerId = firstUser == userId ? secondUser : firstUser;

      final profile = profilesById[peerId];
      if (profile == null) continue;

      final fullName = (profile['full_name'] as String?)?.trim() ?? '';
      final username = profile['username'] as String? ?? '';

      final displayName = fullName.isNotEmpty
          ? fullName
          : username.isNotEmpty
          ? username
          : 'HolagramX User';

      final latest = latestMessages[conversationId];

      String lastMessage = latest?['content'] as String? ?? '';

      if (latest != null &&
          (latest['message_type'] == 'image' ||
              latest['message_type'] == 'video')) {
        lastMessage = latest['message_type'] == 'image'
            ? '📷 Photo'
            : '🎥 Video';
      }

      contacts.add(
        ChatContact(
          id: peerId,
          conversationId: conversationId,
          name: displayName,
          username: username,
          avatarUrl: profile['avatar_url'] as String?,
          lastMessage: lastMessage,
          lastMessageAt: latest != null
              ? DateTime.parse(latest['created_at'] as String).toLocal()
              : DateTime.parse(row['created_at'] as String).toLocal(),
          unreadCount: 0,
        ),
      );
    }

    contacts.sort((a, b) => b.lastMessageAt.compareTo(a.lastMessageAt));

    return contacts;
  }

  Future<List<ChatContact>> searchUsers(String query) async {
    final cleanQuery = query.trim();
    if (cleanQuery.isEmpty) return [];

    final userId = currentUserId;

    // Separate filters avoid malformed PostgREST OR expressions when a
    // search term contains punctuation such as commas or parentheses.
    final results = await Future.wait([
      client
          .from('profiles')
          .select('id, full_name, username, avatar_url')
          .neq('id', userId)
          .ilike('full_name', '%$cleanQuery%')
          .limit(30),
      client
          .from('profiles')
          .select('id, full_name, username, avatar_url')
          .neq('id', userId)
          .ilike('username', '%$cleanQuery%')
          .limit(30),
    ]);

    final uniqueRows = <String, Map<String, dynamic>>{};
    for (final row in results.expand((rows) => rows)) {
      uniqueRows[row['id'] as String] = Map<String, dynamic>.from(row);
    }

    return uniqueRows.values.map<ChatContact>((row) {
      final fullName = (row['full_name'] as String?)?.trim() ?? '';
      final username = row['username'] as String? ?? '';

      return ChatContact(
        id: row['id'] as String,
        name: fullName.isNotEmpty
            ? fullName
            : username.isNotEmpty
            ? username
            : 'HolagramX User',
        username: username,
        avatarUrl: row['avatar_url'] as String?,
        lastMessage: '',
        lastMessageAt: DateTime.now(),
      );
    }).toList();
  }

  Future<ChatContact> getOrCreateConversation(String otherUserId) async {
    if (otherUserId == currentUserId) {
      throw Exception('You cannot chat with yourself.');
    }

    final result = await client.rpc(
      'get_or_create_conversation',
      params: {'other_user_id': otherUserId},
    );

    final profile = await client
        .from('profiles')
        .select('id, full_name, username, avatar_url')
        .eq('id', otherUserId)
        .single();

    final fullName = (profile['full_name'] as String?)?.trim() ?? '';
    final username = profile['username'] as String? ?? '';

    return ChatContact(
      id: otherUserId,
      conversationId: result.toString(),
      name: fullName.isNotEmpty
          ? fullName
          : username.isNotEmpty
          ? username
          : 'HolagramX User',
      username: username,
      avatarUrl: profile['avatar_url'] as String?,
      lastMessage: '',
      lastMessageAt: DateTime.now(),
    );
  }

  Future<ChatContact?> getContactForConversation(String conversationId) async {
    final userId = currentUserId;

    final conversation = await client
        .from('conversations')
        .select('id, user1_id, user2_id, created_at')
        .eq('id', conversationId)
        .maybeSingle();

    if (conversation == null) return null;

    final user1 = conversation['user1_id'] as String;
    final user2 = conversation['user2_id'] as String;

    // لا نضيف محادثة لا تخص المستخدم الحالي.
    if (user1 != userId && user2 != userId) return null;

    final peerId = user1 == userId ? user2 : user1;

    final profile = await client
        .from('profiles')
        .select('id, full_name, username, avatar_url')
        .eq('id', peerId)
        .maybeSingle();

    if (profile == null) return null;

    final latest = await client
        .from('messages')
        .select('content, message_type, created_at')
        .eq('conversation_id', conversationId)
        .order('created_at', ascending: false)
        .limit(1)
        .maybeSingle();

    final fullName = (profile['full_name'] as String?)?.trim() ?? '';
    final username = profile['username'] as String? ?? '';

    String lastMessage = latest?['content'] as String? ?? '';

    if (latest?['message_type'] == 'image') {
      lastMessage = '📷 Photo';
    } else if (latest?['message_type'] == 'video') {
      lastMessage = '🎥 Video';
    }

    return ChatContact(
      id: peerId,
      conversationId: conversationId,
      name: fullName.isNotEmpty
          ? fullName
          : username.isNotEmpty
          ? username
          : 'HolagramX User',
      username: username,
      avatarUrl: profile['avatar_url'] as String?,
      lastMessage: lastMessage,
      lastMessageAt: latest != null
          ? DateTime.parse(latest['created_at'] as String).toLocal()
          : DateTime.parse(conversation['created_at'] as String).toLocal(),
      unreadCount: 0,
    );
  }

  /// Loads the newest page when [before] is null, or an older page otherwise.
  /// Results are always returned oldest-to-newest for the chat timeline.
  Future<List<ChatMessage>> getMessages(
    String conversationId, {
    DateTime? before,
    int limit = 40,
  }) async {
    final userId = currentUserId;

    var query = client
        .from('messages')
        .select(
          'id, conversation_id, sender_id, content, message_type, media_path, created_at',
        )
        .eq('conversation_id', conversationId);

    if (before != null) {
      query = query.lt('created_at', before.toUtc().toIso8601String());
    }

    final rows = await query.order('created_at', ascending: false).limit(limit);

    final messages = rows.map<ChatMessage>((row) {
      final senderId = row['sender_id'] as String;

      return ChatMessage(
        id: row['id'] as String,
        text: row['content'] as String? ?? '',
        isMe: senderId == userId,
        senderId: senderId,
        conversationId: row['conversation_id'] as String,
        createdAt: DateTime.parse(row['created_at'] as String).toLocal(),
        messageType: row['message_type'] as String? ?? 'text',
        mediaPath: row['media_path'] as String?,
      );
    }).toList();

    messages.sort((a, b) => a.createdAt.compareTo(b.createdAt));
    return messages;
  }

  Future<ChatMessage> sendMessage(String conversationId, String text) async {
    final cleanText = text.trim();

    if (cleanText.isEmpty) {
      throw Exception('Message cannot be empty.');
    }

    final userId = currentUserId;

    final row = await client
        .from('messages')
        .insert({
          'conversation_id': conversationId,
          'sender_id': userId,
          'content': cleanText,
          'message_type': 'text',
        })
        .select(
          'id, conversation_id, sender_id, content, message_type, media_path, created_at',
        )
        .single();

    return ChatMessage(
      id: row['id'] as String,
      text: row['content'] as String,
      isMe: true,
      senderId: userId,
      conversationId: conversationId,
      createdAt: DateTime.parse(row['created_at'] as String).toLocal(),
      messageType: 'text',
    );
  }

  Future<ChatMessage> sendMedia(
    String conversationId,
    XFile pickedFile,
    String mediaType,
  ) async {
    if (mediaType != 'image' && mediaType != 'video') {
      throw Exception('Unsupported media type.');
    }

    final userId = currentUserId;
    final file = File(pickedFile.path);

    if (!await file.exists()) {
      throw Exception('Selected file was not found.');
    }

    final extension = pickedFile.name.contains('.')
        ? pickedFile.name.split('.').last.toLowerCase()
        : (mediaType == 'image' ? 'jpg' : 'mp4');

    final fileName = '${DateTime.now().microsecondsSinceEpoch}.$extension';

    final storagePath = '$conversationId/$userId/$fileName';
    final contentType = _contentType(extension, mediaType);

    await client.storage
        .from(mediaBucket)
        .upload(
          storagePath,
          file,
          fileOptions: FileOptions(contentType: contentType, upsert: false),
        );

    try {
      final row = await client
          .from('messages')
          .insert({
            'conversation_id': conversationId,
            'sender_id': userId,
            'content': '',
            'message_type': mediaType,
            'media_path': storagePath,
          })
          .select(
            'id, conversation_id, sender_id, content, message_type, media_path, created_at',
          )
          .single();

      return ChatMessage(
        id: row['id'] as String,
        text: '',
        isMe: true,
        senderId: userId,
        conversationId: conversationId,
        createdAt: DateTime.parse(row['created_at'] as String).toLocal(),
        messageType: mediaType,
        mediaPath: storagePath,
      );
    } catch (_) {
      await client.storage.from(mediaBucket).remove([storagePath]);
      rethrow;
    }
  }

  /// Deletes a message for every participant. Only its original sender may
  /// request this operation; database RLS enforces the same rule server-side.
  Future<void> deleteMessageForEveryone(ChatMessage message) async {
    final userId = currentUserId;
    if (!message.isMe || message.senderId != userId) {
      throw Exception('You can only delete messages you sent.');
    }

    final deletedRow = await client
        .from('messages')
        .delete()
        .eq('id', message.id)
        .eq('sender_id', userId)
        .select('id')
        .maybeSingle();

    if (deletedRow == null) {
      throw Exception('Message was not deleted. It may already be removed.');
    }

    // The database deletion is authoritative and immediately removes the
    // message from both timelines through Realtime. Storage cleanup is best
    // effort so a temporary Storage-policy/network issue cannot restore it.
    final mediaPath = message.mediaPath;
    if (mediaPath != null && mediaPath.isNotEmpty) {
      try {
        await client.storage.from(mediaBucket).remove([mediaPath]);
      } catch (error, stackTrace) {
        debugPrint('Deleted chat message but media cleanup failed: $error');
        debugPrintStack(stackTrace: stackTrace);
      }
    }
  }

  Future<String> getMediaUrl(String storagePath) {
    return client.storage.from(mediaBucket).createSignedUrl(storagePath, 3600);
  }

  String _contentType(String extension, String mediaType) {
    const imageTypes = {
      'jpg': 'image/jpeg',
      'jpeg': 'image/jpeg',
      'png': 'image/png',
      'webp': 'image/webp',
      'gif': 'image/gif',
      'heic': 'image/heic',
    };

    const videoTypes = {
      'mp4': 'video/mp4',
      'mov': 'video/quicktime',
      'm4v': 'video/x-m4v',
      'webm': 'video/webm',
      'avi': 'video/x-msvideo',
    };

    final type = mediaType == 'image'
        ? imageTypes[extension]
        : videoTypes[extension];

    if (type == null) {
      throw Exception('Unsupported $mediaType file format: .$extension');
    }

    return type;
  }
}
