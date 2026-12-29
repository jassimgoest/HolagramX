import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../shared/utils/formatters.dart';
import '../../../../shared/widgets/app_avatar.dart';
import '../../../../shared/widgets/app_feedback.dart';
import '../../data/repositories/comment_repository.dart';
import '../../domain/entities/comment.dart';
import '../controllers/comments_controller.dart';

/// Opens the comments of a post or a Pulse as a bottom sheet.
///
/// [ownerId] is the author of the post / Pulse: they may delete any comment
/// under it, everybody else only their own.
Future<void> showCommentsSheet(
  BuildContext context, {
  required CommentKind kind,
  required String targetId,
  required String ownerId,
  required ValueChanged<int> onCountChanged,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: AppColors.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
    ),
    builder: (sheetContext) => _CommentsSheet(
      kind: kind,
      targetId: targetId,
      ownerId: ownerId,
      onCountChanged: onCountChanged,
    ),
  );
}

class _CommentsSheet extends StatefulWidget {
  final CommentKind kind;
  final String targetId;
  final String ownerId;
  final ValueChanged<int> onCountChanged;

  const _CommentsSheet({
    required this.kind,
    required this.targetId,
    required this.ownerId,
    required this.onCountChanged,
  });

  @override
  State<_CommentsSheet> createState() => _CommentsSheetState();
}

class _CommentsSheetState extends State<_CommentsSheet> {
  late final CommentsController _controller = CommentsController(
    repository: CommentRepository(),
    kind: widget.kind,
    targetId: widget.targetId,
    onCountChanged: widget.onCountChanged,
  );

