
import 'package:flutter/foundation.dart';

import '../../domain/entities/post.dart';
import '../../data/repositories/post_repository.dart';

class PostController extends ChangeNotifier {
  final PostRepository repository;

  PostController(this.repository);

  List<Post> posts = [];

  bool isLoading = true;
  String? errorMessage;

  Future<void> initialize() async {
    await loadPosts();
  }

  Future<void> loadPosts() async {
    isLoading = true;
    errorMessage = null;
    notifyListeners();

    try {
      posts = await repository.fetchPosts();
    } catch (e) {
      errorMessage = e.toString();
    }

    isLoading = false;
    notifyListeners();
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
    if (index == -1) return;

    try {
      await repository.toggleLike(post.id, post.isLiked);
      await loadPosts();
    } catch (e) {
      errorMessage = e.toString();
      notifyListeners();
      rethrow;
    }
  }

  Future<void> toggleFollow(Post post) async {
    try {
      await repository.toggleFollow(
        post.userId,
        post.isFollowing,
      );

      await loadPosts();
    } catch (e) {
      errorMessage = e.toString();
      notifyListeners();
      rethrow;
    }
  }

  Future<void> deletePost(String postId) async {
    await repository.deletePost(postId);
    await loadPosts();
  }
}
