import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../shared/utils/image_sizing.dart';
import '../../../../shared/services/media_cache.dart';
import '../../../../shared/widgets/app_avatar.dart';
import '../../data/repositories/pulse_repository.dart';
import '../../domain/entities/pulse.dart';
import 'pulse_sound.dart';

/// One full-screen Pulse: video, poster, gestures and the info / action
/// overlays. The video controller is owned by [PulseFeedView].
class PulseVideoItem extends StatefulWidget {
  final Pulse pulse;
  final PulseRepository repository;
  final VideoPlayerController? videoController;
  final bool hasFailed;
  final bool isUserPaused;
  final bool isMine;
  final VoidCallback onTogglePause;
  final VoidCallback onLike;
  final VoidCallback onComments;
  final VoidCallback onDoubleTapLike;
  final VoidCallback onOpenProfile;
  final VoidCallback onDelete;
  final VoidCallback onRetry;

  const PulseVideoItem({
    super.key,
    required this.pulse,
    required this.repository,
    required this.videoController,
    required this.hasFailed,
    required this.isUserPaused,
    required this.isMine,
    required this.onTogglePause,
    required this.onLike,
    required this.onComments,
    required this.onDoubleTapLike,
    required this.onOpenProfile,
    required this.onDelete,
    required this.onRetry,
  });

  @override
  State<PulseVideoItem> createState() => _PulseVideoItemState();
}