  final TextEditingController _textController = TextEditingController();
  final FocusNode _focusNode = FocusNode();
  final ScrollController _scrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    _controller.load();
  }

  @override
  void dispose() {
    _scrollController
      ..removeListener(_onScroll)
      ..dispose();
    _textController.dispose();
    _focusNode.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;

    final position = _scrollController.position;
    if (position.maxScrollExtent - position.pixels < 240) {
      _controller.loadMore();
    }
  }

  Future<void> _send() async {
    final text = _textController.text.trim();
    if (text.isEmpty || _controller.isSending) return;

    final saved = await _controller.send(text);
    if (!mounted) return;

    if (saved) {
      _textController.clear();

      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          0,
          duration: const Duration(milliseconds: 240),
          curve: Curves.easeOut,
        );
      }
    } else {
      showAppSnackBar(
        context,
        _controller.errorMessage ?? 'Could not send the comment.',
        isError: true,
      );
    }
  }

  Future<void> _confirmDelete(Comment comment) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
        title: const Text('Delete comment?'),
        content: const Text('This comment will be removed.'),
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

    if (confirmed != true || !mounted) return;

    final removed = await _controller.remove(comment);
    if (!removed && mounted) {
      showAppSnackBar(context, 'Could not delete the comment.', isError: true);
    }
  }

  Widget _buildBody() {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        final comments = _controller.comments;
        final me = Supabase.instance.client.auth.currentUser?.id;

        if (_controller.isLoading) {
          return const Center(
            child: CircularProgressIndicator(color: AppColors.mint),
          );
        }

        if (_controller.errorMessage != null && comments.isEmpty) {
          return Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.cloud_off_rounded, color: AppColors.muted),
                const SizedBox(height: 10),
                const Text(
                  'Could not load comments',
                  style: TextStyle(color: AppColors.muted),
                ),
                TextButton(
                  onPressed: _controller.load,
                  child: const Text('Try again'),
                ),
              ],
            ),
          );
        }

        if (comments.isEmpty) {
          return const Center(
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: 36),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.chat_bubble_outline_rounded,
                    color: AppColors.mint,
                    size: 42,
                  ),
                  SizedBox(height: 14),
                  Text(
                    'No comments yet',
                    style: TextStyle(
                      color: AppColors.ivory,
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  SizedBox(height: 6),
                  Text(
                    'Be the first to say something.',
                    style: TextStyle(color: AppColors.muted),
                  ),
                ],
              ),
            ),
          );
        }

        return ListView.builder(
          controller: _scrollController,
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.fromLTRB(16, 4, 8, 12),
          itemCount: comments.length + (_controller.isLoadingMore ? 1 : 0),
          itemBuilder: (context, index) {
            if (index >= comments.length) {
              return const Padding(
                padding: EdgeInsets.symmetric(vertical: 14),
                child: Center(
                  child: SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.4,
                      color: AppColors.mint,
                    ),
                  ),
                ),
              );
            }

            final comment = comments[index];
            final canDelete = comment.userId == me || widget.ownerId == me;

            return _CommentTile(
              key: ValueKey(comment.id),
              comment: comment,
              isOwner: comment.userId == widget.ownerId,
              onDelete: canDelete ? () => _confirmDelete(comment) : null,
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.78,
        child: Column(
          children: [
            const SizedBox(height: 10),
            Container(
              width: 42,
              height: 4,
              decoration: BoxDecoration(
                color: AppColors.border,
                borderRadius: BorderRadius.circular(4),
              ),
            ),
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 14),
              child: Text(
                'Comments',
                style: TextStyle(
                  color: AppColors.ivory,
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            const Divider(height: 1),
            Expanded(child: _buildBody()),
            const Divider(height: 1),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _textController,
                        focusNode: _focusNode,
                        minLines: 1,
                        maxLines: 4,
                        maxLength: 500,
                        textCapitalization: TextCapitalization.sentences,
                        textInputAction: TextInputAction.newline,
                        style: const TextStyle(color: AppColors.ivory),
                        cursorColor: AppColors.mint,
                        buildCounter: (
                          context, {
                          required currentLength,
                          required isFocused,
                          required maxLength,
                        }) => null,
                        decoration: const InputDecoration(
                          hintText: 'Add a comment…',
                          contentPadding: EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 12,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    AnimatedBuilder(
                      animation: _controller,
                      builder: (context, child) {
                        return IconButton.filled(
                          onPressed: _controller.isSending ? null : _send,
                          style: IconButton.styleFrom(
                            backgroundColor: AppColors.mint,
                            foregroundColor: AppColors.backgroundDeep,
                            disabledBackgroundColor: AppColors.mintMuted,
                            minimumSize: const Size(48, 48),
                          ),
                          icon: _controller.isSending
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2.2,
                                    color: AppColors.backgroundDeep,
                                  ),
                                )
                              : const Icon(Icons.send_rounded, size: 20),
                        );
                      },
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CommentTile extends StatelessWidget {
  final Comment comment;
  final bool isOwner;
  final VoidCallback? onDelete;

  const _CommentTile({
    super.key,
    required this.comment,
    required this.isOwner,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onLongPress: onDelete,
      behavior: HitTestBehavior.opaque,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AppAvatar(
              imageUrl: comment.avatarUrl,
              name: comment.displayName,
              radius: 18,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          comment.displayName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: AppColors.ivory,
                            fontWeight: FontWeight.w700,
                            fontSize: 13.5,
                          ),
                        ),
                      ),
                      if (isOwner) ...[
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 1,
                          ),
                          decoration: BoxDecoration(
                            color: AppColors.mint.withValues(alpha: .16),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: const Text(
                            'Author',
                            style: TextStyle(
                              color: AppColors.mint,
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(width: 8),
                      Text(
                        timeAgo(comment.createdAt),
                        style: const TextStyle(
                          color: AppColors.textSecondary,
                          fontSize: 11.5,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    comment.body,
                    style: const TextStyle(
                      color: AppColors.ivory,
                      fontSize: 14,
                      height: 1.35,
                    ),
                  ),
                ],
              ),
            ),
            if (onDelete != null)
              IconButton(
                tooltip: 'Delete',
                onPressed: onDelete,
                visualDensity: VisualDensity.compact,
                icon: const Icon(
                  Icons.delete_outline_rounded,
                  color: AppColors.textSecondary,
                  size: 19,
                ),
              )
            else
              const SizedBox(width: 8),
          ],
        ),
      ),
    );
  }
}
