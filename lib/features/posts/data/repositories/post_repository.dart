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

  Future<List<Post>> fetchPosts({String? userId}) async {
    var query = client
        .from('posts')
        .select('id, user_id, caption, media_path, media_type, created_at');

    if (userId != null) {
      query = query.eq('user_id', userId);
    }

    final response = await query.order('created_at', ascending: false);

    final rows = List<Map<String, dynamic>>.from(response);

    if (rows.isEmpty) return [];

    final userIds = rows
        .map((row) => row['user_id'] as String)
        .toSet()
        .toList();

    final postIds = rows.map((row) => row['id'] as String).toList();

    // These three independent lookups run together instead of waiting
    // for each other, reducing the time required to render the first feed.
    final relatedRows = await Future.wait<dynamic>([
      client
          .from('profiles')
          .select('id, full_name, username, avatar_url')
          .inFilter('id', userIds),
      client
          .from('post_likes')
          .select('post_id, user_id')
          .inFilter('post_id', postIds),
      client
          .from('follows')
          .select('follower_id, following_id')
          .inFilter('following_id', userIds),
    ]);

    final profilesResponse = relatedRows[0] as List;
    final likesResponse = relatedRows[1] as List;
    final followsResponse = relatedRows[2] as List;

    final profiles = <String, Map<String, dynamic>>{};

    for (final profile in profilesResponse) {
      profiles[profile['id'] as String] = Map<String, dynamic>.from(profile);
    }

    final likeCounts = <String, int>{};
    final likedPostIds = <String>{};
    final signedInUserId = currentUserId;

    for (final like in likesResponse) {
      final id = like['post_id'] as String;

      likeCounts[id] = (likeCounts[id] ?? 0) + 1;

      if (like['user_id'] == signedInUserId) {
        likedPostIds.add(id);
      }
    }

    final followerCounts = <String, int>{};
    final followingUserIds = <String>{};

    for (final follow in followsResponse) {
      final followedId = follow['following_id'] as String;

      followerCounts[followedId] = (followerCounts[followedId] ?? 0) + 1;

      if (follow['follower_id'] == signedInUserId) {
        followingUserIds.add(followedId);
      }
    }

    return rows.map((row) {
      final id = row['id'] as String;
      final ownerId = row['user_id'] as String;
      final profile = profiles[ownerId] ?? {};
      final mediaPath = row['media_path'] as String;

      return Post(
        id: id,
        userId: ownerId,
        caption: row['caption'] as String? ?? '',
        mediaPath: mediaPath,
        mediaType: row['media_type'] as String? ?? 'image',
        createdAt: DateTime.parse(row['created_at'] as String).toLocal(),
        likesCount: likeCounts[id] ?? 0,
        followersCount: followerCounts[ownerId] ?? 0,
        mediaUrl: client.storage.from('post-media').getPublicUrl(mediaPath),
        fullName: profile['full_name'] as String? ?? '',
        username: profile['username'] as String? ?? '',
        avatarUrl: profile['avatar_url'] as String?,
        isLiked: likedPostIds.contains(id),
        isFollowing: followingUserIds.contains(ownerId),
      );
    }).toList();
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
