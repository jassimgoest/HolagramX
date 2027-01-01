import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:video_player/video_player.dart';

import '../../../../shared/widgets/app_feedback.dart';
import '../../../chats/presentation/controllers/chat_controller.dart';
import '../../../comments/domain/entities/comment.dart';
import '../../../comments/presentation/widgets/comments_sheet.dart';
import '../../../profile/presentation/screens/user_profile_page.dart';
import '../../data/repositories/pulse_repository.dart';
import '../../domain/entities/pulse.dart';
import '../controllers/pulse_controller.dart';
import 'pulse_sound.dart';
import 'pulse_video_item.dart';

/// One video player and its state. Disposed only after `initialize` has
/// finished, so a fast swipe can never dispose a half-created player.
class _PlayerSlot {
  final VideoPlayerController controller;
  late final Future<void> ready;
  bool discarded = false;
  bool failed = false;

  _PlayerSlot(this.controller);
}

/// Vertical pager of Pulses.
///
/// Performance rules:
/// * at most three players exist at once (previous, current, next);
/// * only the current and the next video are prepared (the next one is
///   buffered so the swipe feels instant);
/// * players are paused when the tab is hidden, the app is in the background,
///   or another screen is on top.
class PulseFeedView extends StatefulWidget {
  final PulseController controller;
  final PulseRepository repository;
  final ChatController chatController;
  final bool isActive;
  final int initialIndex;
  final VoidCallback? onBack;

  const PulseFeedView({
    super.key,
    required this.controller,
    required this.repository,
    required this.chatController,
    required this.isActive,
    this.initialIndex = 0,
    this.onBack,
  });

  @override
  State<PulseFeedView> createState() => _PulseFeedViewState();
}

