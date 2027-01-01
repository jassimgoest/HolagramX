import 'dart:io';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../../domain/entities/post.dart';
import '../../../../shared/services/media_image_optimizer.dart';
import 'post_media_urls.dart';

class PostRepository {
  final SupabaseClient client = Supabase.instance.client;

  String get currentUserId {
    final user = client.auth.currentUser;

    if (user == null) {
      throw Exception('You must be logged in.');
    }

    return user.id;
  }

  Future<void> createPost({
    required String caption,
    required String mediaPath,
    String mediaType = 'image',
  }) async {
    final userId = currentUserId;
    final sourceFile = File(mediaPath);
    if (!await sourceFile.exists()) {
      throw Exception('Selected image does not exist.');
    }

    final uploadFile = mediaType == 'image'
        ? await MediaImageOptimizer.optimizeForUpload(
            sourceFile,
            maxDimension: 1600,
            quality: 78,
          )
        : sourceFile;
    final ownsUploadFile = uploadFile.path != sourceFile.path;
    final originalExtension = mediaPath.contains('.')
        ? mediaPath.split('.').last.toLowerCase()
        : 'jpg';
    final extension = ownsUploadFile ? 'jpg' : originalExtension;
    final fileName = '${DateTime.now().microsecondsSinceEpoch}.$extension';
    final storagePath = '$userId/$fileName';
    final thumbnailPath = PostMediaUrls.thumbnailPath(storagePath);
    final thumbnail = mediaType == 'image'
        ? await MediaImageOptimizer.createThumbnail(
            uploadFile,
            maxDimension: 480,
            quality: 68,
          )
        : null;
    var mainUploaded = false;
    var thumbnailUploaded = false;

    try {
      await client.storage.from('post-media').upload(
        storagePath,
        uploadFile,
        fileOptions: FileOptions(
          contentType: _getContentType(extension),
          cacheControl: '1209600',
          upsert: false,
        ),
      );
      mainUploaded = true;

      if (thumbnail != null) {
        await client.storage.from('post-media').upload(
          thumbnailPath,
          thumbnail,
          fileOptions: const FileOptions(
            contentType: 'image/jpeg',
            cacheControl: '1209600',
            upsert: false,
          ),
        );
        thumbnailUploaded = true;
      }

      await client.from('posts').insert({
        'user_id': userId,
        'caption': caption,
        'media_path': storagePath,
        'media_type': mediaType,
      });
    } catch (_) {
      if (mainUploaded || thumbnailUploaded) {
        try {
          await client.storage.from('post-media').remove([
            if (mainUploaded) storagePath,
            if (thumbnailUploaded) thumbnailPath,
          ]);
        } catch (_) {}
      }
      rethrow;
    } finally {
      if (ownsUploadFile) {
        try { await uploadFile.delete(); } catch (_) {}
      }
      if (thumbnail != null) {
        try { await thumbnail.delete(); } catch (_) {}
      }
    }
  }

  Future<List<Post>> fetchPosts({
    String? userId,
    int limit = 20,
    DateTime? beforeCreatedAt,
    String? beforeId,
  }) async {
    final safeLimit = limit.clamp(1, 1000).toInt();
    final response = await client.rpc(
      'get_posts_page',
      params: {
        'p_user_id': userId,
        'p_before_created_at': beforeCreatedAt?.toUtc().toIso8601String(),
        'p_before_id': beforeId,
        'p_limit': safeLimit,
      },
    );

    final rows = List<Map<String, dynamic>>.from(response as List);

    // No signing here: the list is returned right away and every picture asks
    // for its own signed link (PostMediaUrls) when it is drawn.
    return rows.map(_postFromRow).toList(growable: false);
  }

  Post _postFromRow(Map<String, dynamic> row) {
    return Post(
      id: row['id'] as String,
      userId: row['user_id'] as String,
      caption: row['caption'] as String? ?? '',
      mediaPath: row['media_path'] as String? ?? '',
      mediaType: row['media_type'] as String? ?? 'image',
      createdAt: DateTime.parse(row['created_at'] as String).toLocal(),
      likesCount: (row['likes_count'] as num?)?.toInt() ?? 0,
      followersCount: (row['followers_count'] as num?)?.toInt() ?? 0,
      commentsCount: (row['comments_count'] as num?)?.toInt() ?? 0,
      fullName: row['full_name'] as String? ?? '',
      username: row['username'] as String? ?? '',
      avatarUrl: row['avatar_url'] as String?,
      isLiked: row['is_liked'] as bool? ?? false,
      isFollowing: row['is_following'] as bool? ?? false,
    );
  }

