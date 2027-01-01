import 'package:flutter/material.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../shared/utils/image_sizing.dart';
import '../../../../shared/services/media_cache.dart';
import '../../../../shared/widgets/app_state_views.dart';
import '../../../chats/presentation/controllers/chat_controller.dart';
import '../../data/repositories/pulse_repository.dart';
import '../../domain/entities/pulse.dart';
import '../controllers/pulse_controller.dart';
import '../screens/pulse_viewer_page.dart';
import 'pulse_video_item.dart' show pulseDurationLabel;

/// The Pulses of one profile as a 3-column grid.
///
/// With [sliver] false it is a normal scrolling widget (own profile tab); with
/// [sliver] true it must be placed inside a CustomScrollView.
class PulseProfileSection extends StatefulWidget {
  final String userId;
  final ChatController chatController;
  final bool sliver;

  const PulseProfileSection({
    super.key,
    required this.userId,
    required this.chatController,
    this.sliver = false,
  });

  @override
  State<PulseProfileSection> createState() => _PulseProfileSectionState();
}

class _PulseProfileSectionState extends State<PulseProfileSection> {
  static const SliverGridDelegate _gridDelegate =
      SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        crossAxisSpacing: 3,
        mainAxisSpacing: 3,
        childAspectRatio: 0.62,
      );

  final PulseRepository _repository = PulseRepository();

  late final PulseController _controller = PulseController(
    _repository,
    userId: widget.userId,
  );

  @override
  void initState() {
    super.initState();
    _controller.ensureLoaded();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Widget _message(Widget child) {
    if (!widget.sliver) return child;

    return SliverToBoxAdapter(child: SizedBox(height: 260, child: child));
  }

  void _open(int index) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => PulseViewerPage(
          controller: _controller,
          repository: _repository,
          chatController: widget.chatController,
          initialIndex: index,
        ),
      ),
    );
  }

  Widget _tile(BuildContext context, int index) {
    final pulses = _controller.pulses;

    // Ask for the next page a few tiles before the end of the grid.
    if (index >= pulses.length - 3) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _controller.loadMore();
      });
    }

    return _PulseTile(
      key: ValueKey(pulses[index].id),
      pulse: pulses[index],
      repository: _repository,
      onTap: () => _open(index),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        final pulses = _controller.pulses;

        if (_controller.isLoading && pulses.isEmpty) {
          return _message(const LoadingView());
        }

        if (_controller.errorMessage != null && pulses.isEmpty) {
          return _message(
            ErrorView(
              message: _controller.errorMessage!,
              onRetry: _controller.refresh,
            ),
          );
        }

        if (pulses.isEmpty) {
          return _message(
            const EmptyView(
              icon: Icons.bolt_rounded,
              title: 'No Pulses yet',
              subtitle: 'Short videos will appear here.',
            ),
          );
        }

        if (widget.sliver) {
          return SliverPadding(
            padding: const EdgeInsets.all(3),
            sliver: SliverGrid(
              gridDelegate: _gridDelegate,
              delegate: SliverChildBuilderDelegate(
                _tile,
                childCount: pulses.length,
              ),
            ),
          );
        }

        return GridView.builder(
          padding: const EdgeInsets.all(3),
          gridDelegate: _gridDelegate,
          itemCount: pulses.length,
          itemBuilder: _tile,
        );
      },
    );
  }
}

class _PulseTile extends StatelessWidget {
  final Pulse pulse;
  final PulseRepository repository;
  final VoidCallback onTap;

  const _PulseTile({
    super.key,
    required this.pulse,
    required this.repository,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final path = pulse.thumbnailPath;
    final duration = pulseDurationLabel(pulse.durationMs);

    return GestureDetector(
      onTap: onTap,
      child: Stack(
        fit: StackFit.expand,
        children: [
          const ColoredBox(color: AppColors.surfaceLight),
          if (path != null)
            FutureBuilder<String>(
              future: repository.signedUrl(path),
              builder: (context, snapshot) {
                final url = snapshot.data;
                if (url == null || url.isEmpty) return const SizedBox.shrink();

                return Image(
                  image: MediaCache.imageProvider(
                    url,
                    scope: 'pulse-poster',
                    cacheWidth: imageCacheWidth(context, gridCellWidth(context)),
                  ),
                  fit: BoxFit.cover,
                  filterQuality: FilterQuality.medium,
                  errorBuilder: (context, error, stackTrace) =>
                      const SizedBox.shrink(),
                );
              },
            )
          else
            const Center(
              child: Icon(
                Icons.play_circle_outline,
                color: AppColors.mint,
                size: 34,
              ),
            ),
          const Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height: 44,
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.bottomCenter,
                    end: Alignment.topCenter,
                    colors: [Color(0xAA000000), Color(0x00000000)],
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            left: 6,
            bottom: 5,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.play_arrow_rounded,
                  color: Colors.white,
                  size: 17,
                ),
                if (duration.isNotEmpty) ...[
                  const SizedBox(width: 2),
                  Text(
                    duration,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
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
