import 'package:flutter/material.dart';

import '../../../../core/theme/app_colors.dart';
import '../../data/services/call_coordinator.dart';

/// A small return-to-call surface shown while the full call route remains
/// mounted below the app's navigation route.
class ActiveCallBanner extends StatelessWidget {
  const ActiveCallBanner({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ActiveCallInfo?>(
      valueListenable: CallCoordinator.activeCall,
      builder: (context, call, _) {
        if (call == null || !call.minimized) return const SizedBox.shrink();

        return SafeArea(
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
            child: Material(
              color: AppColors.surface,
              elevation: 8,
              borderRadius: BorderRadius.circular(16),
              child: InkWell(
                borderRadius: BorderRadius.circular(16),
                onTap: CallCoordinator.instance.restoreActiveCall,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: AppColors.mint.withValues(alpha: .35)),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.call_rounded, color: AppColors.mint, size: 20),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              call.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: AppColors.ivory,
                                fontWeight: FontWeight.w700,
                                fontSize: 13,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              call.callType == 'video'
                                  ? 'مكالمة فيديو مستمرة · اضغط للرجوع'
                                  : 'مكالمة صوتية مستمرة · اضغط للرجوع',
                              style: const TextStyle(color: AppColors.muted, fontSize: 11),
                            ),
                          ],
                        ),
                      ),
                      const Icon(Icons.keyboard_arrow_up_rounded, color: AppColors.mint),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
