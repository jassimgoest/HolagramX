import 'dart:async';
import '../../../../shared/utils/media_info.dart';
import '../../../../shared/services/media_image_optimizer.dart';

import 'dart:io';

import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../domain/entities/group_chat.dart';
import 'chat_notification_service.dart';

class GroupChatRepository {
  final SupabaseClient client;
  final Map<String, ({Future<String> future, DateTime expiresAt})>
  _mediaUrlCache = {};

  GroupChatRepository({SupabaseClient? client})
    : client = client ?? Supabase.instance.client;

  String get currentUserId {
    final id = client.auth.currentUser?.id;
    if (id == null) throw StateError('You must sign in first.');
    return id;
  }

  Future<List<GroupCandidate>> getMutualFollowCandidates() async {
    final rows = await client.rpc('get_mutual_follow_group_candidates');
    return (rows as List)
        .map((row) => GroupCandidate.fromMap(Map<String, dynamic>.from(row)))
        .toList(growable: false);
  }

  Future<String> createGroup(String name, List<String> memberIds) async {
    final cleanName = name.trim();
    if (cleanName.length < 2 || cleanName.length > 60) {
      throw ArgumentError('Group name must be between 2 and 60 characters.');
    }
    if (memberIds.isEmpty) {
      throw ArgumentError('Select at least one member.');
    }
    final result = await client.rpc(
      'create_chat_group',
      params: {'p_name': cleanName, 'p_member_ids': memberIds},
    );
    return result.toString();
  }

  Future<int> addMembers(String groupId, List<String> memberIds) async {
    final result = await client.rpc(
      'add_chat_group_members',
      params: {'p_group_id': groupId, 'p_member_ids': memberIds},
    );
    return (result as num).toInt();
  }

  Future<void> leaveGroup(String groupId) async {
    await client.rpc('leave_chat_group', params: {'p_group_id': groupId});
  }

  Future<List<GroupSummary>> getGroups() async {
    final rows = await client.rpc('get_group_chat_inbox');
    return (rows as List)
        .map<GroupSummary>((raw) {
          final row = Map<String, dynamic>.from(raw);
          final type = row['last_message_type'] as String? ?? 'text';
          final preview = type == 'image'
              ? '📷 Photo'
              : type == 'video'
              ? '🎥 Video'
              : row['last_message'] as String? ?? 'Group created';
          return GroupSummary(
            id: row['group_id'] as String,
            name: row['name'] as String,
            createdBy: row['created_by'] as String,
            memberCount: (row['member_count'] as num).toInt(),
            myRole: row['my_role'] as String? ?? 'member',
            lastMessage: preview,
            lastMessageAt: DateTime.parse(row['last_message_at'] as String)
                .toLocal(),
          );
        })
        .toList(growable: false);
  }

  Future<List<GroupChatMessage>> getMessages(
    String groupId, {
    GroupChatMessage? beforeMessage,
    int limit = 60,
  }) async {
    var query = client
        .from('chat_group_messages')
        .select(
          'id, group_id, sender_id, content, message_type, media_path, created_at',
        )
        .eq('group_id', groupId);

    if (beforeMessage != null) {
      final timestamp = beforeMessage.createdAt.toUtc().toIso8601String();
      query = query.or(
        'created_at.lt.$timestamp,and(created_at.eq.$timestamp,id.lt.${beforeMessage.id})',
      );
    }

    final rows = await query
        .order('created_at', ascending: false)
        .order('id', ascending: false)
        .limit(limit);

    if (rows.isEmpty) return const [];

    final senderIds = rows
        .map((row) => row['sender_id'] as String)
        .toSet()
        .toList();
    final profiles = await client
        .from('profiles')
        .select('id, full_name, username, avatar_url')
        .inFilter('id', senderIds);

    final profileById = <String, Map<String, dynamic>>{
      for (final row in profiles)
        row['id'] as String: Map<String, dynamic>.from(row),
    };

    final userId = currentUserId;
    final messages = rows.map((row) {
      final senderId = row['sender_id'] as String;
      final profile = profileById[senderId] ?? {};
      final fullName = (profile['full_name'] as String?)?.trim() ?? '';
      final username = profile['username'] as String? ?? '';
      final name = fullName.isNotEmpty
          ? fullName
          : username.isNotEmpty
          ? username
          : 'HolagramX User';
      return GroupChatMessage.fromMap(
        Map<String, dynamic>.from(row),
        currentUserId: userId,
        senderName: name,
        senderAvatar: profile['avatar_url'] as String?,
      );
    }).toList();
    messages.sort((a, b) {
      final byTime = a.createdAt.compareTo(b.createdAt);
      return byTime != 0 ? byTime : a.id.compareTo(b.id);
    });
    return messages;
  }

