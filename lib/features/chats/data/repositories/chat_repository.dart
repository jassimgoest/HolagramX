import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../../shared/utils/media_info.dart';
import '../../../../shared/services/media_image_optimizer.dart';
import '../../domain/entities/chat_contact.dart';
import '../../domain/entities/chat_message.dart';
import 'chat_notification_service.dart';

class ChatRepository {
  final SupabaseClient client;

  ChatRepository({SupabaseClient? client})
    : client = client ?? Supabase.instance.client;

  static const String mediaBucket = 'chat-media';

  // Turns false when the database has no read_at column yet.
  static bool _hasReadColumn = true;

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

  /// Unread messages per conversation. Returns an empty map when the
  /// database does not have the read-state functions yet, so the app keeps
  /// working until the migration is applied.
  Future<Map<String, int>> getUnreadCounts() async {
    try {
      final rows = await client.rpc('get_unread_counts');

      return {
        for (final raw in rows as List)
          (raw as Map)['conversation_id'] as String:
              (raw['unread_count'] as num?)?.toInt() ?? 0,
      };
    } catch (e) {
      debugPrint('Unread counts are not available: $e');
      return const {};
    }
  }

  /// Marks everything the other person sent in this chat as read.
  Future<void> markConversationRead(String conversationId) async {
    try {
      await client.rpc(
        'mark_conversation_read',
        params: {'p_conversation_id': conversationId},
      );
    } catch (e) {
      debugPrint('Could not mark the conversation as read: $e');
    }
  }

  Future<List<ChatContact>> getContacts() async {
    final results = await Future.wait<dynamic>([
      client.rpc('get_direct_chat_inbox'),
      getUnreadCounts(),
    ]);

    final rows = results[0];
    final unread = results[1] as Map<String, int>;

    return (rows as List)
        .map<ChatContact>((raw) {
          final row = Map<String, dynamic>.from(raw);
          final fullName = (row['full_name'] as String?)?.trim() ?? '';
          final username = row['username'] as String? ?? '';
          final type = row['last_message_type'] as String? ?? 'text';
          final lastMessage = type == 'image'
              ? '📷 Photo'
              : type == 'video'
              ? '🎥 Video'
              : row['last_message'] as String? ?? '';

          return ChatContact(
            id: row['peer_id'] as String,
            conversationId: row['conversation_id'] as String,
            name: fullName.isNotEmpty
                ? fullName
                : username.isNotEmpty
                ? username
                : 'HolagramX User',
            username: username,
            avatarUrl: row['avatar_url'] as String?,
            lastMessage: lastMessage,
            lastMessageAt: DateTime.parse(row['last_message_at'] as String)
                .toLocal(),
            unreadCount: unread[row['conversation_id'] as String] ?? 0,
          );
        })
        .toList(growable: false);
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
        .order('id', ascending: false)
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
      unreadCount: (await getUnreadCounts())[conversationId] ?? 0,
    );
  }

  /// Loads the newest page when [beforeMessage] is null, or an older page otherwise.
  /// Results are always returned oldest-to-newest for the chat timeline.
  Future<List<ChatMessage>> getMessages(
    String conversationId, {
    ChatMessage? beforeMessage,
    int limit = 40,
  }) async {
    final userId = currentUserId;

    Future<List<Map<String, dynamic>>> run(String columns) async {
      var query = client
          .from('messages')
          .select(columns)
          .eq('conversation_id', conversationId);

      if (beforeMessage != null) {
        final timestamp = beforeMessage.createdAt.toUtc().toIso8601String();
        query = query.or(
          'created_at.lt.$timestamp,and(created_at.eq.$timestamp,id.lt.${beforeMessage.id})',
        );
      }

      final result = await query
          .order('created_at', ascending: false)
          .order('id', ascending: false)
          .limit(limit);

      return List<Map<String, dynamic>>.from(result);
    }

    const baseColumns =
        'id, conversation_id, sender_id, content, message_type, media_path, created_at';

    List<Map<String, dynamic>> rows;

    if (_hasReadColumn) {
      try {
        rows = await run('$baseColumns, read_at');
      } on PostgrestException catch (e) {
        // 42703 = the read_at column does not exist yet (migration pending).
        if (e.code != '42703') rethrow;
        _hasReadColumn = false;
        rows = await run(baseColumns);
      }
    } else {
      rows = await run(baseColumns);
    }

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
        readAt: row['read_at'] == null
            ? null
            : DateTime.parse(row['read_at'] as String).toLocal(),
      );
    }).toList();

    messages.sort((a, b) {
      final byTime = a.createdAt.compareTo(b.createdAt);
      return byTime != 0 ? byTime : a.id.compareTo(b.id);
    });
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

    unawaited(ChatNotificationService.notifyDirectMessage(
      messageId: row['id'] as String,
    ));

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
    final sourceFile = File(pickedFile.path);
    if (!await sourceFile.exists()) {
      throw Exception('Selected file was not found.');
    }

    final uploadFile = mediaType == 'image'
        ? await MediaImageOptimizer.optimizeForUpload(
            sourceFile,
            maxDimension: 1440,
            quality: 78,
          )
        : sourceFile;
    final ownsUploadFile = uploadFile.path != sourceFile.path;
    final originalExtension = pickedFile.name.contains('.')
        ? pickedFile.name.split('.').last.toLowerCase()
        : (mediaType == 'image' ? 'jpg' : 'mp4');
    final extension = ownsUploadFile
        ? 'jpg'
        : originalExtension;

    final info = mediaType == 'image'
        ? await inspectImage(uploadFile)
        : await inspectVideo(uploadFile);

    final stem = MediaNameInfo.stem(
      DateTime.now().microsecondsSinceEpoch,
      info,
    );
    final fileName = '$stem.$extension';
    final storagePath = '$conversationId/$userId/$fileName';
    final posterPath = MediaNameInfo.thumbnailPath(storagePath);
    final contentType = _contentType(extension, mediaType);
    var mainUploaded = false;
    var posterUploaded = false;

    try {
      await client.storage.from(mediaBucket).upload(
        storagePath,
        uploadFile,
        fileOptions: FileOptions(
          contentType: contentType,
          cacheControl: '1209600',
          upsert: false,
        ),
      );
      mainUploaded = true;

      final poster = info.thumbnail;
      if (poster != null) {
        await client.storage.from(mediaBucket).upload(
          posterPath,
          poster,
          fileOptions: const FileOptions(
            contentType: 'image/jpeg',
            cacheControl: '1209600',
            upsert: false,
          ),
        );
        posterUploaded = true;
      }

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

      unawaited(ChatNotificationService.notifyDirectMessage(
        messageId: row['id'] as String,
      ));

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
      if (mainUploaded || posterUploaded) {
        try {
          await client.storage.from(mediaBucket).remove([
            if (mainUploaded) storagePath,
            if (posterUploaded) posterPath,
          ]);
        } catch (_) {}
      }
      rethrow;
    } finally {
      if (ownsUploadFile) {
        try { await uploadFile.delete(); } catch (_) {}
      }
      final thumbnail = info.thumbnail;
      if (thumbnail != null) {
        try { await thumbnail.delete(); } catch (_) {}
      }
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
        await client.storage.from(mediaBucket).remove([
          mediaPath,
          if (MediaNameInfo.parse(mediaPath).hasThumbnail)
            MediaNameInfo.thumbnailPath(mediaPath),
        ]);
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
      'heif': 'image/heif',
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
