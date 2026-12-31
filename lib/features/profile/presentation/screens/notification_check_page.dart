import 'package:flutter/material.dart';

import '../../../../core/services/push_notifications.dart';
import '../../../../core/theme/app_colors.dart';

/// Shows, step by step, whether this phone can receive push notifications and
/// lets the user send a test (also with the app closed).
class NotificationCheckPage extends StatefulWidget {
  const NotificationCheckPage({super.key});

  @override
  State<NotificationCheckPage> createState() => _NotificationCheckPageState();
}

class _NotificationCheckPageState extends State<NotificationCheckPage> {
  PushCheckResult? _permission;
  PushCheckResult? _installation;
  PushCheckResult? _saved;
  PushCheckResult? _test;

  bool _isChecking = false;
  bool _isTesting = false;

  @override
  void initState() {
    super.initState();
    _runChecks();
  }

  Future<void> _runChecks() async {
    if (_isChecking) return;

    setState(() {
      _isChecking = true;
      _permission = null;
      _installation = null;
      _saved = null;
    });

    final permission = await PushNotifications.checkPermission();
    if (!mounted) return;
    setState(() => _permission = permission);

    setState(() => _installation = PushNotifications.checkInstallation());

    final saved = await PushNotifications.checkSavedOnServer();
    if (!mounted) return;

    setState(() {
      _saved = saved;
      _isChecking = false;
    });
  }

  Future<void> _sendTest({required int delaySeconds}) async {
    if (_isTesting) return;

    setState(() {
      _isTesting = true;
      _test = null;
    });

    final result = await PushNotifications.sendTest(delaySeconds: delaySeconds);
    if (!mounted) return;

    setState(() {
      _test = result;
      _isTesting = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.backgroundDeep,
      appBar: AppBar(
        title: const Text('Notification check'),
        backgroundColor: AppColors.backgroundDeep,
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(4, 4, 4, 14),
            child: Text(
              'If messages do not alert you when the app is closed, this '
              'shows which step is failing.',
              style: TextStyle(color: AppColors.muted, height: 1.4),
            ),
          ),
          _StatusTile(title: '1. Permission', result: _permission),
          _StatusTile(title: '2. Phone registered', result: _installation),
          _StatusTile(title: '3. Saved on the server', result: _saved),
          _StatusTile(
            title: '4. Test notification',
            result: _test,
            idleText: 'Not tested yet',
            loading: _isTesting,
          ),
          const SizedBox(height: 18),
          FilledButton.icon(
            onPressed: _isTesting ? null : () => _sendTest(delaySeconds: 0),
            icon: const Icon(Icons.notifications_active_outlined),
            label: const Text('Send a test now'),
          ),
          const SizedBox(height: 10),
          OutlinedButton.icon(
            onPressed: _isTesting ? null : () => _sendTest(delaySeconds: 15),
            icon: const Icon(Icons.timer_outlined),
            label: const Text('Test with the app closed (15 s)'),
          ),
          const SizedBox(height: 10),
          TextButton.icon(
            onPressed: _isChecking ? null : _runChecks,
            icon: const Icon(Icons.refresh_rounded),
            label: const Text('Check again'),
          ),
          const SizedBox(height: 14),
          const Text(
            'Closed-app test: press the button, then close the app completely '
            '(swipe it away from recent apps) and wait. If nothing arrives, '
            'the phone is stopping the app: set Battery to "No restrictions" '
            'and allow Autostart for HolagramX (Xiaomi, Oppo, Vivo, Huawei).',
            style: TextStyle(color: AppColors.textSecondary, height: 1.45),
          ),
        ],
      ),
    );
  }
}

class _StatusTile extends StatelessWidget {
  final String title;
  final PushCheckResult? result;
  final String idleText;
  final bool loading;

  const _StatusTile({
    required this.title,
    required this.result,
    this.idleText = 'Checking…',
    this.loading = false,
  });

  @override
  Widget build(BuildContext context) {
    final result = this.result;
    final isWaiting = result == null;

    final Widget leading;

    if (isWaiting && (loading || idleText == 'Checking…')) {
      leading = const SizedBox(
        width: 22,
        height: 22,
        child: CircularProgressIndicator(strokeWidth: 2.4),
      );
    } else if (isWaiting) {
      leading = const Icon(Icons.remove_circle_outline, color: AppColors.muted);
    } else {
      leading = Icon(
        result.ok ? Icons.check_circle_rounded : Icons.error_rounded,
        color: result.ok ? AppColors.mint : AppColors.error,
      );
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.borderSoft),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(padding: const EdgeInsets.only(top: 1), child: leading),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    color: AppColors.ivory,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  result?.message ?? idleText,
                  style: TextStyle(
                    color: result != null && !result.ok
                        ? AppColors.error
                        : AppColors.muted,
                    height: 1.35,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