class _PulseVideoItemState extends State<PulseVideoItem>
    with SingleTickerProviderStateMixin {
  static const Duration _doubleTapWindow = Duration(milliseconds: 300);

  late final AnimationController _heartController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 700),
  );

  late final Animation<double> _heartScale = TweenSequence<double>([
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
  ]).animate(_heartController);

  late final Animation<double> _heartOpacity = TweenSequence<double>([
    TweenSequenceItem(tween: ConstantTween(1.0), weight: 70),
    TweenSequenceItem(tween: Tween(begin: 1.0, end: 0.0), weight: 30),
  ]).animate(_heartController);

  DateTime? _lastTap;
  bool _captionExpanded = false;

  @override
  void dispose() {
    _heartController.dispose();
    super.dispose();
  }

  /// A single tap pauses / resumes at once (no waiting for a possible second
  /// tap). A second tap within the window also likes, and its toggle undoes
  /// the first one, so a double tap never leaves the video paused.
  void _handleTap() {
    final now = DateTime.now();
    final last = _lastTap;

    widget.onTogglePause();

    if (last != null && now.difference(last) < _doubleTapWindow) {
      _lastTap = null;
      _heartController.forward(from: 0);
      widget.onDoubleTapLike();
      return;
    }

    _lastTap = now;
  }

  BoxFit get _fit =>
      widget.pulse.aspectRatio < 0.85 ? BoxFit.cover : BoxFit.contain;

  Widget _buildPoster() {
    final path = widget.pulse.thumbnailPath;
    if (path == null) return const SizedBox.shrink();

    return FutureBuilder<String>(
      future: widget.repository.signedUrl(path),
      builder: (context, snapshot) {
        final url = snapshot.data;
        if (url == null || url.isEmpty) return const SizedBox.shrink();

        return SizedBox.expand(
          child: Image(
            image: MediaCache.imageProvider(
              url,
              scope: 'pulse-poster',
              cacheWidth: imageCacheWidth(
                context,
                MediaQuery.sizeOf(context).width,
              ),
            ),
            fit: _fit,
            gaplessPlayback: true,
            filterQuality: FilterQuality.medium,
            errorBuilder: (context, error, stackTrace) =>
                const SizedBox.shrink(),
          ),
        );
      },
    );
  }

  Widget _buildVideo(VideoPlayerController controller) {
    return ValueListenableBuilder<VideoPlayerValue>(
      valueListenable: controller,
      child: VideoPlayer(controller),
      builder: (context, value, child) {
        if (!value.isInitialized || value.size.isEmpty) {
          return const SizedBox.shrink();
        }

        // Keep the poster until the first frame is really on screen.
        final showing = value.isPlaying || value.position > Duration.zero;

        return AnimatedOpacity(
          opacity: showing ? 1 : 0,
          duration: const Duration(milliseconds: 220),
          child: SizedBox.expand(
            child: FittedBox(
              fit: value.aspectRatio < 0.85 ? BoxFit.cover : BoxFit.contain,
              child: SizedBox(
                width: value.size.width,
                height: value.size.height,
                child: child,
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildStatus() {
    if (widget.hasFailed) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.error_outline_rounded,
              color: Colors.white70,
              size: 44,
            ),
            const SizedBox(height: 12),
            const Text(
              "This video can't be played right now",
              style: TextStyle(color: Colors.white70),
            ),
            const SizedBox(height: 14),
            OutlinedButton.icon(
              onPressed: widget.onRetry,
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Try again'),
            ),
          ],
        ),
      );
    }

    final controller = widget.videoController;

    if (controller == null) return const _LoadingDot();

    return ValueListenableBuilder<VideoPlayerValue>(
      valueListenable: controller,
      builder: (context, value, _) {
        final loading = !value.isInitialized || value.isBuffering;
        return loading ? const _LoadingDot() : const SizedBox.shrink();
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final pulse = widget.pulse;
    final controller = widget.videoController;

    return Stack(
      fit: StackFit.expand,
      children: [
        const ColoredBox(color: Colors.black),
        _buildPoster(),
        if (controller != null) _buildVideo(controller),
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _handleTap,
          ),
        ),
        _buildStatus(),
        const Positioned(
          left: 0,
          right: 0,
          top: 0,
          height: 140,
          child: IgnorePointer(child: _Fade(topToBottom: true)),
        ),
        const Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          height: 280,
          child: IgnorePointer(child: _Fade(topToBottom: false)),
        ),
        IgnorePointer(
          child: Center(
            child: AnimatedOpacity(
              opacity: widget.isUserPaused ? 1 : 0,
              duration: const Duration(milliseconds: 160),
              child: Container(
                width: 84,
                height: 84,
                decoration: const BoxDecoration(
                  color: AppColors.overlay,
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.play_arrow_rounded,
                  color: Colors.white,
                  size: 56,
                ),
              ),
            ),
          ),
        ),
        IgnorePointer(
          child: Center(
            child: AnimatedBuilder(
              animation: _heartController,
              builder: (context, child) {
                if (!_heartController.isAnimating) {
                  return const SizedBox.shrink();
                }

                return Opacity(
                  opacity: _heartOpacity.value,
                  child: Transform.scale(
                    scale: _heartScale.value,
                    child: child,
                  ),
                );
              },
              child: const Icon(
                Icons.favorite,
                color: Colors.white,
                size: 110,
                shadows: [Shadow(blurRadius: 28, color: AppColors.overlay)],
              ),
            ),
          ),
        ),
        Positioned(left: 16, right: 86, bottom: 24, child: _buildInfo(pulse)),
        Positioned(right: 10, bottom: 24, child: _buildActions(pulse)),
        if (controller != null)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: ValueListenableBuilder<VideoPlayerValue>(
              valueListenable: controller,
              builder: (context, value, _) {
                if (!value.isInitialized) return const SizedBox.shrink();

                return VideoProgressIndicator(
                  controller,
                  allowScrubbing: false,
                  padding: EdgeInsets.zero,
                  colors: const VideoProgressColors(
                    playedColor: AppColors.mint,
                    bufferedColor: Colors.white24,
                    backgroundColor: Colors.white12,
                  ),
                );
              },
            ),
          ),
      ],
    );
  }

  Widget _buildInfo(Pulse pulse) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        GestureDetector(
          onTap: widget.onOpenProfile,
          behavior: HitTestBehavior.opaque,
          child: Row(
            children: [
              AppAvatar(
                imageUrl: pulse.avatarUrl,
                name: pulse.displayName,
                radius: 19,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      pulse.displayName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w800,
                        fontSize: 15,
                      ),
                    ),
                    if (pulse.username.isNotEmpty)
                      Text(
                        '@${pulse.username}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 12,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (pulse.caption.isNotEmpty) ...[
          const SizedBox(height: 10),
          GestureDetector(
            onTap: () => setState(() => _captionExpanded = !_captionExpanded),
            child: AnimatedSize(
              duration: const Duration(milliseconds: 180),
              alignment: Alignment.topLeft,
              child: Text(
                pulse.caption,
                maxLines: _captionExpanded ? 8 : 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 14,
                  height: 1.35,
                  shadows: [Shadow(blurRadius: 8, color: Colors.black54)],
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildActions(Pulse pulse) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _ActionButton(
          icon: pulse.isLiked ? Icons.favorite : Icons.favorite_border,
          color: pulse.isLiked ? AppColors.like : Colors.white,
          label: pulse.likesCount > 0 ? _compactCount(pulse.likesCount) : null,
          onTap: widget.onLike,
        ),
        const SizedBox(height: 18),
        _ActionButton(
          icon: Icons.mode_comment_outlined,
          label: pulse.commentsCount > 0
              ? _compactCount(pulse.commentsCount)
              : null,
          onTap: widget.onComments,
        ),
        const SizedBox(height: 18),
        ValueListenableBuilder<bool>(
          valueListenable: PulseSound.muted,
          builder: (context, muted, _) => _ActionButton(
            icon: muted ? Icons.volume_off_rounded : Icons.volume_up_rounded,
            onTap: () => PulseSound.muted.value = !muted,
          ),
        ),
        if (widget.isMine) ...[
          const SizedBox(height: 18),
          _ActionButton(
            icon: Icons.delete_outline_rounded,
            onTap: widget.onDelete,
          ),
        ],
      ],
    );
  }

  String _compactCount(int value) {
    if (value >= 1000000) return '${(value / 1000000).toStringAsFixed(1)}M';
    if (value >= 1000) return '${(value / 1000).toStringAsFixed(1)}K';
    return '$value';
  }
}

class _ActionButton extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String? label;
  final VoidCallback onTap;

  const _ActionButton({
    required this.icon,
    required this.onTap,
    this.color = Colors.white,
    this.label,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 180),
            transitionBuilder: (child, animation) =>
                ScaleTransition(scale: animation, child: child),
            child: Icon(
              icon,
              key: ValueKey(icon),
              color: color,
              size: 32,
              shadows: const [Shadow(blurRadius: 10, color: Colors.black54)],
            ),
          ),
          if (label != null) ...[
            const SizedBox(height: 3),
            Text(
              label!,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 12,
                fontWeight: FontWeight.w700,
                shadows: [Shadow(blurRadius: 8, color: Colors.black54)],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _Fade extends StatelessWidget {
  final bool topToBottom;

  const _Fade({required this.topToBottom});

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: topToBottom ? Alignment.topCenter : Alignment.bottomCenter,
          end: topToBottom ? Alignment.bottomCenter : Alignment.topCenter,
          colors: [Colors.black.withValues(alpha: .62), Colors.transparent],
        ),
      ),
    );
  }
}

class _LoadingDot extends StatelessWidget {
  const _LoadingDot();

  @override
  Widget build(BuildContext context) {
    return const Center(
      child: SizedBox(
        width: 30,
        height: 30,
        child: CircularProgressIndicator(
          strokeWidth: 2.5,
          color: Colors.white70,
        ),
      ),
    );
  }
}

/// Time label helper reused by the profile grid.
String pulseDurationLabel(int? durationMs) {
  if (durationMs == null || durationMs <= 0) return '';

  final seconds = (durationMs / 1000).round();
  final minutes = seconds ~/ 60;
  final rest = (seconds % 60).toString().padLeft(2, '0');

  return '$minutes:$rest';
}
