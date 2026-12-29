import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../shared/utils/formatters.dart';
import '../../../../shared/utils/image_sizing.dart';
import '../../../../shared/widgets/app_avatar.dart';
import '../../../../shared/widgets/app_feedback.dart';
import '../../../../shared/widgets/motion.dart';
import '../../../chats/presentation/controllers/chat_controller.dart';
import '../../../comments/domain/entities/comment.dart';
import '../../../comments/presentation/widgets/comments_sheet.dart';
import '../../../profile/presentation/screens/user_profile_page.dart';
import '../../domain/entities/post.dart';
import '../controllers/post_controller.dart';
import 'post_image.dart';

/// One post in the feed: photo with double-tap-to-like, animated actions,
/// comments and an entrance animation the first time it appears.
class PostCard extends StatelessWidget {
  final Post post;
  final PostController controller;
  final ChatController chatController;
  final bool animateEntrance;

  const PostCard({
    super.key,
    required this.post,
    required this.controller,
    required this.chatController,
    this.animateEntrance = false,
  });

  bool get _isMine =>
      Supabase.instance.client.auth.currentUser?.id == post.userId;

  Future<void> _openProfile(BuildContext context) async {
    if (_isMine) return;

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

  Future<void> _like(BuildContext context) async {
    try {
      await controller.toggleLike(post);
    } catch (e) {
      if (context.mounted) {
        showAppSnackBar(context, 'Like failed: $e', isError: true);
      }
    }
  }

  Future<void> _follow(BuildContext context) async {
    try {
      await controller.toggleFollow(post);
    } catch (e) {
      if (context.mounted) {
        showAppSnackBar(context, 'Follow failed: $e', isError: true);
      }
    }
  }

  Future<void> _delete(BuildContext context) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
        title: const Text('Delete post?'),
        content: const Text('This post will be permanently deleted.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text(
              'Delete',
              style: TextStyle(color: AppColors.error),
            ),
          ),
        ],
      ),
    );

    if (confirm != true || !context.mounted) return;

    try {
      await controller.deletePost(post.id);
      if (context.mounted) showAppSnackBar(context, 'Post deleted.');
    } catch (e) {
      if (context.mounted) {
        showAppSnackBar(context, 'Delete failed: $e', isError: true);
      }
    }
  }

  void _openComments(BuildContext context) {
    showCommentsSheet(
      context,
      kind: CommentKind.post,
      targetId: post.id,
      ownerId: post.userId,
      onCountChanged: (delta) => controller.adjustCommentsCount(post.id, delta),
    );
  }

  @override
  Widget build(BuildContext context) {
    final card = Container(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: AppColors.borderSoft),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _Header(
            post: post,
            isMine: _isMine,
            onOpenProfile: () => _openProfile(context),
            onDelete: () => _delete(context),
          ),
          _PostMedia(
            post: post,
            onDoubleTapLike: () {
              if (!post.isLiked) _like(context);
            },
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(6, 8, 14, 0),
            child: Row(
              children: [
                _LikeButton(isLiked: post.isLiked, onTap: () => _like(context)),
                const SizedBox(width: 2),
                Text(
                  '${post.likesCount}',
                  style: const TextStyle(
                    color: AppColors.ivory,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(width: 14),
                Pressable(
                  onTap: () => _openComments(context),
                  child: const Padding(
                    padding: EdgeInsets.all(8),
                    child: Icon(
                      Icons.mode_comment_outlined,
                      color: AppColors.ivory,
                      size: 25,
                    ),
                  ),
                ),
                Text(
                  '${post.commentsCount}',
                  style: const TextStyle(
                    color: AppColors.ivory,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const Spacer(),
                if (!_isMine)
                  _FollowButton(post: post, onTap: () => _follow(context)),
              ],
            ),
          ),
          if (post.caption.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
              child: _Caption(name: post.displayName, text: post.caption),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            child: GestureDetector(
              onTap: () => _openComments(context),
              behavior: HitTestBehavior.opaque,
              child: Text(
                post.commentsCount > 0
                    ? 'View all ${post.commentsCount} comments'
                    : 'Add a comment…',
                style: const TextStyle(
                  color: AppColors.textSecondary,
                  fontSize: 13,
                ),
              ),
            ),
          ),
        ],
      ),
    );

    return FadeSlideIn(animate: animateEntrance, child: card);
  }
}

extension on Post {
  String get displayName => displayNameOf(fullName, username);
}

class _Header extends StatelessWidget {
  final Post post;
  final bool isMine;
  final VoidCallback onOpenProfile;
  final VoidCallback onDelete;

