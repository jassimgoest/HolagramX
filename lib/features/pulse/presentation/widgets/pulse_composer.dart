import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:video_player/video_player.dart';
import 'package:video_thumbnail/video_thumbnail.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../shared/widgets/app_feedback.dart';
import '../../data/repositories/pulse_repository.dart';
import '../controllers/pulse_controller.dart';
import 'pulse_video_item.dart' show pulseDurationLabel;

/// "Create a Pulse": pick or record a video, preview it, add a caption, post.
class PulseComposer extends StatefulWidget {
  final PulseController controller;

  /// False while the Create tab is hidden, so the preview stops playing.
  final bool isActive;

  const PulseComposer({
    super.key,
    required this.controller,
    required this.isActive,
  });

  @override
  State<PulseComposer> createState() => _PulseComposerState();
}

class _PulseComposerState extends State<PulseComposer> {
  final ImagePicker _picker = ImagePicker();
  final TextEditingController _captionController = TextEditingController();

  File? _video;
  File? _thumbnail;
  VideoPlayerController? _preview;
  int? _durationMs;
  int? _width;
  int? _height;

  bool _isPreparing = false;
  bool _isPublishing = false;

  @override
  void didUpdateWidget(covariant PulseComposer oldWidget) {
    super.didUpdateWidget(oldWidget);

    final preview = _preview;
    if (preview == null || oldWidget.isActive == widget.isActive) return;

    if (widget.isActive) {
      if (!_isPublishing) preview.play();
    } else {
      preview.pause();
    }
  }

  @override
  void dispose() {
    _captionController.dispose();
    _preview?.dispose();
    super.dispose();
  }

  void _message(String text, {bool isError = false}) {
    showAppSnackBar(context, text, isError: isError);
  }

  Future<void> _pick(ImageSource source) async {
    if (_isPreparing || _isPublishing) return;

    try {
      final picked = await _picker.pickVideo(
        source: source,
        maxDuration: PulseRepository.maxDuration,
      );

      if (picked == null || !mounted) return;

      setState(() => _isPreparing = true);
      await _loadVideo(File(picked.path));
    } catch (e) {
      if (mounted) _message('Could not open the video: $e', isError: true);
    } finally {
      if (mounted) setState(() => _isPreparing = false);
    }
  }

  Future<void> _loadVideo(File file) async {
    if (await file.length() > PulseRepository.maxVideoBytes) {
      if (mounted) {
        _message(
          'This video is larger than 60 MB. Choose a shorter one.',
          isError: true,
        );
      }
      return;
    }

    final preview = VideoPlayerController.file(file);

    try {
      await preview.initialize();
    } catch (_) {
      await preview.dispose();
      if (mounted) {
        _message('This video format is not supported.', isError: true);
      }
      return;
    }

    final duration = preview.value.duration;

    if (duration > PulseRepository.maxDuration + const Duration(seconds: 1)) {
      await preview.dispose();
      if (mounted) {
        _message('A Pulse can be up to 90 seconds long.', isError: true);
      }
      return;
    }

    await preview.setLooping(true);

    final thumbnail = await _makeThumbnail(file);

    if (!mounted) {
      await preview.dispose();
      return;
    }

    final previous = _preview;

    setState(() {
      _video = file;
      _thumbnail = thumbnail;
      _preview = preview;
      _durationMs = duration.inMilliseconds;
      _width = preview.value.size.width.round();
      _height = preview.value.size.height.round();
    });

    previous?.dispose();

    if (widget.isActive) preview.play();
  }

  Future<File?> _makeThumbnail(File video) async {
    try {
      final path = await VideoThumbnail.thumbnailFile(
        video: video.path,
        imageFormat: ImageFormat.JPEG,
        maxWidth: 480,
        quality: 68,
        timeMs: 300,
      );

      return path == null ? null : File(path);
    } catch (e) {
      debugPrint('Could not create the Pulse poster: $e');
      return null;
    }
  }

  void _removeVideo() {
    if (_isPublishing) return;

    final preview = _preview;

    setState(() {
      _video = null;
      _thumbnail = null;
      _preview = null;
      _durationMs = null;
      _width = null;
      _height = null;
    });

    preview?.dispose();
  }

  void _togglePreview() {
    final preview = _preview;
    if (preview == null || _isPublishing) return;

    setState(() {
      preview.value.isPlaying ? preview.pause() : preview.play();
    });
  }

  Future<void> _publish() async {
    final video = _video;

    if (video == null) {
      _message('Choose a video first.', isError: true);
      return;
    }

    if (_isPublishing) return;

    FocusScope.of(context).unfocus();
    _preview?.pause();

    setState(() => _isPublishing = true);

    try {
      await widget.controller.publish(
        video: video,
        caption: _captionController.text.trim(),
        thumbnail: _thumbnail,
        durationMs: _durationMs,
        width: _width,
        height: _height,
      );

      if (!mounted) return;

      final preview = _preview;

      setState(() {
        _video = null;
        _thumbnail = null;
        _preview = null;
        _durationMs = null;
        _width = null;
        _height = null;
        _isPublishing = false;
        _captionController.clear();
      });

      preview?.dispose();
      _message('Your Pulse is live!');
    } catch (e) {
      if (!mounted) return;

      setState(() => _isPublishing = false);
      if (widget.isActive) _preview?.play();
      _message('Failed to publish: $e', isError: true);
    }
  }