  /// Signed link for a post picture (cached and shared by the whole app).
  Future<String> signedMediaUrl(String mediaPath) =>
      PostMediaUrls.signed(mediaPath);

  Future<void> toggleLike(String postId, bool currentlyLiked) async {
    final userId = currentUserId;

    if (currentlyLiked) {
      await client
          .from('post_likes')
          .delete()
          .eq('post_id', postId)
          .eq('user_id', userId);
    } else {
      await client.from('post_likes').insert({
        'post_id': postId,
        'user_id': userId,
      });
    }
  }

  Future<String> requestFollow(String targetUserId) async {
    if (targetUserId == currentUserId) {
      throw Exception('You cannot follow yourself.');
    }

    final result = await client.rpc(
      'request_follow',
      params: {'p_target_user_id': targetUserId},
    );
    return result.toString();
  }

  Future<void> unfollow(String targetUserId) async {
    await client.rpc(
      'unfollow_user',
      params: {'p_target_user_id': targetUserId},
    );
  }

  Future<void> cancelFollowRequest(String targetUserId) async {
    await client
        .from('follow_requests')
        .delete()
        .eq('requester_id', currentUserId)
        .eq('target_user_id', targetUserId)
        .eq('status', 'pending');
  }

  // Kept for feed callers; private accounts are routed through the request RPC.
  Future<String> toggleFollow(
    String targetUserId,
    bool currentlyFollowing,
  ) async {
    if (currentlyFollowing) {
      await unfollow(targetUserId);
      return 'unfollowed';
    }
    return requestFollow(targetUserId);
  }

  Future<bool> hasPendingFollowRequest(String targetUserId) async {
    final row = await client
        .from('follow_requests')
        .select('id')
        .eq('requester_id', currentUserId)
        .eq('target_user_id', targetUserId)
        .eq('status', 'pending')
        .maybeSingle();
    return row != null;
  }

  Future<List<Map<String, dynamic>>> getIncomingFollowRequests() async {
    final rows = await client
        .from('follow_requests')
        .select(
          'id, requester_id, target_user_id, created_at, requester:profiles!follow_requests_requester_id_fkey(id, full_name, username, avatar_url)',
        )
        .eq('target_user_id', currentUserId)
        .eq('status', 'pending')
        .order('created_at', ascending: false);
    return List<Map<String, dynamic>>.from(rows);
  }

  Future<void> respondToFollowRequest({
    required String requestId,
    required bool accept,
  }) async {
    await client.rpc(
      'respond_follow_request',
      params: {'p_request_id': requestId, 'p_accept': accept},
    );
  }

  Future<void> deletePost(String postId) async {
    final userId = currentUserId;

    final response = await client
        .from('posts')
        .select('media_path')
        .eq('id', postId)
        .eq('user_id', userId)
        .maybeSingle();

    if (response == null) {
      throw Exception('Post not found or you do not own it.');
    }

    await client.from('posts').delete().eq('id', postId).eq('user_id', userId);

    final mediaPath = response['media_path'] as String?;

    if (mediaPath != null && mediaPath.isNotEmpty) {
      await client.storage.from('post-media').remove([
        mediaPath,
        PostMediaUrls.thumbnailPath(mediaPath),
      ]);
    }
  }

  String _getContentType(String extension) {
    switch (extension) {
      case 'png':
        return 'image/png';
      case 'webp':
        return 'image/webp';
      case 'gif':
        return 'image/gif';
      case 'heic':
        return 'image/heic';
      case 'heif':
        return 'image/heif';
      case 'mp4':
        return 'video/mp4';
      case 'mov':
        return 'video/quicktime';
      case 'webm':
        return 'video/webm';
      default:
        return 'image/jpeg';
    }
  }
}
