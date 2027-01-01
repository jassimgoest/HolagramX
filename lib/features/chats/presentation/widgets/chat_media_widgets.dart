import 'package:flutter/material.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../shared/utils/image_sizing.dart';
import '../../../../shared/services/media_cache.dart';

/// Width of a photo / video message: most of the screen, never huge.
double chatMediaWidth(BuildContext context) {
  final width = MediaQuery.sizeOf(context).width * 0.68;
  return width.clamp(180.0, 300.0).toDouble();
}

/// Shape of the media box. Extreme panoramas / tall shots are limited so one
/// message never takes over the whole screen.
double chatMediaAspect(double? aspect, {required double fallback}) {
  return (aspect ?? fallback).clamp(0.66, 1.6).toDouble();
}

/// Small "sent / seen" ticks: one grey tick while unread, two bright ticks
/// once the other person has opened the chat.
class MessageStatusTicks extends StatelessWidget {
  final bool isRead;
  final Color unreadColor;
  final Color readColor;
  final double size;

  const MessageStatusTicks({
    super.key,
    required this.isRead,
    required this.unreadColor,
    required this.readColor,
    this.size = 15,
  });

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 220),
      transitionBuilder: (child, animation) =>
          ScaleTransition(scale: animation, child: child),
      child: Icon(
        isRead ? Icons.done_all_rounded : Icons.done_rounded,
        key: ValueKey(isRead),
        size: size,
        color: isRead ? readColor : unreadColor,
      ),
    );
  }
}

class _TimeChip extends StatelessWidget {
  final String label;
  final bool? isRead;

  const _TimeChip(this.label, {this.isRead});

  @override
  Widget build(BuildContext context) {
    if (label.isEmpty) return const SizedBox.shrink();

    return Positioned(
      right: 8,
      bottom: 8,
      child: IgnorePointer(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: .48),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 10,
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (isRead != null) ...[
                const SizedBox(width: 4),
                MessageStatusTicks(
                  isRead: isRead!,
                  unreadColor: Colors.white70,
                  readColor: AppColors.mintLight,
                  size: 14,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _MediaFrame extends StatelessWidget {
  final double aspectRatio;
  final double width;
  final bool isMe;
  final List<Widget> children;

  const _MediaFrame({
    required this.aspectRatio,
    required this.width,
    required this.isMe,
    required this.children,
  });

  @override
  Widget build(BuildContext context) {
    final height = width / aspectRatio;

    // A smaller corner on the side where the message "comes from" gives the
    // familiar chat-tail look without a coloured bubble around the photo.
    final radius = BorderRadius.only(
      topLeft: const Radius.circular(20),
      topRight: const Radius.circular(20),
      bottomLeft: Radius.circular(isMe ? 20 : 6),
      bottomRight: Radius.circular(isMe ? 6 : 20),
    );

    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        borderRadius: radius,
        border: Border.all(
          color: isMe
              ? AppColors.mint.withValues(alpha: .55)
              : AppColors.borderSoft,
          width: 1.2,
        ),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(18.8),
        child: Stack(
          fit: StackFit.expand,
          children: [
            const ColoredBox(color: AppColors.surfaceLight),
            ...children,
          ],
        ),
      ),
    );
  }
}

/// A photo message. The box has the photo's real shape from the start, so
/// nothing jumps when the picture finishes loading.
class ChatImageMessage extends StatelessWidget {
  final Future<String> urlFuture;
  final Future<String>? fullUrlFuture;
  final double? aspectRatio;
  final String heroTag;
  final String timeLabel;
  final bool isMe;
  final ValueChanged<String> onOpen;

  /// null hides the ticks; false = sent, true = seen.
  final bool? isRead;

  /// Overrides the default width (used where the message sits in a bubble).
  final double? width;

  const ChatImageMessage({
    super.key,
    required this.urlFuture,
    this.fullUrlFuture,
    required this.aspectRatio,
    required this.heroTag,
    required this.timeLabel,
    required this.isMe,
    required this.onOpen,
    this.isRead,
    this.width,
  });

  Widget _placeholder(IconData icon) {
    return Center(child: Icon(icon, color: AppColors.muted, size: 30));
  }

  @override
  Widget build(BuildContext context) {
    final ratio = chatMediaAspect(aspectRatio, fallback: 4 / 3);
    final frameWidth = width ?? chatMediaWidth(context);

    return _MediaFrame(
      aspectRatio: ratio,
      width: frameWidth,
      isMe: isMe,
      children: [
        FutureBuilder<String>(
          future: urlFuture,
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return _placeholder(Icons.broken_image_outlined);
            }

            final url = snapshot.data;
            if (url == null || url.isEmpty) {
              return _placeholder(Icons.image_outlined);
            }

            return GestureDetector(
              onTap: () async {
                try {
                  final fullUrl = await (fullUrlFuture ?? urlFuture);
                  onOpen(fullUrl);
                } catch (_) {
                  onOpen(url);
                }
              },
              child: Hero(
                tag: heroTag,
                child: Image(
                  image: MediaCache.imageProvider(
                    url,
                    scope: 'chat-image',
                    cacheWidth: imageCacheWidth(context, frameWidth),
                  ),
                  fit: BoxFit.cover,
                  gaplessPlayback: true,
                  filterQuality: FilterQuality.medium,
                  frameBuilder: (context, child, frame, wasSynchronous) {
                    if (wasSynchronous) return child;

                    return AnimatedOpacity(
                      opacity: frame == null ? 0 : 1,
                      duration: const Duration(milliseconds: 220),
                      curve: Curves.easeOut,
                      child: child,
                    );
                  },
                  errorBuilder: (context, error, stackTrace) =>
                      _placeholder(Icons.broken_image_outlined),
                ),
              ),
            );
          },
        ),
        _TimeChip(timeLabel, isRead: isRead),
      ],
    );
  }
}

/// A video message: poster image with a play button. The player itself only
/// starts when the message is tapped.
class ChatVideoMessage extends StatelessWidget {
  final Future<String>? thumbnailUrlFuture;
  final double? aspectRatio;
  final String timeLabel;
  final bool isMe;
  final VoidCallback onPlay;
  final double? width;
  final bool? isRead;

