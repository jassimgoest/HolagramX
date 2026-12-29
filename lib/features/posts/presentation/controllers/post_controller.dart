import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../../domain/entities/post.dart';
import '../../data/repositories/post_repository.dart';

class PostController extends ChangeNotifier {
  final PostRepository repository;

  PostController(this.repository);

  static const int pageSize = 20;

  List<Post> posts = [];
  Post? _nextCursor;
  bool _hasMorePosts = true;
  bool _isLoadingMore = false;
  DateTime? _loadMoreRetryAfter;

  bool get hasMorePosts => _hasMorePosts;
  bool get isLoadingMore => _isLoadingMore;

  final Set<String> _likingPostIds = {};
  final Set<String> _followingUserIds = {};

  bool isLoading = true;
  bool _disposed = false;
  int _feedGeneration = 0;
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
    final generation = ++_feedGeneration;
    _isLoadingMore = false;
    _loadMoreRetryAfter = null;

    // Keep existing posts visible during refresh.
    if (posts.isEmpty) {
      isLoading = true;
    }

    errorMessage = null;
    if (!_disposed) notifyListeners();

    try {
      final freshPosts = await repository.fetchPosts(limit: pageSize);
      if (_disposed || generation != _feedGeneration) return;
      posts = freshPosts;
      _nextCursor = freshPosts.isEmpty ? null : freshPosts.last;
      _hasMorePosts = freshPosts.length == pageSize;
    } catch (e) {
      if (generation == _feedGeneration) errorMessage = e.toString();
    } finally {
      if (generation == _feedGeneration) {
        isLoading = false;
        if (!_disposed) notifyListeners();
      }
    }
  }

  Future<List<Post>> loadUserPosts(String userId) {
    return repository.fetchPosts(userId: userId);
  }

  Future<void> loadMorePosts() async {
    if (_disposed || _isLoadingMore || !_hasMorePosts) return;

    // After a failed request wait a few seconds, otherwise every scroll event
    // near the bottom would immediately retry and flood a bad connection.
    final retryAfter = _loadMoreRetryAfter;
    if (retryAfter != null && DateTime.now().isBefore(retryAfter)) return;

    _isLoadingMore = true;
    final generation = _feedGeneration;
    if (!_disposed) notifyListeners();

    try {
      final cursor = _nextCursor;
      if (cursor == null) {
        _hasMorePosts = false;
        return;
      }
      final nextPage = await repository.fetchPosts(
        beforeCreatedAt: cursor.createdAt,
        beforeId: cursor.id,
        limit: pageSize,
      );
      if (_disposed || generation != _feedGeneration) return;

      final knownIds = posts.map((post) => post.id).toSet();
      final newPosts = nextPage
          .where((post) => knownIds.add(post.id))
          .toList(growable: false);

      posts = [...posts, ...newPosts];
      _nextCursor = nextPage.isEmpty ? cursor : nextPage.last;
      _hasMorePosts = nextPage.length == pageSize;
      _loadMoreRetryAfter = null;
    } catch (e) {
      if (generation == _feedGeneration) {
        _loadMoreRetryAfter = DateTime.now().add(const Duration(seconds: 5));
        debugPrint('Could not load more posts: $e');
      }
    } finally {
      if (generation == _feedGeneration) {
        _isLoadingMore = false;
        if (!_disposed) notifyListeners();
      }
    }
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
      if (posts[i].userId == post.userId) affectedIndexes.add(i);
    }
    if (affectedIndexes.isEmpty) return;

    _followingUserIds.add(post.userId);
    try {
      final result = post.isFollowRequested
          ? 'cancelled'
          : await repository.toggleFollow(post.userId, post.isFollowing);
      if (post.isFollowRequested) {
        await repository.cancelFollowRequest(post.userId);
      }
      for (final index in affectedIndexes) {
        final item = posts[index];
        final nowFollowing = result == 'following';
        posts[index] = _copyPost(
          item,
          isFollowing: nowFollowing,
          isFollowRequested: result == 'requested',
          followersCount: result == 'following'
              ? item.followersCount + 1
              : result == 'unfollowed'
              ? (item.followersCount > 0 ? item.followersCount - 1 : 0)
              : item.followersCount,
        );
      }
      if (!_disposed) notifyListeners();
    } catch (e) {
      errorMessage = e.toString();
      if (!_disposed) notifyListeners();
      rethrow;
    } finally {
      _followingUserIds.remove(post.userId);
    }
  }

  Future<void> deletePost(String postId) async {
    await repository.deletePost(postId);

    // Remove it locally instead of reloading the whole feed: no flicker and
    // no lost scroll position.
    posts = posts.where((post) => post.id != postId).toList();
    if (pendingPostId == postId) pendingPostId = null;
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  /// Called by the comments sheet so the count on the card stays correct.
  void adjustCommentsCount(String postId, int delta) {
    final index = posts.indexWhere((item) => item.id == postId);
    if (index == -1) return;

    final current = posts[index];
    posts[index] = _copyPost(
      current,
      commentsCount: math.max(0, current.commentsCount + delta),
    );
    if (!_disposed) notifyListeners();
  }

  Post _copyPost(
    Post post, {
    bool? isLiked,
    int? likesCount,
    bool? isFollowing,
    bool? isFollowRequested,
    int? followersCount,
    int? commentsCount,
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
      commentsCount: commentsCount ?? post.commentsCount,
      mediaUrl: post.mediaUrl,
      fullName: post.fullName,
      username: post.username,
      avatarUrl: post.avatarUrl,
      isLiked: isLiked ?? post.isLiked,
      isFollowing: isFollowing ?? post.isFollowing,
      isFollowRequested: isFollowRequested ?? post.isFollowRequested,
    );
  }
}
