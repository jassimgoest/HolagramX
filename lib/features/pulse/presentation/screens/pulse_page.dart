import 'package:flutter/material.dart';

import '../../../../shared/widgets/app_state_views.dart';
import '../../../chats/presentation/controllers/chat_controller.dart';
import '../../data/repositories/pulse_repository.dart';
import '../controllers/pulse_controller.dart';
import '../widgets/pulse_feed_view.dart';

/// The Pulse tab: an endless vertical feed of short videos.
class PulsePage extends StatefulWidget {
  final PulseController controller;
  final PulseRepository repository;
  final ChatController chatController;

  /// True while this tab is the selected one. Videos only load and play then.
  final bool isActive;

  const PulsePage({
    super.key,
    required this.controller,
    required this.repository,
    required this.chatController,
    required this.isActive,
  });

  @override
  State<PulsePage> createState() => _PulsePageState();
}

class _PulsePageState extends State<PulsePage> {
  @override
  void initState() {
    super.initState();
    if (widget.isActive) widget.controller.ensureLoaded();
  }

  @override
  void didUpdateWidget(covariant PulsePage oldWidget) {
    super.didUpdateWidget(oldWidget);

    if (widget.isActive && !oldWidget.isActive) {
      widget.controller.ensureLoaded();
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final topInset = MediaQuery.paddingOf(context).top;

    return Scaffold(
      backgroundColor: Colors.black,
      body: AnimatedBuilder(
        animation: controller,
        builder: (context, child) {
          if (controller.isLoading && controller.pulses.isEmpty) {
            return const LoadingView(message: 'Loading Pulse…');
          }

          if (controller.errorMessage != null && controller.pulses.isEmpty) {
            return ErrorView(
              message: controller.errorMessage!,
              onRetry: controller.refresh,
            );
          }

          if (controller.pulses.isEmpty) {
            return EmptyView(
              icon: Icons.bolt_rounded,
              title: 'No Pulses yet',
              subtitle: 'Be the first: open Create, choose Pulse and share a short video.',
              action: OutlinedButton.icon(
                onPressed: controller.refresh,
                icon: const Icon(Icons.refresh_rounded),
                label: const Text('Refresh'),
              ),
            );
          }

          return Stack(
            fit: StackFit.expand,
            children: [
              PulseFeedView(
                controller: controller,
                repository: widget.repository,
                chatController: widget.chatController,
                isActive: widget.isActive,
              ),
              Positioned(
                left: 16,
                top: topInset + 10,
                child: const IgnorePointer(
                  child: Text(
                    'Pulse',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 22,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 1,
                      shadows: [Shadow(blurRadius: 12, color: Colors.black54)],
                    ),
                  ),
                ),
              ),
              Positioned(
                right: 6,
                top: topInset + 2,
                child: IconButton(
                  tooltip: 'Refresh',
                  onPressed: controller.isRefreshing
                      ? null
                      : controller.refresh,
                  icon: controller.isRefreshing
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white70,
                          ),
                        )
                      : const Icon(Icons.refresh_rounded),
                  color: Colors.white,
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
