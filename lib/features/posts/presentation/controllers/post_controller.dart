import 'package:flutter/foundation.dart';

import '../../domain/entities/post.dart';
import '../../data/repositories/post_repository.dart';

class PostController extends ChangeNotifier {
  final PostRepository repository;

  PostController(this.repository);

  List<Post> posts = [];

  final Set<String> _likingPostIds = {};
  final Set<String> _followingUserIds = {};

  bool isLoading = true;
  bool _disposed = false;
  String? errorMessage;

  // Post navigation request.
  String? pendingPostId;

  void requestPost(String postId) {
    pendingPostId = postId;
    if (!_disposed) notifyListeners();
  }

  void clearPendingPost(String postId) {
    if (pendingPostId != postId) return;

    pendingPostId = null;
    if (!_disposed) notifyListeners();
  }

  Future<void> initialize() async {
    await loadPosts();
  }

  Future<void> loadPosts() async {
    // Keep existing posts visible during refresh.
    if (posts.isEmpty) {
      isLoading = true;
    }

    errorMessage = null;
    if (!_disposed) notifyListeners();

    try {
      final freshPosts = await repository.fetchPosts();
      posts = freshPosts;
    } catch (e) {
      errorMessage = e.toString();
    } finally {
      isLoading = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<List<Post>> loadUserPosts(String userId) {
    return repository.fetchPosts(userId: userId);
  }

  Future<void> createPost({
    required String caption,
    required String mediaPath,
    String mediaType = 'image',
  }) async {
    await repository.createPost(
      caption: caption,
      mediaPath: mediaPath,
      mediaType: mediaType,
    );

    await loadPosts();
  }

  Future<void> toggleLike(Post post) async {
    final index = posts.indexWhere((item) => item.id == post.id);

    if (index == -1 || _likingPostIds.contains(post.id)) return;

    final currentPost = posts[index];
    final wasLiked = currentPost.isLiked;
    final oldCount = currentPost.likesCount;

    _likingPostIds.add(post.id);

    posts[index] = _copyPost(
      currentPost,
      isLiked: !wasLiked,
      likesCount: wasLiked ? (oldCount > 0 ? oldCount - 1 : 0) : oldCount + 1,
    );

    if (!_disposed) notifyListeners();

    try {
      await repository.toggleLike(post.id, wasLiked);
    } catch (e) {
      final currentIndex = posts.indexWhere((item) => item.id == post.id);

      if (currentIndex != -1) {
        posts[currentIndex] = _copyPost(
          posts[currentIndex],
          isLiked: wasLiked,
          likesCount: oldCount,
        );
      }

      errorMessage = e.toString();
      if (!_disposed) notifyListeners();
      rethrow;
    } finally {
      _likingPostIds.remove(post.id);
    }
  }

  Future<void> toggleFollow(Post post) async {
    if (_followingUserIds.contains(post.userId)) return;

    final affectedIndexes = <int>[];

    for (var i = 0; i < posts.length; i++) {
      if (posts[i].userId == post.userId) {
        affectedIndexes.add(i);
      }
    }

    if (affectedIndexes.isEmpty) return;

    final wasFollowing = posts[affectedIndexes.first].isFollowing;

    _followingUserIds.add(post.userId);

    for (final index in affectedIndexes) {
      final item = posts[index];

      posts[index] = _copyPost(
        item,
        isFollowing: !wasFollowing,
        followersCount: wasFollowing
            ? (item.followersCount > 0 ? item.followersCount - 1 : 0)
            : item.followersCount + 1,
      );
    }

    if (!_disposed) notifyListeners();

    try {
      await repository.toggleFollow(post.userId, wasFollowing);
    } catch (e) {
      for (final index in affectedIndexes) {
        final item = posts[index];

        posts[index] = _copyPost(
          item,
          isFollowing: wasFollowing,
          followersCount: wasFollowing
              ? item.followersCount + 1
              : (item.followersCount > 0 ? item.followersCount - 1 : 0),
        );
      }

      errorMessage = e.toString();
      if (!_disposed) notifyListeners();
      rethrow;
    } finally {
      _followingUserIds.remove(post.userId);
    }
  }

  Future<void> deletePost(String postId) async {
    await repository.deletePost(postId);
    await loadPosts();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  Post _copyPost(
    Post post, {
    bool? isLiked,
    int? likesCount,
    bool? isFollowing,
    int? followersCount,
  }) {
    return Post(
      id: post.id,
      userId: post.userId,
      caption: post.caption,
      mediaPath: post.mediaPath,
      mediaType: post.mediaType,
      createdAt: post.createdAt,
      likesCount: likesCount ?? post.likesCount,
      followersCount: followersCount ?? post.followersCount,
      mediaUrl: post.mediaUrl,
      fullName: post.fullName,
      username: post.username,
      avatarUrl: post.avatarUrl,
      isLiked: isLiked ?? post.isLiked,
      isFollowing: isFollowing ?? post.isFollowing,
    );
  }
}
