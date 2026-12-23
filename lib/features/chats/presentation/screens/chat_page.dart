import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:video_player/video_player.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../shared/utils/image_sizing.dart';
import '../../domain/entities/chat_contact.dart';
import '../../domain/entities/chat_message.dart';
import '../controllers/chat_controller.dart';
import '../../../profile/presentation/screens/user_profile_page.dart';

class ChatPage extends StatefulWidget {
  final ChatContact contact;
  final ChatController controller;

  const ChatPage({super.key, required this.contact, required this.controller});

  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> {
  final TextEditingController messageController = TextEditingController();
  final ScrollController scrollController = ScrollController();
  final ImagePicker imagePicker = ImagePicker();

  bool isSending = false;
  bool isUploadingMedia = false;
  bool _isRestoringScroll = false;

  String get conversationId => widget.contact.conversationId!;

  @override
  void initState() {
    super.initState();
    scrollController.addListener(_onScroll);

    // The first page is fetched before ChatPage is pushed. Start at the latest
    // message after the first layout has established the list dimensions.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !scrollController.hasClients) return;
      scrollController.jumpTo(scrollController.position.maxScrollExtent);
    });
  }

  void _onScroll() {
    if (!mounted || _isRestoringScroll || !scrollController.hasClients) return;
    if (scrollController.position.pixels > 130) return;
    if (!widget.controller.hasMoreOlderMessages(conversationId) ||
        widget.controller.isLoadingOlderMessages(conversationId) ||
        widget.controller.isLoadingConversation(conversationId)) {
      return;
    }
    _loadOlderMessages();
  }

  Future<void> _loadOlderMessages() async {
    if (!mounted || !scrollController.hasClients) return;

    final position = scrollController.position;
    final oldPixels = position.pixels;
    final oldMaxExtent = position.maxScrollExtent;

    try {
      await widget.controller.loadOlderMessages(conversationId);
    } catch (e) {
      debugPrint('Could not load older messages: $e');
      return;
    }

    if (!mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !scrollController.hasClients) return;
      final newPosition = scrollController.position;
      final addedExtent = newPosition.maxScrollExtent - oldMaxExtent;
      if (addedExtent <= 0) return;

      _isRestoringScroll = true;
      final target = (oldPixels + addedExtent)
          .clamp(newPosition.minScrollExtent, newPosition.maxScrollExtent)
          .toDouble();
      scrollController.jumpTo(target);
      _isRestoringScroll = false;
    });
  }

  Future<void> sendMessage() async {
    final text = messageController.text.trim();

    if (text.isEmpty || isSending || isUploadingMedia) return;

    messageController.clear();

    setState(() {
      isSending = true;
    });

    try {
      await widget.controller.sendMessage(conversationId, text);
      _scrollToBottom();
    } catch (e) {
      if (!mounted) return;

      messageController.text = text;

      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Message could not be sent: $e')));
    } finally {
      if (mounted) {
        setState(() {
          isSending = false;
        });
      }
    }
  }

  Future<void> showMediaPicker() async {
    if (isUploadingMedia || isSending) return;

    final selectedType = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: AppColors.surface,
      builder: (context) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'Send media',
                  style: TextStyle(
                    color: AppColors.ivory,
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 18),
                ListTile(
                  leading: const Icon(
                    Icons.photo_outlined,
                    color: AppColors.mint,
                  ),
                  title: const Text(
                    'Choose photo',
                    style: TextStyle(color: AppColors.ivory),
                  ),
                  onTap: () => Navigator.pop(context, 'image'),
                ),
                ListTile(
                  leading: const Icon(
                    Icons.video_library_outlined,
                    color: AppColors.mint,
                  ),
                  title: const Text(
                    'Choose video',
                    style: TextStyle(color: AppColors.ivory),
                  ),
                  onTap: () => Navigator.pop(context, 'video'),
                ),
              ],
            ),
          ),
        );
      },
    );

    if (!mounted || selectedType == null) return;

    try {
      XFile? file;

      if (selectedType == 'image') {
        file = await imagePicker.pickImage(
          source: ImageSource.gallery,
          imageQuality: 90,
          maxWidth: 2048,
          maxHeight: 2048,
        );
      } else {
        file = await imagePicker.pickVideo(
          source: ImageSource.gallery,
          maxDuration: const Duration(minutes: 5),
        );
      }

      if (file == null || !mounted) return;

      await uploadMedia(file, selectedType);
    } catch (e) {
      if (!mounted) return;

      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Could not select media: $e')));
    }
  }

  Future<void> uploadMedia(XFile file, String mediaType) async {
    if (isUploadingMedia) return;

    setState(() {
      isUploadingMedia = true;
    });

    try {
      await widget.controller.sendMedia(conversationId, file, mediaType);

      if (!mounted) return;

      _scrollToBottom();

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            mediaType == 'image'
                ? 'Photo sent successfully'
                : 'Video sent successfully',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;

      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Media upload failed: $e')));
    } finally {
      if (mounted) {
        setState(() {
          isUploadingMedia = false;
        });
      }
    }
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !scrollController.hasClients) return;

      scrollController.animateTo(
        scrollController.position.maxScrollExtent,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
      );
    });
  }

  Future<void> _openContactProfile() async {
    if (widget.contact.id.isEmpty) return;

    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => UserProfilePage(
          userId: widget.contact.id,
          chatController: widget.controller,
        ),
      ),
    );
  }

  Widget _buildImageMessage(ChatMessage message) {
    final path = message.mediaPath;
    const imageWidth = 248.0;
    const imageHeight = 186.0;

    if (path == null || path.isEmpty) {
      return _imagePlaceholder(
        width: imageWidth,
        height: imageHeight,
        message: 'Image unavailable',
        showRetry: false,
      );
    }

    return FutureBuilder<String>(
      future: widget.controller.getMediaUrl(path),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return _imagePlaceholder(
            width: imageWidth,
            height: imageHeight,
            message: 'Loading photo…',
          );
        }

        if (snapshot.hasError || !snapshot.hasData || snapshot.data!.isEmpty) {
          return _imagePlaceholder(
            width: imageWidth,
            height: imageHeight,
            message: 'Could not load photo',
            showRetry: false,
          );
        }

        final imageUrl = snapshot.data!;
        final heroTag = 'chat-photo-${message.id}';

        return ClipRRect(
          borderRadius: BorderRadius.circular(15),
          child: SizedBox(
            width: imageWidth,
            height: imageHeight,
            child: Stack(
              fit: StackFit.expand,
              children: [
                Material(
                  color: AppColors.surfaceLight,
                  child: InkWell(
                    onTap: () =>
                        _openImageViewer(imageUrl: imageUrl, heroTag: heroTag),
                    child: Hero(
                      tag: heroTag,
                      child: Image.network(
                        imageUrl,
                        width: imageWidth,
                        height: imageHeight,
                        fit: BoxFit.cover,
                        // Width only: setting cacheHeight too would squash
                        // every photo to the same 4:3 shape.
                        cacheWidth: imageCacheWidth(context, imageWidth),
                        gaplessPlayback: true,
                        filterQuality: FilterQuality.medium,
                        frameBuilder:
                            (context, child, frame, wasSynchronouslyLoaded) {
                              if (wasSynchronouslyLoaded || frame != null) {
                                return AnimatedOpacity(
                                  opacity: 1,
                                  duration: const Duration(milliseconds: 180),
                                  curve: Curves.easeOut,
                                  child: child,
                                );
                              }

                              return _imagePlaceholder(
                                width: imageWidth,
                                height: imageHeight,
                                message: 'Loading photo…',
                              );
                            },
                        loadingBuilder: (context, child, progress) {
                          if (progress == null) return child;

                          final expected = progress.expectedTotalBytes;
                          final value = expected == null
                              ? null
                              : progress.cumulativeBytesLoaded / expected;

                          return Stack(
                            fit: StackFit.expand,
                            children: [
                              _imagePlaceholder(
                                width: imageWidth,
                                height: imageHeight,
                                message: 'Loading photo…',
                              ),
                              Positioned(
                                left: 22,
                                right: 22,
                                bottom: 18,
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(8),
                                  child: LinearProgressIndicator(
                                    value: value,
                                    minHeight: 3,
                                    backgroundColor: AppColors.muted.withValues(
                                      alpha: .25,
                                    ),
                                    valueColor:
                                        const AlwaysStoppedAnimation<Color>(
                                          AppColors.mint,
                                        ),
                                  ),
                                ),
                              ),
                            ],
                          );
                        },
                        errorBuilder: (context, error, stackTrace) {
                          return _imagePlaceholder(
                            width: imageWidth,
                            height: imageHeight,
                            message: 'Photo failed to load',
                            showRetry: false,
                          );
                        },
                      ),
                    ),
                  ),
                ),
                Positioned(
                  right: 9,
                  bottom: 9,
                  child: IgnorePointer(
                    child: Container(
                      padding: const EdgeInsets.all(7),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: .48),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: .16),
                        ),
                      ),
                      child: const Icon(
                        Icons.open_in_full_rounded,
                        color: Colors.white,
                        size: 15,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _imagePlaceholder({
    required double width,
    required double height,
    required String message,
    bool showRetry = true,
  }) {
    return Container(
      width: width,
      height: height,
      color: AppColors.surfaceLight,
      alignment: Alignment.center,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (showRetry)
            const SizedBox(
              width: 24,
              height: 24,
              child: CircularProgressIndicator(
                strokeWidth: 2.4,
                color: AppColors.mint,
              ),
            )
          else
            const Icon(
              Icons.broken_image_outlined,
              color: AppColors.muted,
              size: 27,
            ),
          const SizedBox(height: 10),
          Text(
            message,
            style: const TextStyle(color: AppColors.muted, fontSize: 11),
          ),
        ],
      ),
    );
  }

  void _openImageViewer({required String imageUrl, required String heroTag}) {
    showDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: .94),
      builder: (dialogContext) {
        return Dialog(
          backgroundColor: Colors.transparent,
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 10,
            vertical: 28,
          ),
          child: Stack(
            children: [
              Center(
                child: InteractiveViewer(
                  minScale: 0.8,
                  maxScale: 5,
                  boundaryMargin: const EdgeInsets.all(48),
                  child: Hero(
                    tag: heroTag,
                    child: Image.network(
                      imageUrl,
                      fit: BoxFit.contain,
                      filterQuality: FilterQuality.high,
                      errorBuilder: (context, error, stackTrace) {
                        return const Icon(
                          Icons.broken_image_outlined,
                          color: Colors.white70,
                          size: 52,
                        );
                      },
                    ),
                  ),
                ),
              ),
              Positioned(
                top: 4,
                right: 4,
                child: Material(
                  color: Colors.black.withValues(alpha: .55),
                  shape: const CircleBorder(),
                  child: IconButton(
                    tooltip: 'Close photo',
                    onPressed: () => Navigator.pop(dialogContext),
                    icon: const Icon(Icons.close_rounded),
                    color: Colors.white,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildVideoMessage(ChatMessage message) {
    final path = message.mediaPath;

    if (path == null || path.isEmpty) {
      return const Text(
        'Video unavailable',
        style: TextStyle(color: AppColors.ivory),
      );
    }

    return _ChatVideoPlayer(
      key: ValueKey(message.id),
      urlFuture: widget.controller.getMediaUrl(path),
    );
  }

  Widget _buildMessageContent(ChatMessage message) {
    if (message.messageType == 'image') {
      return _buildImageMessage(message);
    }

    if (message.messageType == 'video') {
      return _buildVideoMessage(message);
    }

    return Text(
      message.text,
      style: TextStyle(
        color: message.isMe ? AppColors.background : AppColors.ivory,
        fontSize: 15,
      ),
    );
  }

  Future<void> _confirmDeleteMessage(ChatMessage message) async {
    if (!message.isMe) return;

    final shouldDelete = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: const Text(
          'Delete for everyone?',
          style: TextStyle(color: AppColors.ivory),
        ),
        content: const Text(
          'This message will be removed from both sides of the conversation.',
          style: TextStyle(color: AppColors.muted),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text(
              'Delete for everyone',
              style: TextStyle(color: Colors.redAccent),
            ),
          ),
        ],
      ),
    );

    if (shouldDelete != true || !mounted) return;

    try {
      await widget.controller.deleteMessageForEveryone(conversationId, message);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Message deleted for everyone.')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not delete message: $error')),
      );
    }
  }

  Widget _buildMessage(ChatMessage message) {
    final isMedia =
        message.messageType == 'image' || message.messageType == 'video';

    return GestureDetector(
      onLongPress: message.isMe ? () => _confirmDeleteMessage(message) : null,
      child: Align(
        alignment: message.isMe ? Alignment.centerRight : Alignment.centerLeft,
        child: Container(
          margin: const EdgeInsets.only(bottom: 10),
          padding: EdgeInsets.all(isMedia ? 6 : 11),
          constraints: BoxConstraints(
            maxWidth: MediaQuery.sizeOf(context).width * 0.78,
          ),
          decoration: BoxDecoration(
            color: message.isMe ? AppColors.mint : AppColors.surfaceElevated,
            borderRadius: BorderRadius.only(
              topLeft: const Radius.circular(18),
              topRight: const Radius.circular(18),
              bottomLeft: Radius.circular(message.isMe ? 18 : 5),
              bottomRight: Radius.circular(message.isMe ? 5 : 18),
            ),
            border: message.isMe
                ? null
                : Border.all(color: AppColors.borderSoft, width: .7),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              _buildMessageContent(message),
              Padding(
                padding: EdgeInsets.only(
                  top: 5,
                  left: isMedia ? 5 : 0,
                  right: isMedia ? 5 : 0,
                  bottom: isMedia ? 2 : 0,
                ),
                child: Text(
                  TimeOfDay.fromDateTime(message.createdAt).format(context),
                  style: TextStyle(
                    fontSize: 10,
                    color: message.isMe
                        ? AppColors.background.withValues(alpha: .72)
                        : AppColors.muted,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    scrollController.removeListener(_onScroll);
    messageController.dispose();
    scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: InkWell(
          onTap: _openContactProfile,
          borderRadius: BorderRadius.circular(24),
          child: Row(
            children: [
              CircleAvatar(
                radius: 19,
                backgroundColor: AppColors.surfaceLight,
                backgroundImage:
                    widget.contact.avatarUrl != null &&
                        widget.contact.avatarUrl!.isNotEmpty
                    ? NetworkImage(widget.contact.avatarUrl!)
                    : null,
                child:
                    widget.contact.avatarUrl == null ||
                        widget.contact.avatarUrl!.isEmpty
                    ? Text(
                        widget.contact.name.isNotEmpty
                            ? widget.contact.name[0].toUpperCase()
                            : '?',
                        style: const TextStyle(
                          color: AppColors.mint,
                          fontWeight: FontWeight.bold,
                        ),
                      )
                    : null,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.contact.name,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: AppColors.ivory,
                      ),
                    ),
                    Text(
                      '@${widget.contact.username}',
                      style: const TextStyle(
                        fontSize: 11,
                        color: AppColors.muted,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
      body: Column(
        children: [
          Expanded(
            child: AnimatedBuilder(
              animation: widget.controller.messagesListenableFor(
                conversationId,
              ),
              builder: (context, child) {
                final messages = widget.controller.messagesFor(conversationId);

                if (messages.isEmpty) {
                  return const Center(
                    child: Text(
                      'Start your conversation',
                      style: TextStyle(color: AppColors.muted),
                    ),
                  );
                }

                return ListView.builder(
                  controller: scrollController,
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: const EdgeInsets.all(16),
                  itemCount: messages.length,
                  itemBuilder: (context, index) {
                    final message = messages[index];
                    return KeyedSubtree(
                      key: ValueKey(message.id),
                      child: _buildMessage(message),
                    );
                  },
                );
              },
            ),
          ),
          if (isUploadingMedia)
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Row(
                children: [
                  SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: AppColors.mint,
                    ),
                  ),
                  SizedBox(width: 10),
                  Text(
                    'Uploading media...',
                    style: TextStyle(color: AppColors.muted),
                  ),
                ],
              ),
            ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 8, 12, 12),
              child: Row(
                children: [
                  IconButton(
                    onPressed: isUploadingMedia || isSending
                        ? null
                        : showMediaPicker,
                    icon: const Icon(Icons.attach_file),
                    color: AppColors.mint,
                    tooltip: 'Send photo or video',
                  ),
                  Expanded(
                    child: TextField(
                      controller: messageController,
                      minLines: 1,
                      maxLines: 5,
                      textCapitalization: TextCapitalization.sentences,
                      textInputAction: TextInputAction.send,
                      style: const TextStyle(
                        color: AppColors.ivory,
                        fontSize: 14,
                      ),
                      decoration: InputDecoration(
                        hintText: 'Write a message...',
                        filled: true,
                        fillColor: AppColors.surface,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 12,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(25),
                          borderSide: BorderSide.none,
                        ),
                      ),
                      onSubmitted: (_) => sendMessage(),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    onPressed: isSending || isUploadingMedia
                        ? null
                        : sendMessage,
                    style: IconButton.styleFrom(
                      backgroundColor: AppColors.mint,
                      foregroundColor: AppColors.background,
                    ),
                    icon: isSending
                        ? const SizedBox(
                            width: 19,
                            height: 19,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.send),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ChatVideoPlayer extends StatefulWidget {
  final Future<String> urlFuture;

  const _ChatVideoPlayer({super.key, required this.urlFuture});

  @override
  State<_ChatVideoPlayer> createState() => _ChatVideoPlayerState();
}

class _ChatVideoPlayerState extends State<_ChatVideoPlayer> {
  VideoPlayerController? videoController;
  bool isInitializing = true;
  String? errorMessage;

  @override
  void initState() {
    super.initState();
    initializeVideo();
  }

  Future<void> initializeVideo() async {
    try {
      final url = await widget.urlFuture;

      final controller = VideoPlayerController.networkUrl(Uri.parse(url));

      videoController = controller;
      await controller.initialize();

      if (!mounted) {
        await controller.dispose();
        return;
      }

      await controller.setLooping(false);

      if (!mounted) return;

      setState(() {
        isInitializing = false;
      });
    } catch (e) {
      if (!mounted) return;

      setState(() {
        isInitializing = false;
        errorMessage = e.toString();
      });
    }
  }

  @override
  void dispose() {
    videoController?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (isInitializing) {
      return const SizedBox(
        width: 230,
        height: 184,
        child: Center(child: CircularProgressIndicator(color: AppColors.mint)),
      );
    }

    if (errorMessage != null || videoController == null) {
      return const SizedBox(
        width: 230,
        height: 184,
        child: Center(
          child: Text(
            'Could not load video',
            style: TextStyle(color: AppColors.ivory),
          ),
        ),
      );
    }

    final controller = videoController!;

    return SizedBox(
      width: 230,
      child: Column(
        children: [
          AspectRatio(
            aspectRatio: 16 / 9,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: ColoredBox(
                color: AppColors.backgroundDeep,
                child: FittedBox(
                  fit: BoxFit.contain,
                  child: SizedBox(
                    width: controller.value.size.width,
                    height: controller.value.size.height,
                    child: VideoPlayer(controller),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 5),
          Row(
            children: [
              IconButton(
                onPressed: () {
                  setState(() {
                    if (controller.value.isPlaying) {
                      controller.pause();
                    } else {
                      controller.play();
                    }
                  });
                },
                icon: Icon(
                  controller.value.isPlaying
                      ? Icons.pause_circle
                      : Icons.play_circle,
                  color: AppColors.mint,
                  size: 30,
                ),
              ),
              Expanded(
                child: VideoProgressIndicator(
                  controller,
                  allowScrubbing: true,
                  colors: const VideoProgressColors(
                    playedColor: AppColors.mint,
                    bufferedColor: AppColors.muted,
                    backgroundColor: AppColors.surfaceLight,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
