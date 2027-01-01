import 'package:flutter/material.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../shared/utils/image_sizing.dart';
import '../../../../shared/services/media_cache.dart';
import '../../../../shared/widgets/motion.dart';
import '../../../chats/presentation/controllers/chat_controller.dart';
import '../../data/repositories/post_media_urls.dart';
import '../../domain/entities/post.dart';
import '../controllers/post_controller.dart';
import '../widgets/post_card.dart';

class HomeFeedPage extends StatefulWidget {
  final PostController controller;
  final ChatController chatController;

  const HomeFeedPage({
    super.key,
    required this.controller,
    required this.chatController,
  });

  @override
  State<HomeFeedPage> createState() => _HomeFeedPageState();
}

class _HomeFeedPageState extends State<HomeFeedPage> {
  final ScrollController _scrollController = ScrollController();
  final Map<String, GlobalKey> _postKeys = <String, GlobalKey>{};
  final Set<String> _precachedPostIds = <String>{};
  final Set<String> _animatedPostIds = <String>{};

  String? _scheduledPostId;

  PostController get controller => widget.controller;
  ChatController get chatController => widget.chatController;

  Future<void> _scrollToRequestedPost(String postId) async {
    final index = controller.posts.indexWhere((post) => post.id == postId);

    if (index == -1) {
      controller.clearPendingPost(postId);
      _scheduledPostId = null;
      return;
    }

    if (!_scrollController.hasClients) {
      _scheduledPostId = null;
      return;
    }

    final estimatedOffset = index * 480.0;
    final maxExtent = _scrollController.position.maxScrollExtent;
    final targetOffset = estimatedOffset.clamp(0.0, maxExtent).toDouble();

    await _scrollController.animateTo(
      targetOffset,
      duration: const Duration(milliseconds: 350),
      curve: Curves.easeInOut,
    );

    if (!mounted) return;

    await WidgetsBinding.instance.endOfFrame;

    if (!mounted) return;

    final targetContext = _postKeys[postId]?.currentContext;

    if (targetContext != null && targetContext.mounted) {
      await Scrollable.ensureVisible(
        targetContext,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeInOut,
        alignment: 0.08,
      );
    }

    if (!mounted) return;

    _postKeys.remove(postId);
    controller.clearPendingPost(postId);
    _scheduledPostId = null;
  }

  /// Pre-caches only the next post's small thumbnail to avoid downloading
  /// several unseen media files ahead of the reader.
  void _precacheAhead(BuildContext context, List<Post> posts, int index) {
    final width = imageCacheWidth(context, MediaQuery.sizeOf(context).width);
    final nextIndex = index + 1;
    if (nextIndex >= posts.length) return;

    final next = posts[nextIndex];
    if (next.mediaType != 'image' || next.mediaPath.isEmpty) return;
    if (!_precachedPostIds.add(next.id)) return;

    PostMediaUrls.displaySigned(next.mediaPath)
        .then<void>((url) async {
          if (!context.mounted) return;

          await precacheImage(
            ResizeImage(
              MediaCache.imageProvider(url, scope: 'post'),
              width: width,
            ),
            context,
            onError: (error, stackTrace) {},
          );
        })
        .catchError((Object error) {});
  }

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_handleFeedScroll);
  }

  void _handleFeedScroll() {
    if (!_scrollController.hasClients ||
        controller.isLoadingMore ||
        !controller.hasMorePosts) {
      return;
    }

    final position = _scrollController.position;
    if (position.maxScrollExtent - position.pixels < 720) {
      controller.loadMorePosts();
    }
  }

  @override
  void dispose() {
    _scrollController.removeListener(_handleFeedScroll);
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.background,
        title: ShaderMask(
          shaderCallback: (bounds) => const LinearGradient(
            colors: [AppColors.mintLight, AppColors.mint],
          ).createShader(bounds),
          child: const Text(
            'HOLAGRAMX',
            style: TextStyle(
              fontWeight: FontWeight.w900,
              letterSpacing: 3,
              color: Colors.white,
            ),
          ),
        ),
        actions: [
          IconButton(
            onPressed: controller.loadPosts,
            icon: const Icon(Icons.refresh, color: AppColors.mint),
          ),
        ],
      ),
      body: AnimatedBuilder(
        animation: controller,
        builder: (context, child) {
          final requestedPostId = controller.pendingPostId;

          if (requestedPostId != null &&
              _scheduledPostId != requestedPostId &&
              controller.posts.isNotEmpty) {
            _scheduledPostId = requestedPostId;

            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (!mounted) return;

              if (controller.pendingPostId == requestedPostId) {
                _scrollToRequestedPost(requestedPostId);
              }
            });
          }

          if (controller.isLoading && controller.posts.isEmpty) {
            return const _FeedSkeleton();
          }

          if (controller.errorMessage != null && controller.posts.isEmpty) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      controller.errorMessage!,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: AppColors.ivory),
                    ),
                    const SizedBox(height: 15),
                    ElevatedButton(
                      onPressed: controller.loadPosts,
                      child: const Text('Try again'),
                    ),
                  ],
                ),
              ),
            );
          }

          if (controller.posts.isEmpty) {
            return RefreshIndicator(
              color: AppColors.mint,
              onRefresh: controller.loadPosts,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                children: const [
                  SizedBox(height: 220),
                  Center(
                    child: Text(
                      'No posts yet. Create your first post!',
                      style: TextStyle(color: AppColors.muted),
                    ),
                  ),
                ],
              ),
            );
          }

          return RefreshIndicator(
            color: AppColors.mint,
            onRefresh: controller.loadPosts,
            child: ListView.builder(
              controller: _scrollController,
              padding: const EdgeInsets.only(top: 8, bottom: 20),
              itemCount:
                  controller.posts.length +
                  (controller.hasMorePosts || controller.isLoadingMore ? 1 : 0),
              itemBuilder: (context, index) {
                if (index >= controller.posts.length) {
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 24),
                    child: Center(
                      child: controller.isLoadingMore
                          ? const CircularProgressIndicator(
                              color: AppColors.mint,
                            )
                          : const SizedBox.shrink(),
                    ),
                  );
                }

                final post = controller.posts[index];

                _precacheAhead(context, controller.posts, index);

                // A GlobalKey on every post is expensive and never released, so
                // only the post that was requested for scrolling gets one.
                final Key postKey = post.id == controller.pendingPostId
                    ? _postKeys.putIfAbsent(post.id, () => GlobalKey())
                    : ValueKey<String>(post.id);

                return PostCard(
                  key: postKey,
                  post: post,
                  controller: controller,
                  chatController: chatController,
                  // Only the first time a post is built: scrolling back up
                  // never replays the entrance.
                  animateEntrance: _animatedPostIds.add(post.id),
                );
              },
            ),
          );
        },
      ),
    );
  }
}

class _FeedSkeleton extends StatelessWidget {
  const _FeedSkeleton();

  @override
  Widget build(BuildContext context) {
    return ListView.builder(
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.only(top: 8),
      itemCount: 2,
      itemBuilder: (context, index) => Container(
        margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: AppColors.borderSoft),
        ),
        child: const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                PulseBox(width: 42, height: 42, radius: 21),
                SizedBox(width: 12),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    PulseBox(width: 120, height: 12),
                    SizedBox(height: 8),
                    PulseBox(width: 80, height: 10),
                  ],
                ),
              ],
            ),
            SizedBox(height: 14),
            PulseBox(height: 300, radius: 18),
            SizedBox(height: 14),
            PulseBox(width: 150, height: 12),
          ],
        ),
      ),
    );
  }
}