  Future<GroupChatMessage> sendText(String groupId, String text) async {
    final clean = text.trim();
    if (clean.isEmpty) throw ArgumentError('Message cannot be empty.');
    if (clean.length > 10000) {
      throw ArgumentError('Message is too long (maximum 10,000 characters).');
    }
    final row = await client
        .from('chat_group_messages')
        .insert({
          'group_id': groupId,
          'sender_id': currentUserId,
          'content': clean,
          'message_type': 'text',
        })
        .select(
          'id, group_id, sender_id, content, message_type, media_path, created_at',
        )
        .single();
    unawaited(ChatNotificationService.notifyGroupMessage(
      messageId: row['id'] as String,
    ));
    return GroupChatMessage.fromMap(
      Map<String, dynamic>.from(row),
      currentUserId: currentUserId,
    );
  }

  Future<GroupChatMessage> sendMedia(
    String groupId,
    XFile pickedFile,
    String mediaType,
  ) async {
    if (mediaType != 'image' && mediaType != 'video') {
      throw ArgumentError('Unsupported media type.');
    }

    final sourceFile = File(pickedFile.path);
    if (!await sourceFile.exists()) {
      throw StateError('Selected media was not found.');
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
    final extension = ownsUploadFile ? 'jpg' : originalExtension;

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
    };
    final contentType = mediaType == 'image'
        ? imageTypes[extension]
        : videoTypes[extension];
    if (contentType == null) {
      if (ownsUploadFile) {
        try { await uploadFile.delete(); } catch (_) {}
      }
      throw ArgumentError('Unsupported file format.');
    }

    final userId = currentUserId;
    final info = mediaType == 'image'
        ? await inspectImage(uploadFile)
        : await inspectVideo(uploadFile);
    final stem = MediaNameInfo.stem(
      DateTime.now().microsecondsSinceEpoch,
      info,
    );
    final storagePath = '$groupId/$userId/$stem.$extension';
    final posterPath = MediaNameInfo.thumbnailPath(storagePath);
    var mainUploaded = false;
    var posterUploaded = false;

    try {
      await client.storage.from('group-chat-media').upload(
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
        await client.storage.from('group-chat-media').upload(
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
          .from('chat_group_messages')
          .insert({
            'group_id': groupId,
            'sender_id': userId,
            'content': '',
            'message_type': mediaType,
            'media_path': storagePath,
          })
          .select(
            'id, group_id, sender_id, content, message_type, media_path, created_at',
          )
          .single();

      unawaited(ChatNotificationService.notifyGroupMessage(
        messageId: row['id'] as String,
      ));
      return GroupChatMessage.fromMap(
        Map<String, dynamic>.from(row),
        currentUserId: userId,
      );
    } catch (_) {
      if (mainUploaded || posterUploaded) {
        try {
          await client.storage.from('group-chat-media').remove([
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

  Future<String> getMediaUrl(String path) {
    final now = DateTime.now();
    final cached = _mediaUrlCache[path];
    if (cached != null && now.isBefore(cached.expiresAt)) {
      return cached.future;
    }

    final future = client.storage
        .from('group-chat-media')
        .createSignedUrl(path, 3600);
    _mediaUrlCache[path] = (
      future: future,
      expiresAt: now.add(const Duration(minutes: 50)),
    );
    future.then<void>(
      (_) {},
      onError: (Object error, StackTrace stackTrace) {
        if (identical(_mediaUrlCache[path]?.future, future)) {
          _mediaUrlCache.remove(path);
        }
      },
    );
    return future;
  }

  Future<List<GroupCandidate>> getMembers(String groupId) async {
    final rows = await client
        .from('chat_group_members')
        .select('user_id')
        .eq('group_id', groupId);
    if (rows.isEmpty) return const [];
    final ids = rows.map((row) => row['user_id'] as String).toList();
    final profiles = await client
        .from('profiles')
        .select('id, full_name, username, avatar_url')
        .inFilter('id', ids);
    return profiles
        .map((row) => GroupCandidate.fromMap(Map<String, dynamic>.from(row)))
        .toList(growable: false);
  }
}
