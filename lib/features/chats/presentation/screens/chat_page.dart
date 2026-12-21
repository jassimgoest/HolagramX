import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:video_player/video_player.dart';

import '../../../../core/theme/app_colors.dart';
import '../../domain/entities/chat_contact.dart';
import '../../domain/entities/chat_message.dart';
import '../controllers/chat_controller.dart';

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

  String get conversationId => widget.contact.conversationId!;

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
          imageQuality: 85,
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

  Widget _buildImageMessage(ChatMessage message) {
    final path = message.mediaPath;

    if (path == null || path.isEmpty) {
      return const Text(
        'Image unavailable',
        style: TextStyle(color: AppColors.ivory),
      );
    }

    return FutureBuilder<String>(
      future: widget.controller.getMediaUrl(path),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const SizedBox(
            width: 220,
            height: 180,
            child: Center(
              child: CircularProgressIndicator(color: AppColors.mint),
            ),
          );
        }

        if (snapshot.hasError || !snapshot.hasData) {
          return const SizedBox(
            width: 220,
            height: 120,
            child: Center(
              child: Text(
                'Could not load image',
                style: TextStyle(color: AppColors.ivory),
              ),
            ),
          );
        }

        return ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: Image.network(
            snapshot.data!,
            width: 230,
            fit: BoxFit.cover,
            loadingBuilder: (context, child, progress) {
              if (progress == null) return child;

              return const SizedBox(
                width: 220,
                height: 180,
                child: Center(
                  child: CircularProgressIndicator(color: AppColors.mint),
                ),
              );
            },
            errorBuilder: (context, error, stackTrace) {
              return const SizedBox(
                width: 220,
                height: 120,
                child: Center(
                  child: Text(
                    'Image failed to load',
                    style: TextStyle(color: AppColors.ivory),
                  ),
                ),
              );
            },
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

  Widget _buildMessage(ChatMessage message) {
    return Align(
      alignment: message.isMe ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(11),
        constraints: const BoxConstraints(maxWidth: 290),
        decoration: BoxDecoration(
          color: message.isMe ? AppColors.mint : AppColors.surface,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            _buildMessageContent(message),
            const SizedBox(height: 5),
            Text(
              TimeOfDay.fromDateTime(message.createdAt).format(context),
              style: TextStyle(
                fontSize: 10,
                color: message.isMe ? AppColors.background : AppColors.muted,
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  void dispose() {
    messageController.dispose();
    scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: Row(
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
                    style: const TextStyle(fontSize: 16),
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
      body: Column(
        children: [
          Expanded(
            child: AnimatedBuilder(
              animation: widget.controller,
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
                  padding: const EdgeInsets.all(16),
                  itemCount: messages.length,
                  itemBuilder: (context, index) {
                    return _buildMessage(messages[index]);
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
        height: 170,
        child: Center(child: CircularProgressIndicator(color: AppColors.mint)),
      );
    }

    if (errorMessage != null || videoController == null) {
      return const SizedBox(
        width: 230,
        height: 130,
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
            aspectRatio: controller.value.aspectRatio > 0
                ? controller.value.aspectRatio
                : 16 / 9,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: VideoPlayer(controller),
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
