import 'package:flutter/material.dart';

import '../../../chats/presentation/controllers/chat_controller.dart';
import '../../data/repositories/pulse_repository.dart';
import '../controllers/pulse_controller.dart';
import '../widgets/pulse_feed_view.dart';

/// Full-screen player for a profile's Pulses, starting at [initialIndex].
class PulseViewerPage extends StatefulWidget {
  final PulseController controller;
  final PulseRepository repository;
  final ChatController chatController;
  final int initialIndex;

  const PulseViewerPage({
    super.key,
    required this.controller,
    required this.repository,
    required this.chatController,
    required this.initialIndex,
  });

  @override
  State<PulseViewerPage> createState() => _PulseViewerPageState();
}

class _PulseViewerPageState extends State<PulseViewerPage> {
  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_closeWhenEmpty);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_closeWhenEmpty);
    super.dispose();
  }

  /// After the last Pulse is deleted there is nothing left to show.
  void _closeWhenEmpty() {
    if (!mounted || widget.controller.pulses.isNotEmpty) return;
    if (widget.controller.isLoading || widget.controller.isRefreshing) return;

    Navigator.maybePop(context);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: PulseFeedView(
        controller: widget.controller,
        repository: widget.repository,
        chatController: widget.chatController,
        isActive: true,
        initialIndex: widget.initialIndex,
        onBack: () => Navigator.pop(context),
      ),
    );
  }
}