  const ChatVideoMessage({
    super.key,
    required this.thumbnailUrlFuture,
    required this.aspectRatio,
    required this.timeLabel,
    required this.isMe,
    required this.onPlay,
    this.width,
    this.isRead,
  });

  @override
  Widget build(BuildContext context) {
    final ratio = chatMediaAspect(aspectRatio, fallback: 16 / 9);
    final frameWidth = width ?? chatMediaWidth(context);
    final future = thumbnailUrlFuture;

    return _MediaFrame(
      aspectRatio: ratio,
      width: frameWidth,
      isMe: isMe,
      children: [
        if (future != null)
          FutureBuilder<String>(
            future: future,
            builder: (context, snapshot) {
              final url = snapshot.data;
              if (url == null || url.isEmpty) return const SizedBox.shrink();

              return Image(
                image: MediaCache.imageProvider(
                  url,
                  scope: 'chat-poster',
                  cacheWidth: imageCacheWidth(context, frameWidth),
                ),
                fit: BoxFit.cover,
                gaplessPlayback: true,
                filterQuality: FilterQuality.medium,
                errorBuilder: (context, error, stackTrace) =>
                    const SizedBox.shrink(),
              );
            },
          ),
        const DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.bottomCenter,
              end: Alignment.center,
              colors: [Color(0x66000000), Color(0x00000000)],
            ),
          ),
        ),
        Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: onPlay,
            child: Center(
              child: Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: .55),
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white54, width: 1.4),
                ),
                child: const Icon(
                  Icons.play_arrow_rounded,
                  color: Colors.white,
                  size: 36,
                ),
              ),
            ),
          ),
        ),
        const Positioned(
          left: 10,
          bottom: 9,
          child: IgnorePointer(
            child: Icon(Icons.videocam_rounded, color: Colors.white, size: 18),
          ),
        ),
        _TimeChip(timeLabel, isRead: isRead),
      ],
    );
  }
}
