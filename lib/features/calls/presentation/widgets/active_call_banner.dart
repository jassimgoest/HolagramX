import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../../core/theme/app_colors.dart';
import '../../data/services/call_coordinator.dart';

/// A compact, draggable call pill. It snaps to the left or right edge so it
/// stays clear of tab headers and group/chat controls while browsing the app.
class ActiveCallBanner extends StatefulWidget {
  const ActiveCallBanner({super.key});

  @override
  State<ActiveCallBanner> createState() => _ActiveCallBannerState();
}

class _ActiveCallBannerState extends State<ActiveCallBanner> {
  Offset? _position;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ActiveCallInfo?>(
      valueListenable: CallCoordinator.activeCall,
      builder: (context, call, _) {
        if (call == null || !call.minimized) return const SizedBox.shrink();

        return LayoutBuilder(
          builder: (context, constraints) {
            const pillHeight = 58.0;
            const margin = 12.0;
            final pillWidth = math.min(252.0, constraints.maxWidth - 24.0).toDouble();
            final maxLeft = math.max(
              margin,
              constraints.maxWidth - pillWidth - margin,
            ).toDouble();
            final safe = MediaQuery.of(context).padding;
            final maxTop = math.max(
              safe.top + 8.0,
              constraints.maxHeight - pillHeight - safe.bottom - 12.0,
            ).toDouble();
            final initialTop = (constraints.maxHeight * .43)
                .clamp(safe.top + 8.0, maxTop)
                .toDouble();
            final current = _position ?? Offset(maxLeft, initialTop);
            final left = current.dx.clamp(margin, maxLeft).toDouble();
            final top = current.dy.clamp(safe.top + 8.0, maxTop).toDouble();

            return Stack(
              clipBehavior: Clip.none,
              children: [
                AnimatedPositioned(
                  duration: const Duration(milliseconds: 160),
                  curve: Curves.easeOut,
                  left: left,
                  top: top,
                  width: pillWidth,
                  height: pillHeight,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onPanUpdate: (details) {
                      final next = _position ?? Offset(left, top);
                      setState(() {
                        _position = Offset(
                          (next.dx + details.delta.dx)
                              .clamp(margin, maxLeft)
                              .toDouble(),
                          (next.dy + details.delta.dy)
                              .clamp(safe.top + 8.0, maxTop)
                              .toDouble(),
                        );
                      });
                    },
                    onPanEnd: (_) {
                      final next = _position ?? Offset(left, top);
                      setState(() {
                        // Snap to the nearest side and retain the chosen height.
                        _position = Offset(
                          next.dx + pillWidth / 2 < constraints.maxWidth / 2
                              ? margin
                              : maxLeft,
                          next.dy.clamp(safe.top + 8.0, maxTop).toDouble(),
                        );
                      });
                    },
                    child: Material(
                      color: AppColors.surface,
                      elevation: 10,
                      borderRadius: BorderRadius.circular(18),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(18),
                        onTap: CallCoordinator.instance.restoreActiveCall,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(18),
                            border: Border.all(
                              color: AppColors.mint.withValues(alpha: .42),
                            ),
                          ),
                          child: Row(
                            children: [
                              const Icon(
                                Icons.drag_indicator_rounded,
                                color: AppColors.muted,
                                size: 19,
                              ),
                              const SizedBox(width: 3),
                              const Icon(
                                Icons.call_rounded,
                                color: AppColors.mint,
                                size: 19,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      call.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: AppColors.ivory,
                                        fontWeight: FontWeight.w700,
                                        fontSize: 12,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      call.callType == 'video'
                                          ? 'مكالمة فيديو مستمرة · اضغط للرجوع'
                                          : 'مكالمة صوتية مستمرة · اضغط للرجوع',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: AppColors.muted,
                                        fontSize: 10,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 4),
                              const Icon(
                                Icons.keyboard_arrow_up_rounded,
                                color: AppColors.mint,
                                size: 20,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }
}