  Widget _buildPicker() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 34),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: AppColors.mintMuted),
      ),
      child: Column(
        children: [
          Container(
            width: 72,
            height: 72,
            decoration: const BoxDecoration(
              color: AppColors.surfaceLight,
              shape: BoxShape.circle,
            ),
            child: _isPreparing
                ? const Padding(
                    padding: EdgeInsets.all(22),
                    child: CircularProgressIndicator(strokeWidth: 3),
                  )
                : const Icon(
                    Icons.bolt_rounded,
                    color: AppColors.mint,
                    size: 38,
                  ),
          ),
          const SizedBox(height: 16),
          Text(
            _isPreparing ? 'Preparing your video…' : 'Add a video',
            style: const TextStyle(
              color: AppColors.ivory,
              fontSize: 17,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            'Up to 90 seconds and 60 MB',
            style: TextStyle(color: AppColors.muted, fontSize: 13),
          ),
          const SizedBox(height: 22),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              OutlinedButton.icon(
                onPressed: _isPreparing
                    ? null
                    : () => _pick(ImageSource.gallery),
                icon: const Icon(Icons.video_library_outlined),
                label: const Text('Gallery'),
              ),
              const SizedBox(width: 12),
              OutlinedButton.icon(
                onPressed: _isPreparing
                    ? null
                    : () => _pick(ImageSource.camera),
                icon: const Icon(Icons.videocam_outlined),
                label: const Text('Record'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildPreview(VideoPlayerController preview) {
    final aspect = preview.value.aspectRatio.clamp(0.5, 1.8).toDouble();

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 440),
        child: AspectRatio(
          aspectRatio: aspect,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(22),
            child: Stack(
              fit: StackFit.expand,
              children: [
                const ColoredBox(color: Colors.black),
                GestureDetector(
                  onTap: _togglePreview,
                  child: VideoPlayer(preview),
                ),
                Positioned(
                  left: 10,
                  bottom: 10,
                  child: IgnorePointer(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.overlay,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        pulseDurationLabel(_durationMs),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ),
                Positioned(
                  top: 8,
                  right: 8,
                  child: Material(
                    color: AppColors.overlay,
                    shape: const CircleBorder(),
                    child: IconButton(
                      tooltip: 'Remove video',
                      onPressed: _isPublishing ? null : _removeVideo,
                      icon: const Icon(Icons.close_rounded),
                      color: Colors.white,
                    ),
                  ),
                ),
                if (_isPublishing)
                  const ColoredBox(
                    color: Colors.black54,
                    child: Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          CircularProgressIndicator(color: AppColors.mint),
                          SizedBox(height: 14),
                          Text(
                            'Uploading your Pulse…\nKeep the app open.',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: Colors.white),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final preview = _preview;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Share a Pulse',
          style: TextStyle(
            color: AppColors.ivory,
            fontSize: 23,
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 8),
        const Text(
          'Short videos that everyone can swipe through.',
          style: TextStyle(color: AppColors.muted),
        ),
        const SizedBox(height: 22),
        AnimatedSize(
          duration: const Duration(milliseconds: 240),
          curve: Curves.easeOut,
          alignment: Alignment.topCenter,
          child: preview == null ? _buildPicker() : _buildPreview(preview),
        ),
        if (preview != null && !_isPublishing) ...[
          const SizedBox(height: 10),
          Center(
            child: TextButton.icon(
              onPressed: _isPreparing ? null : () => _pick(ImageSource.gallery),
              icon: const Icon(Icons.swap_horiz_rounded),
              label: const Text('Choose another video'),
            ),
          ),
        ],
        const SizedBox(height: 22),
        const Text(
          'Caption',
          style: TextStyle(
            color: AppColors.ivory,
            fontWeight: FontWeight.bold,
            fontSize: 16,
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _captionController,
          enabled: !_isPublishing,
          maxLines: 3,
          maxLength: 500,
          textCapitalization: TextCapitalization.sentences,
          style: const TextStyle(color: AppColors.ivory),
          cursorColor: AppColors.mint,
          decoration: const InputDecoration(hintText: 'Describe your Pulse…'),
        ),
        const SizedBox(height: 18),
        SizedBox(
          width: double.infinity,
          height: 54,
          child: FilledButton.icon(
            onPressed: _isPublishing || _isPreparing ? null : _publish,
            icon: _isPublishing
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.5,
                      color: AppColors.backgroundDeep,
                    ),
                  )
                : const Icon(Icons.bolt_rounded),
            label: Text(_isPublishing ? 'Uploading…' : 'Publish Pulse'),
          ),
        ),
      ],
    );
  }
}