  const _Header({
    required this.post,
    required this.isMine,
    required this.onOpenProfile,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final date = timeAgo(post.createdAt);

    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 12, 4, 12),
      child: Row(
        children: [
          Expanded(
            child: InkWell(
              onTap: onOpenProfile,
              borderRadius: BorderRadius.circular(14),
              child: Row(
                children: [
                  AppAvatar(
                    imageUrl: post.avatarUrl,
                    name: post.displayName,
                    radius: 21,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          post.displayName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: AppColors.ivory,
                            fontWeight: FontWeight.w800,
                            fontSize: 15,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          post.username.isNotEmpty
                              ? '@${post.username} · $date'
                              : date,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: AppColors.muted,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (isMine)
            PopupMenuButton<String>(
              icon: const Icon(Icons.more_horiz, color: AppColors.muted),
              onSelected: (value) {
                if (value == 'delete') onDelete();
              },
              itemBuilder: (context) => const [
                PopupMenuItem<String>(
                  value: 'delete',
                  child: Row(
                    children: [
                      Icon(Icons.delete_outline, color: AppColors.error),
                      SizedBox(width: 10),
                      Text(
                        'Delete post',
                        style: TextStyle(color: AppColors.error),
                      ),
                    ],
                  ),
                ),
              ],
            )
          else
            const SizedBox(width: 10),
        ],
      ),
    );
  }
}

/// The photo with a soft heart pop when it is double-tapped.
class _PostMedia extends StatefulWidget {
  final Post post;
  final VoidCallback onDoubleTapLike;

  const _PostMedia({required this.post, required this.onDoubleTapLike});

  @override
  State<_PostMedia> createState() => _PostMediaState();
}

class _PostMediaState extends State<_PostMedia>
    with SingleTickerProviderStateMixin {
  late final AnimationController _heart = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 700),
  );

  late final Animation<double> _scale = TweenSequence<double>([
    TweenSequenceItem(
      tween: Tween(
        begin: 0.4,
        end: 1.2,
      ).chain(CurveTween(curve: Curves.easeOut)),
      weight: 35,
    ),
    TweenSequenceItem(tween: ConstantTween(1.2), weight: 35),
    TweenSequenceItem(
      tween: Tween(
        begin: 1.2,
        end: 0.9,
      ).chain(CurveTween(curve: Curves.easeIn)),
      weight: 30,
    ),
  ]).animate(_heart);

  late final Animation<double> _opacity = TweenSequence<double>([
    TweenSequenceItem(tween: ConstantTween(1.0), weight: 70),
    TweenSequenceItem(tween: Tween(begin: 1.0, end: 0.0), weight: 30),
  ]).animate(_heart);

  @override
  void dispose() {
    _heart.dispose();
    super.dispose();
  }

  void _onDoubleTap() {
    if (!widget.post.mediaType.startsWith('image')) return;

    _heart.forward(from: 0);
    widget.onDoubleTapLike();
  }

  @override
  Widget build(BuildContext context) {
    final post = widget.post;
    final isImage = post.mediaType == 'image';

    return GestureDetector(
      onDoubleTap: _onDoubleTap,
      child: AspectRatio(
        aspectRatio: 4 / 5,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (isImage)
              PostImage(
                mediaPath: post.mediaPath,
                fit: BoxFit.cover,
                cacheWidth: imageCacheWidth(
                  context,
                  MediaQuery.sizeOf(context).width,
                ),
              )
            else
              const ColoredBox(
                color: AppColors.surfaceLight,
                child: Center(
                  child: Icon(
                    Icons.play_circle_outline,
                    size: 64,
                    color: AppColors.mint,
                  ),
                ),
              ),
            IgnorePointer(
              child: Center(
                child: AnimatedBuilder(
                  animation: _heart,
                  builder: (context, child) {
                    if (!_heart.isAnimating) return const SizedBox.shrink();

                    return Opacity(
                      opacity: _opacity.value,
                      child: Transform.scale(scale: _scale.value, child: child),
                    );
                  },
                  child: const Icon(
                    Icons.favorite,
                    color: Colors.white,
                    size: 100,
                    shadows: [Shadow(blurRadius: 26, color: AppColors.overlay)],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LikeButton extends StatelessWidget {
  final bool isLiked;
  final VoidCallback onTap;

  const _LikeButton({required this.isLiked, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 260),
          switchInCurve: Curves.elasticOut,
          transitionBuilder: (child, animation) =>
              ScaleTransition(scale: animation, child: child),
          child: Icon(
            isLiked ? Icons.favorite : Icons.favorite_border,
            key: ValueKey(isLiked),
            color: isLiked ? AppColors.like : AppColors.ivory,
            size: 27,
          ),
        ),
      ),
    );
  }
}

class _FollowButton extends StatelessWidget {
  final Post post;
  final VoidCallback onTap;

  const _FollowButton({required this.post, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final String label;
    final bool highlighted;

    if (post.isFollowing) {
      label = 'Following';
      highlighted = false;
    } else if (post.isFollowRequested) {
      label = 'Requested';
      highlighted = false;
    } else {
      label = 'Follow';
      highlighted = true;
    }

    const size = Size(96, 36);
    const padding = EdgeInsets.symmetric(horizontal: 14);

    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 220),
      child: highlighted
          ? FilledButton(
              key: const ValueKey('follow'),
              onPressed: onTap,
              style: FilledButton.styleFrom(
                minimumSize: size,
                padding: padding,
              ),
              child: Text(label),
            )
          : OutlinedButton(
              key: ValueKey(label),
              onPressed: onTap,
              style: OutlinedButton.styleFrom(
                minimumSize: size,
                padding: padding,
              ),
              child: Text(label),
            ),
    );
  }
}

/// Caption that shows three lines and expands when tapped.
class _Caption extends StatefulWidget {
  final String name;
  final String text;

  const _Caption({required this.name, required this.text});

  @override
  State<_Caption> createState() => _CaptionState();
}

class _CaptionState extends State<_Caption> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () => setState(() => _expanded = !_expanded),
      child: AnimatedSize(
        duration: const Duration(milliseconds: 200),
        alignment: Alignment.topLeft,
        child: Text.rich(
          TextSpan(
            children: [
              TextSpan(
                text: '${widget.name}  ',
                style: const TextStyle(fontWeight: FontWeight.w800),
              ),
              TextSpan(text: widget.text),
            ],
          ),
          maxLines: _expanded ? null : 3,
          overflow: _expanded ? TextOverflow.visible : TextOverflow.ellipsis,
          style: const TextStyle(
            color: AppColors.ivory,
            fontSize: 14,
            height: 1.4,
          ),
        ),
      ),
    );
  }
}
