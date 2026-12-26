import 'dart:async';

import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../../core/theme/app_colors.dart';

/// Full-screen video player with play / pause, seek bar and mute.
///
/// The player is created only when this page opens, so a chat full of videos
/// never holds more than one decoder.
class VideoViewerPage extends StatefulWidget {
  final Future<String> urlFuture;
  final String? title;

  const VideoViewerPage({super.key, required this.urlFuture, this.title});

  static Future<void> open(
    BuildContext context, {
    required Future<String> urlFuture,
    String? title,
  }) {
    return Navigator.of(context).push(
      MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (_) => VideoViewerPage(urlFuture: urlFuture, title: title),
      ),
    );
  }

  @override
  State<VideoViewerPage> createState() => _VideoViewerPageState();
}

class _VideoViewerPageState extends State<VideoViewerPage>
    with WidgetsBindingObserver {
  VideoPlayerController? _controller;
  Timer? _hideTimer;

  Object? _error;
  bool _controlsVisible = true;
  bool _muted = false;
  bool _disposed = false;
  double? _dragValue;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _start();
  }

  @override
  void dispose() {
    _disposed = true;
    _hideTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _controller?.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _controller?.pause();
  }

  Future<void> _start() async {
    VideoPlayerController? controller;

    try {
      final url = await widget.urlFuture;
      if (_disposed) return;

      controller = VideoPlayerController.networkUrl(Uri.parse(url));
      await controller.initialize();

      if (_disposed) {
        await controller.dispose();
        return;
      }

      _controller = controller;
      await controller.play();
      _scheduleHide();

      if (mounted) setState(() {});
    } catch (e) {
      await controller?.dispose();
      if (mounted && !_disposed) setState(() => _error = e);
    }
  }

  void _scheduleHide() {
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(seconds: 3), () {
      if (!mounted || _disposed) return;

      if (_controller?.value.isPlaying ?? false) {
        setState(() => _controlsVisible = false);
      }
    });
  }

  void _toggleControls() {
    setState(() => _controlsVisible = !_controlsVisible);
    if (_controlsVisible) _scheduleHide();
  }

  Future<void> _togglePlay() async {
    final controller = _controller;
    if (controller == null) return;

    final value = controller.value;
    final atEnd =
        value.duration > Duration.zero && value.position >= value.duration;

    if (value.isPlaying) {
      await controller.pause();
      _hideTimer?.cancel();
    } else {
      if (atEnd) await controller.seekTo(Duration.zero);
      await controller.play();
      _scheduleHide();
    }

    if (mounted) setState(() => _controlsVisible = true);
  }

  Future<void> _toggleMute() async {
    final controller = _controller;
    if (controller == null) return;

    _muted = !_muted;
    await controller.setVolume(_muted ? 0 : 1);

    if (mounted) setState(() {});
  }

  String _format(Duration value) {
    final minutes = value.inMinutes;
    final seconds = (value.inSeconds % 60).toString().padLeft(2, '0');

    return '$minutes:$seconds';
  }

  Widget _buildBody(VideoPlayerController controller) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _toggleControls,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Center(
            child: AspectRatio(
              aspectRatio: controller.value.aspectRatio == 0
                  ? 16 / 9
                  : controller.value.aspectRatio,
              child: VideoPlayer(controller),
            ),
          ),
          ValueListenableBuilder<VideoPlayerValue>(
            valueListenable: controller,
            builder: (context, value, _) {
              if (value.isBuffering) {
                return const Center(
                  child: CircularProgressIndicator(color: Colors.white70),
                );
              }

              return const SizedBox.shrink();
            },
          ),
          AnimatedOpacity(
            opacity: _controlsVisible ? 1 : 0,
            duration: const Duration(milliseconds: 180),
            child: IgnorePointer(
              ignoring: !_controlsVisible,
              child: _buildControls(controller),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildControls(VideoPlayerController controller) {
    return ValueListenableBuilder<VideoPlayerValue>(
      valueListenable: controller,
      builder: (context, value, _) {
        final totalMs = value.duration.inMilliseconds;
        final max = totalMs <= 0 ? 1.0 : totalMs.toDouble();
        final position =
            (_dragValue ?? value.position.inMilliseconds.toDouble())
                .clamp(0.0, max)
                .toDouble();
        final atEnd =
            totalMs > 0 && value.position >= value.duration && !value.isPlaying;

        return Stack(
          fit: StackFit.expand,
          children: [
            const Positioned(
              left: 0,
              right: 0,
              top: 0,
              height: 120,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Color(0xAA000000), Color(0x00000000)],
                  ),
                ),
              ),
            ),
            const Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              height: 150,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.bottomCenter,
                    end: Alignment.topCenter,
                    colors: [Color(0xCC000000), Color(0x00000000)],
                  ),
                ),
              ),
            ),
            SafeArea(
              child: Align(
                alignment: Alignment.topLeft,
                child: Row(
                  children: [
                    IconButton(
                      tooltip: 'Close',
                      onPressed: () => Navigator.maybePop(context),
                      icon: const Icon(Icons.close_rounded),
                      color: Colors.white,
                    ),
                    if (widget.title != null)
                      Expanded(
                        child: Text(
                          widget.title!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            Center(
              child: Material(
                color: Colors.black45,
                shape: const CircleBorder(),
                child: InkWell(
                  customBorder: const CircleBorder(),
                  onTap: _togglePlay,
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Icon(
                      atEnd
                          ? Icons.replay_rounded
                          : value.isPlaying
                          ? Icons.pause_rounded
                          : Icons.play_arrow_rounded,
                      color: Colors.white,
                      size: 44,
                    ),
                  ),
                ),
              ),
            ),
            SafeArea(
              child: Align(
                alignment: Alignment.bottomCenter,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 0, 8, 10),
                  child: Row(
                    children: [
                      Text(
                        _format(Duration(milliseconds: position.round())),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                        ),
                      ),
                      Expanded(
                        child: SliderTheme(
                          data: SliderTheme.of(context).copyWith(
                            trackHeight: 3,
                            activeTrackColor: AppColors.mint,
                            inactiveTrackColor: Colors.white24,
                            thumbColor: AppColors.mint,
                            overlayShape: const RoundSliderOverlayShape(
                              overlayRadius: 14,
                            ),
                            thumbShape: const RoundSliderThumbShape(
                              enabledThumbRadius: 6,
                            ),
                          ),
                          child: Slider(
                            value: position,
                            max: max,
                            onChangeStart: (_) => _hideTimer?.cancel(),
                            onChanged: (next) =>
                                setState(() => _dragValue = next),
                            onChangeEnd: (next) async {
                              await controller.seekTo(
                                Duration(milliseconds: next.round()),
                              );
                              if (mounted) setState(() => _dragValue = null);
                              if (controller.value.isPlaying) _scheduleHide();
                            },
                          ),
                        ),
                      ),
                      Text(
                        _format(value.duration),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                        ),
                      ),
                      IconButton(
                        tooltip: _muted ? 'Unmute' : 'Mute',
                        onPressed: _toggleMute,
                        icon: Icon(
                          _muted
                              ? Icons.volume_off_rounded
                              : Icons.volume_up_rounded,
                        ),
                        color: Colors.white,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;

    Widget body;

    if (_error != null) {
      body = Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.error_outline_rounded,
              color: Colors.white70,
              size: 46,
            ),
            const SizedBox(height: 12),
            const Text(
              'Could not load this video',
              style: TextStyle(color: Colors.white70),
            ),
            const SizedBox(height: 14),
            OutlinedButton(
              onPressed: () => Navigator.maybePop(context),
              child: const Text('Close'),
            ),
          ],
        ),
      );
    } else if (controller == null) {
      body = const Center(
        child: CircularProgressIndicator(color: Colors.white70),
      );
    } else {
      body = _buildBody(controller);
    }

    return Scaffold(backgroundColor: Colors.black, body: body);
  }
}
