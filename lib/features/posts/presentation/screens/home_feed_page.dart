
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../chats/presentation/controllers/chat_controller.dart';
import '../../../profile/presentation/screens/user_profile_page.dart';
import '../../domain/entities/post.dart';
import '../controllers/post_controller.dart';

class HomeFeedPage extends StatelessWidget {
  final PostController controller;
  final ChatController chatController;

  const HomeFeedPage({
    super.key,
    required this.controller,
    required this.chatController,
  });

  String formatDate(DateTime date) {
    final difference = DateTime.now().difference(date);

    if (difference.inMinutes < 1) return 'Just now';
    if (difference.inHours < 1) return '${difference.inMinutes}m ago';
    if (difference.inDays < 1) return '${difference.inHours}h ago';
    if (difference.inDays < 7) return '${difference.inDays}d ago';

    return '${date.day}/${date.month}/${date.year}';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.background,
        title: const Text(
          'HOLAGRAMX',
          style: TextStyle(
            fontWeight: FontWeight.bold,
            letterSpacing: 2,
            color: AppColors.mint,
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
          if (controller.isLoading) {
            return const Center(
              child: CircularProgressIndicator(color: AppColors.mint),
            );
          }

          if (controller.errorMessage != null) {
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
              padding: const EdgeInsets.only(top: 8, bottom: 20),
              itemCount: controller.posts.length,
              itemBuilder: (context, index) {
                final post = controller.posts[index];

                return _PostCard(
                  post: post,
                  dateText: formatDate(post.createdAt),
                  controller: controller,
                  chatController: chatController,
                );
              },
            ),
          );
        },
      ),
    );
  }
}

class _PostCard extends StatelessWidget {
  final Post post;
  final String dateText;
  final PostController controller;
  final ChatController chatController;

  const _PostCard({
    required this.post,
    required this.dateText,
    required this.controller,
    required this.chatController,
  });

  Future<void> _openProfile(BuildContext context) async {
    final currentUserId =
        Supabase.instance.client.auth.currentUser?.id;

    if (currentUserId == post.userId) return;

    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => UserProfilePage(
          userId: post.userId,
          chatController: chatController,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final currentUserId =
        Supabase.instance.client.auth.currentUser?.id;

    final isMine = currentUserId == post.userId;

    final displayName = post.fullName.isNotEmpty
        ? post.fullName
        : (post.username.isNotEmpty
            ? post.username
            : 'HolagramX User');

    return Card(
      color: AppColors.surfaceLight,
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ListTile(
            onTap: () => _openProfile(context),
            leading: InkWell(
              onTap: () => _openProfile(context),
              borderRadius: BorderRadius.circular(30),
              child: CircleAvatar(
                backgroundColor: AppColors.mint,
                backgroundImage: post.avatarUrl != null &&
                        post.avatarUrl!.isNotEmpty
                    ? NetworkImage(post.avatarUrl!)
                    : null,
                child: post.avatarUrl == null || post.avatarUrl!.isEmpty
                    ? const Icon(
                        Icons.person,
                        color: AppColors.background,
                      )
                    : null,
              ),
            ),
            title: Text(
              displayName,
              style: const TextStyle(
                color: AppColors.ivory,
                fontWeight: FontWeight.bold,
              ),
            ),
            subtitle: Text(
              post.username.isNotEmpty
                  ? '@${post.username} · $dateText'
                  : dateText,
              style: const TextStyle(
                color: AppColors.muted,
                fontSize: 12,
              ),
            ),
            trailing: PopupMenuButton<String>(
              icon: const Icon(
                Icons.more_vert,
                color: AppColors.muted,
              ),
              color: AppColors.surface,
              onSelected: (value) async {
                if (value != 'delete') return;

                final confirm = await showDialog<bool>(
                  context: context,
                  builder: (dialogContext) => AlertDialog(
                    backgroundColor: AppColors.surface,
                    title: const Text(
                      'Delete post?',
                      style: TextStyle(color: AppColors.ivory),
                    ),
                    content: const Text(
                      'This post will be permanently deleted.',
                      style: TextStyle(color: AppColors.muted),
                    ),
                    actions: [
                      TextButton(
                        onPressed: () =>
                            Navigator.pop(dialogContext, false),
                        child: const Text('Cancel'),
                      ),
                      TextButton(
                        onPressed: () =>
                            Navigator.pop(dialogContext, true),
                        child: const Text(
                          'Delete',
                          style: TextStyle(color: Colors.redAccent),
                        ),
                      ),
                    ],
                  ),
                );

                if (confirm != true) return;

                try {
                  await controller.deletePost(post.id);

                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Post deleted.'),
                      ),
                    );
                  }
                } catch (e) {
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('Delete failed: $e')),
                    );
                  }
                }
              },
              itemBuilder: (context) {
                if (!isMine) {
                  return const [
                    PopupMenuItem<String>(
                      enabled: false,
                      child: Text(
                        'No options available',
                        style: TextStyle(color: AppColors.muted),
                      ),
                    ),
                  ];
                }

                return const [
                  PopupMenuItem<String>(
                    value: 'delete',
                    child: Row(
                      children: [
                        Icon(
                          Icons.delete_outline,
                          color: Colors.redAccent,
                        ),
                        SizedBox(width: 8),
                        Text(
                          'Delete post',
                          style: TextStyle(color: Colors.redAccent),
                        ),
                      ],
                    ),
                  ),
                ];
              },
            ),
          ),

          if (post.mediaType == 'image' && post.mediaUrl.isNotEmpty)
            Image.network(
              post.mediaUrl,
              width: double.infinity,
              height: 350,
              fit: BoxFit.cover,
              loadingBuilder: (context, child, progress) {
                if (progress == null) return child;

                return const SizedBox(
                  height: 350,
                  child: Center(
                    child: CircularProgressIndicator(
                      color: AppColors.mint,
                    ),
                  ),
                );
              },
              errorBuilder: (context, error, stackTrace) {
                return const SizedBox(
                  height: 250,
                  child: Center(
                    child: Icon(
                      Icons.broken_image_outlined,
                      size: 55,
                      color: AppColors.muted,
                    ),
                  ),
                );
              },
            )
          else
            const SizedBox(
              height: 250,
              child: Center(
                child: Icon(
                  Icons.play_circle_outline,
                  size: 65,
                  color: AppColors.mint,
                ),
              ),
            ),

          Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    IconButton(
                      onPressed: () async {
                        try {
                          await controller.toggleLike(post);
                        } catch (e) {
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text('Like failed: $e'),
                              ),
                            );
                          }
                        }
                      },
                      icon: Icon(
                        post.isLiked
                            ? Icons.favorite
                            : Icons.favorite_border,
                        color: post.isLiked
                            ? Colors.redAccent
                            : AppColors.mint,
                        size: 26,
                      ),
                    ),
                    Text(
                      '${post.likesCount} likes',
                      style: const TextStyle(
                        color: AppColors.ivory,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const Spacer(),
                    if (!isMine)
                      OutlinedButton(
                        onPressed: () async {
                          try {
                            await controller.toggleFollow(post);
                          } catch (e) {
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text('Follow failed: $e'),
                                ),
                              );
                            }
                          }
                        },
                        child: Text(
                          post.isFollowing ? 'Following' : 'Follow',
                        ),
                      ),
                  ],
                ),
                if (post.caption.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(
                    post.caption,
                    style: const TextStyle(
                      color: AppColors.ivory,
                      fontSize: 14,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
