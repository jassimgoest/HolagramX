import 'dart:io';
import 'package:flutter/material.dart';
import '../../core/services/app_update_service.dart';

class AppUpdateGate extends StatefulWidget {
  const AppUpdateGate({super.key, required this.child});
  final Widget child;
  @override
  State<AppUpdateGate> createState() => _AppUpdateGateState();
}
class _AppUpdateGateState extends State<AppUpdateGate> {
  bool _checked = false, _dialogShown = false;
  final _service = const AppUpdateService();
  @override
  void initState() { super.initState(); WidgetsBinding.instance.addPostFrameCallback((_) => _check()); }
  Future<void> _check() async {
    if (_checked || !mounted) return;
    _checked = true;
    final update = await _service.checkForUpdate();
    if (!mounted || update == null || _dialogShown) return;
    _dialogShown = true; await _showUpdateDialog(update);
  }
  Future<void> _showUpdateDialog(AppUpdateInfo update) async {
    var downloading = false, progress = 0.0;
    String? error; File? downloadedFile;
    await showDialog<void>(
      context: context, barrierDismissible: !update.forceUpdate,
      builder: (dialogContext) => StatefulBuilder(builder: (context, setDialogState) {
        Future<void> startDownload() async {
          setDialogState(() { downloading = true; error = null; progress = 0; });
          try {
            downloadedFile = await _service.downloadApk(update, onProgress: (v) {
              if (dialogContext.mounted) setDialogState(() => progress = v);
            });
            if (dialogContext.mounted) Navigator.of(dialogContext).pop();
          } catch (e) {
            if (!dialogContext.mounted) return;
            setDialogState(() { downloading = false; error = e.toString().replaceFirst('Exception: ', ''); });
          }
        }
        return PopScope(
          canPop: !update.forceUpdate && !downloading,
          child: AlertDialog(
            title: const Text('يتوفر تحديث جديد'),
            content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('الإصدار ${update.version} (${update.buildNumber})'),
              if (update.releaseNotes.trim().isNotEmpty) ...[
                const SizedBox(height: 12), const Text('ما الجديد؟', style: TextStyle(fontWeight: FontWeight.bold)),
                const SizedBox(height: 4), Text(update.releaseNotes),
              ],
              if (downloading) ...[
                const SizedBox(height: 18), LinearProgressIndicator(value: progress),
                const SizedBox(height: 8), Text('${(progress * 100).toStringAsFixed(0)}%'),
              ],
              if (error != null) ...[const SizedBox(height: 12), Text(error!, style: const TextStyle(color: Colors.red))],
            ]),
            actions: [
              if (!update.forceUpdate && !downloading)
                TextButton(onPressed: () => Navigator.of(dialogContext).pop(), child: const Text('لاحقاً')),
              FilledButton(onPressed: downloading ? null : startDownload, child: Text(downloading ? 'جارٍ التنزيل...' : 'تنزيل التحديث')),
            ],
          ),
        );
      }),
    );
    if (downloadedFile != null && mounted) {
      try { await _service.installApk(downloadedFile!); }
      catch (e) {
        if (!mounted) return;
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text('تعذر بدء التثبيت: $e')));
      }
    }
  }
  @override
  Widget build(BuildContext context) => widget.child;
}
