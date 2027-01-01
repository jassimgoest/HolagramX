import 'package:flutter/material.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../shared/services/media_cache.dart';
import '../../data/services/call_coordinator.dart';
import '../../domain/call_models.dart';

class IncomingCallOverlay extends StatelessWidget {
  const IncomingCallOverlay({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<CallInvitation?>(
      valueListenable: CallCoordinator.pendingIncoming,
      builder: (context, invitation, _) {
        if (invitation == null) return const SizedBox.shrink();
        return Material(
          color: Colors.black.withValues(alpha: .82),
          child: SafeArea(
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(28, 36, 28, 30),
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0xFF203C2D), Color(0xFF101512), Color(0xFF080B09)],
                ),
              ),
              child: Column(
                children: [
                  const SizedBox(height: 30),
                  const Text(
                    'HOLOGRAMX',
                    style: TextStyle(
                      color: AppColors.mint,
                      fontSize: 12,
                      letterSpacing: 4,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const Spacer(),
                  Container(
                    padding: const EdgeInsets.all(9),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(color: AppColors.mint.withValues(alpha: .45), width: 1.5),
                      boxShadow: [
                        BoxShadow(
                          color: AppColors.mint.withValues(alpha: .13),
                          blurRadius: 50,
                          spreadRadius: 12,
                        ),
                      ],
                    ),
                    child: CircleAvatar(
                      radius: 66,
                      backgroundColor: AppColors.surfaceLight,
                      backgroundImage: invitation.callerAvatarUrl == null
                          ? null
                          : MediaCache.imageProvider(invitation.callerAvatarUrl!, scope: 'avatar'),
                      child: invitation.callerAvatarUrl == null
                          ? Text(
                              invitation.callerName.isEmpty
                                  ? '?'
                                  : invitation.callerName[0].toUpperCase(),
                              style: const TextStyle(
                                color: AppColors.mint,
                                fontSize: 48,
                                fontWeight: FontWeight.bold,
                              ),
                            )
                          : null,
                    ),
                  ),
                  const SizedBox(height: 28),
                  Text(
                    invitation.callerName,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: AppColors.ivory,
                      fontSize: 26,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    invitation.isVideo ? 'Incoming video call' : 'Incoming voice call',
                    style: const TextStyle(color: AppColors.muted, fontSize: 14),
                  ),
                  const Spacer(),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      _CallAction(
                        color: AppColors.error,
                        icon: Icons.call_end_rounded,
                        label: 'Decline',
                        onTap: CallCoordinator.instance.declinePendingCall,
                      ),
                      _CallAction(
                        color: AppColors.success,
                        icon: invitation.isVideo ? Icons.videocam_rounded : Icons.call_rounded,
                        label: 'Join',
                        onTap: CallCoordinator.instance.acceptPendingCall,
                      ),
                    ],
                  ),
                  const SizedBox(height: 22),
                  const Text(
                    'Private • Secure • Live',
                    style: TextStyle(color: AppColors.textDisabled, fontSize: 11, letterSpacing: 1.1),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _CallAction extends StatelessWidget {
  final Color color;
  final IconData icon;
  final String label;
  final Future<void> Function() onTap;

  const _CallAction({
    required this.color,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Material(
          color: color,
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onTap,
            child: SizedBox(
              width: 72,
              height: 72,
              child: Icon(icon, color: Colors.white, size: 30),
            ),
          ),
        ),
        const SizedBox(height: 10),
        Text(label, style: const TextStyle(color: AppColors.ivory, fontSize: 12)),
      ],
    );
  }
}