class _PulseFeedViewState extends State<PulseFeedView>
    with WidgetsBindingObserver {
  late final PageController _pageController = PageController(
    initialPage: widget.initialIndex,
  );

  final Map<String, _PlayerSlot> _slots = {};
  final Set<String> _preparing = {};
  final Set<String> _failedIds = {};
  Set<String> _wantedIds = {};

  late int _index = widget.initialIndex;
  bool _appResumed = true;
  bool _coveredByRoute = false;
  bool _userPaused = false;
  bool _disposed = false;

  PulseController get _controller => widget.controller;

  String? get _currentId {
    final pulses = _controller.pulses;
    if (_index < 0 || _index >= pulses.length) return null;
    return pulses[_index].id;
  }

  @override
  void initState() {
    super.initState();

    WidgetsBinding.instance.addObserver(this);
    _controller.addListener(_onControllerChanged);
    PulseSound.muted.addListener(_applyVolume);

    if (_controller.pulses.isNotEmpty) {
      _index = _index.clamp(0, _controller.pulses.length - 1).toInt();
      WidgetsBinding.instance.addPostFrameCallback((_) => _syncWindow());
    }
  }

  @override
  void didUpdateWidget(covariant PulseFeedView oldWidget) {
    super.didUpdateWidget(oldWidget);

    if (oldWidget.isActive != widget.isActive) {
      if (widget.isActive) {
        _syncWindow();
      } else {
        _applyPlayback();
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;

    WidgetsBinding.instance.removeObserver(this);
    _controller.removeListener(_onControllerChanged);
    PulseSound.muted.removeListener(_applyVolume);
    _pageController.dispose();

    for (final id in _slots.keys.toList()) {
      _discard(id);
    }

    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appResumed = state == AppLifecycleState.resumed;
    _applyPlayback();
  }

  // ---------------------------------------------------------------------------
  // Player pool
  // ---------------------------------------------------------------------------

  void _onControllerChanged() {
    if (_disposed || !mounted) return;

    final count = _controller.pulses.length;

    if (count == 0) {
      _index = 0;
    } else if (_index >= count) {
      _index = count - 1;
    }

    _syncWindow();
    setState(() {});
  }

  void _syncWindow() {
    if (_disposed || !widget.isActive) {
      _applyPlayback();
      return;
    }

    final pulses = _controller.pulses;
    final keep = <String>{};

    for (var i = _index - 1; i <= _index + 1; i++) {
      if (i >= 0 && i < pulses.length) keep.add(pulses[i].id);
    }

    _wantedIds = keep;

    for (final id in _slots.keys.toList()) {
      if (!keep.contains(id)) _discard(id);
    }

    // Prepare only the visible video. The next video is not downloaded or
    // initialized until the user swipes to it.
    if (_index >= 0 && _index < pulses.length) {
      _prepare(pulses[_index]);
    }

    _applyPlayback();
  }

  void _prepare(Pulse pulse) {
    final id = pulse.id;

    if (_slots.containsKey(id) || _preparing.contains(id)) return;
    if (_failedIds.contains(id)) return;

    _preparing.add(id);

    widget.repository
        .signedUrl(pulse.videoPath)
        .then((url) {
          _preparing.remove(id);

          if (_disposed || !mounted || !_wantedIds.contains(id)) return;

          final controller = VideoPlayerController.networkUrl(Uri.parse(url));
          final slot = _PlayerSlot(controller);
          _slots[id] = slot;

          slot.ready = controller
              .initialize()
              .then((_) async {
                await controller.setLooping(true);
                await controller.setVolume(PulseSound.muted.value ? 0 : 1);

                if (!slot.discarded && !_disposed && mounted) _applyPlayback();
              })
              .catchError((Object error) {
                slot.failed = true;
                debugPrint('Pulse video failed to load: $error');
                if (!slot.discarded && !_disposed && mounted) setState(() {});
              });

          setState(() {});
        })
        .catchError((Object error) {
          _preparing.remove(id);
          _failedIds.add(id);
          if (!_disposed && mounted) setState(() {});
        });
  }

  void _discard(String id) {
    final slot = _slots.remove(id);
    if (slot == null) return;

    slot.discarded = true;
    slot.ready.whenComplete(slot.controller.dispose);
  }

  void _retry(Pulse pulse) {
    _failedIds.remove(pulse.id);
    _discard(pulse.id);
    _syncWindow();
    setState(() {});
  }

  bool get _shouldPlay =>
      widget.isActive && _appResumed && !_coveredByRoute && !_userPaused;

  void _applyPlayback() {
    if (_disposed) return;

    final currentId = _currentId;

    for (final entry in _slots.entries) {
      final slot = entry.value;
      final controller = slot.controller;

      if (slot.failed || !controller.value.isInitialized) continue;

      if (entry.key == currentId && _shouldPlay) {
        if (!controller.value.isPlaying) controller.play();
      } else if (controller.value.isPlaying) {
        controller.pause();
      }
    }
  }

  void _applyVolume() {
    final volume = PulseSound.muted.value ? 0.0 : 1.0;

    for (final slot in _slots.values) {
      if (!slot.failed && slot.controller.value.isInitialized) {
        slot.controller.setVolume(volume);
      }
    }
  }

  void _onPageChanged(int newIndex) {
    final previousId = _currentId;
    final previousSlot = previousId == null ? null : _slots[previousId];

    // Leave the old video at its start so coming back replays it.
    if (previousSlot != null && previousSlot.controller.value.isInitialized) {
      previousSlot.controller.pause();
      previousSlot.controller.seekTo(Duration.zero);
    }

    _index = newIndex;
    _userPaused = false;

    _syncWindow();

    if (newIndex >= _controller.pulses.length - 3) _controller.loadMore();

    setState(() {});
  }

  void _togglePause() {
    setState(() => _userPaused = !_userPaused);
    _applyPlayback();
  }

  // ---------------------------------------------------------------------------
  // Actions
  // ---------------------------------------------------------------------------

  Future<void> _like(Pulse pulse, {bool onlyIfNotLiked = false}) async {
    if (onlyIfNotLiked && pulse.isLiked) return;

    try {
      await _controller.toggleLike(pulse);
    } catch (e) {
      if (mounted) showAppSnackBar(context, 'Like failed: $e', isError: true);
    }
  }

  Future<void> _delete(Pulse pulse) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete this Pulse?'),
        content: const Text('The video will be permanently deleted.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text(
              'Delete',
              style: TextStyle(color: Colors.redAccent),
            ),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    try {
      await _controller.deletePulse(pulse);
      if (mounted) showAppSnackBar(context, 'Pulse deleted.');
    } catch (e) {
      if (mounted) {
        showAppSnackBar(context, 'Delete failed: $e', isError: true);
      }
    }
  }

  Future<void> _openComments(Pulse pulse) async {
    // Keep the video quiet while the comments are open.
    _coveredByRoute = true;
    _applyPlayback();

    await showCommentsSheet(
      context,
      kind: CommentKind.pulse,
      targetId: pulse.id,
      ownerId: pulse.userId,
      onCountChanged: (delta) =>
          _controller.adjustCommentsCount(pulse.id, delta),
    );

    if (_disposed || !mounted) return;

    _coveredByRoute = false;
    _applyPlayback();
  }

  Future<void> _openProfile(Pulse pulse) async {
    final me = Supabase.instance.client.auth.currentUser?.id;
    if (pulse.userId == me) return;

    // Stop playing while another screen covers this one.
    _coveredByRoute = true;
    _applyPlayback();

    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => UserProfilePage(
          userId: pulse.userId,
          chatController: widget.chatController,
        ),
      ),
    );

    if (_disposed || !mounted) return;

    _coveredByRoute = false;
    _applyPlayback();
  }

  // ---------------------------------------------------------------------------
  // Build
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final pulses = _controller.pulses;
    final me = Supabase.instance.client.auth.currentUser?.id;
    final topInset = MediaQuery.paddingOf(context).top;

    return ColoredBox(
      color: Colors.black,
      child: Stack(
        fit: StackFit.expand,
        children: [
          PageView.builder(
            controller: _pageController,
            scrollDirection: Axis.vertical,
            itemCount: pulses.length,
            onPageChanged: _onPageChanged,
            itemBuilder: (context, index) {
              final pulse = pulses[index];
              final slot = _slots[pulse.id];
              final isCurrent = index == _index;

              return RepaintBoundary(
                child: PulseVideoItem(
                  key: ValueKey(pulse.id),
                  pulse: pulse,
                  repository: widget.repository,
                  videoController: slot != null && !slot.failed
                      ? slot.controller
                      : null,
                  hasFailed:
                      (slot?.failed ?? false) || _failedIds.contains(pulse.id),
                  isUserPaused: isCurrent && _userPaused,
                  isMine: pulse.userId == me,
                  onTogglePause: _togglePause,
                  onLike: () => _like(pulse),
                  onComments: () => _openComments(pulse),
                  onDoubleTapLike: () => _like(pulse, onlyIfNotLiked: true),
                  onOpenProfile: () => _openProfile(pulse),
                  onDelete: () => _delete(pulse),
                  onRetry: () => _retry(pulse),
                ),
              );
            },
          ),
          if (widget.onBack != null)
            Positioned(
              left: 6,
              top: topInset + 4,
              child: Material(
                color: Colors.black38,
                shape: const CircleBorder(),
                child: IconButton(
                  tooltip: 'Back',
                  onPressed: widget.onBack,
                  icon: const Icon(Icons.arrow_back_rounded),
                  color: Colors.white,
                ),
              ),
            ),
          if (_controller.isLoadingMore)
            const Positioned(
              left: 0,
              right: 0,
              bottom: 8,
              child: Center(
                child: SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white54,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
