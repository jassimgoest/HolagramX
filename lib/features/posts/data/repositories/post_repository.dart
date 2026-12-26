import 'dart:io';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../../domain/entities/post.dart';

class _SignedUrl {
  final String url;
  final DateTime reuseUntil;

  const _SignedUrl(this.url, this.reuseUntil);
}

class PostRepository {
  static const int _maxConcurrentSigning = 10;
  static const int _signedUrlSeconds = 60 * 60;
  static const int _maxCachedUrls = 600;

  // Shared by every PostRepository instance (feed, profile, explore).
  static final Map<String, _SignedUrl> _signedUrlCache = {};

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

    // Sign media in small batches: a profile can contain up to 1,000 posts and
    // firing that many requests at once freezes the app and the network.
    final posts = <Post>[];
    for (var i = 0; i < rows.length; i += _maxConcurrentSigning) {
      final batch = rows.skip(i).take(_maxConcurrentSigning);
      posts.addAll(await Future.wait(batch.map(_postFromRow)));
    }

    return posts;
  }

  Future<Post> _postFromRow(Map<String, dynamic> row) async {
    final mediaPath = row['media_path'] as String;

    return Post(
      id: row['id'] as String,
      userId: row['user_id'] as String,
      caption: row['caption'] as String? ?? '',
      mediaPath: mediaPath,
      mediaType: row['media_type'] as String? ?? 'image',
      createdAt: DateTime.parse(row['created_at'] as String).toLocal(),
      likesCount: (row['likes_count'] as num?)?.toInt() ?? 0,
      followersCount: (row['followers_count'] as num?)?.toInt() ?? 0,
      mediaUrl: await _signedMediaUrl(mediaPath),
      fullName: row['full_name'] as String? ?? '',
      username: row['username'] as String? ?? '',
      avatarUrl: row['avatar_url'] as String?,
      isLiked: row['is_liked'] as bool? ?? false,
      isFollowing: row['is_following'] as bool? ?? false,
    );
  }

  /// post-media is a private bucket; signed URLs are issued only after
  /// Storage RLS confirms that the current user may access this media.
  ///
  /// URLs are reused for a while so a refresh does not request new ones and
  /// Flutter's image cache keeps recognising (and not re-downloading) images.
  /// A post whose media cannot be signed is still returned, without a URL.
  Future<String> _signedMediaUrl(String mediaPath) async {
    final cacheKey = '${client.auth.currentUser?.id ?? ''}|$mediaPath';
    final now = DateTime.now();

    final cached = _signedUrlCache[cacheKey];
    if (cached != null && now.isBefore(cached.reuseUntil)) return cached.url;

    try {
      final url = await client.storage
          .from('post-media')
          .createSignedUrl(mediaPath, _signedUrlSeconds);

      if (_signedUrlCache.length >= _maxCachedUrls) {
        _signedUrlCache.removeWhere(
          (_, value) => !now.isBefore(value.reuseUntil),
        );
        if (_signedUrlCache.length >= _maxCachedUrls) _signedUrlCache.clear();
      }

      _signedUrlCache[cacheKey] = _SignedUrl(
        url,
        now.add(const Duration(minutes: 45)),
      );

      return url;
    } catch (_) {
      return '';
    }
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
