import 'dart:io';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../../domain/entities/post.dart';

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
    final file = File(mediaPath);

    if (!await file.exists()) {
      throw Exception('Selected image does not exist.');
    }

    final extension = mediaPath.contains('.')
        ? mediaPath.split('.').last.toLowerCase()
        : 'jpg';

    final fileName = '${DateTime.now().microsecondsSinceEpoch}.$extension';

    final storagePath = '$userId/$fileName';

    try {
      await client.storage
          .from('post-media')
          .upload(
            storagePath,
            file,
            fileOptions: FileOptions(contentType: _getContentType(extension)),
          );

      await client.from('posts').insert({
        'user_id': userId,
        'caption': caption,
        'media_path': storagePath,
        'media_type': mediaType,
      });
    } catch (e) {
      try {
        await client.storage.from('post-media').remove([storagePath]);
      } catch (_) {}

      rethrow;
    }
  }

  Future<List<Post>> fetchPosts({
    String? userId,
    int limit = 1000,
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
    return Future.wait(
      rows
          .map((row) async {
            final mediaPath = row['media_path'] as String;
            // post-media is a private bucket; signed URLs are issued only after
            // Storage RLS confirms that the current user may access this media.
            final mediaUrl = await client.storage
                .from('post-media')
                .createSignedUrl(mediaPath, 60 * 60);

            return Post(
              id: row['id'] as String,
              userId: row['user_id'] as String,
              caption: row['caption'] as String? ?? '',
              mediaPath: mediaPath,
              mediaType: row['media_type'] as String? ?? 'image',
              createdAt: DateTime.parse(row['created_at'] as String).toLocal(),
              likesCount: (row['likes_count'] as num?)?.toInt() ?? 0,
              followersCount: (row['followers_count'] as num?)?.toInt() ?? 0,
              mediaUrl: mediaUrl,
              fullName: row['full_name'] as String? ?? '',
              username: row['username'] as String? ?? '',
              avatarUrl: row['avatar_url'] as String?,
              isLiked: row['is_liked'] as bool? ?? false,
              isFollowing: row['is_following'] as bool? ?? false,
            );
          })
          .toList(growable: false),
    );
  }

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

  Future<void> toggleFollow(
    String targetUserId,
    bool currentlyFollowing,
  ) async {
    final userId = currentUserId;

    if (targetUserId == userId) {
      throw Exception('You cannot follow yourself.');
    }

    if (currentlyFollowing) {
      await client
          .from('follows')
          .delete()
          .eq('follower_id', userId)
          .eq('following_id', targetUserId);
    } else {
      await client.from('follows').insert({
        'follower_id': userId,
        'following_id': targetUserId,
      });
    }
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
      await client.storage.from('post-media').remove([mediaPath]);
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
      default:
        return 'image/jpeg';
    }
  }
}
