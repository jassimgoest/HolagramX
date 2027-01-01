import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../posts/data/repositories/post_repository.dart';
import '../../../../shared/services/media_cache.dart';
import '../../../posts/data/repositories/post_media_urls.dart';
import 'follow_requests_page.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  final _client = Supabase.instance.client;
  final _repository = PostRepository();
  bool isLoading = true;
  bool isPrivate = false;
  bool isSavingPrivacy = false;
  int pendingRequestsCount = 0;

  @override
  void initState() {
    super.initState();
    _loadSettings();
  }

  Future<void> _loadSettings() async {
    try {
      final userId = _client.auth.currentUser?.id;
      if (userId == null) return;
      final results = await Future.wait<dynamic>([
        _client.from('profiles').select('is_private').eq('id', userId).single(),
        _repository.getIncomingFollowRequests(),
      ]);
      if (!mounted) return;
      setState(() {
        isPrivate = results[0]['is_private'] as bool? ?? false;
        pendingRequestsCount = (results[1] as List).length;
      });
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Could not load settings: $e')));
      }
    } finally {
      if (mounted) setState(() => isLoading = false);
    }
  }

  Future<void> _setPrivate(bool value) async {
    if (isSavingPrivacy) return;
    final userId = _client.auth.currentUser?.id;
    if (userId == null) return;
    final previous = isPrivate;
    setState(() {
      isPrivate = value;
      isSavingPrivacy = true;
    });
    try {
      await _client
          .from('profiles')
          .update({'is_private': value})
          .eq('id', userId);
    } catch (e) {
      if (!mounted) return;
      setState(() => isPrivate = previous);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not update account privacy: $e')),
      );
    } finally {
      if (mounted) setState(() => isSavingPrivacy = false);
    }
  }

  Future<void> _openRequests() async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const FollowRequestsPage()),
    );
    if (mounted) {
      final requests = await _repository.getIncomingFollowRequests();
      if (mounted) setState(() => pendingRequestsCount = requests.length);
    }
  }

  
  Future<void> logout() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: const Text(
          'Log Out?',
          style: TextStyle(color: AppColors.ivory),
        ),
        content: const Text(
          'Are you sure you want to log out of HolagramX?',
          style: TextStyle(color: AppColors.muted),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text(
              'Cancel',
              style: TextStyle(color: AppColors.muted),
            ),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text(
              'Log Out',
              style: TextStyle(color: Colors.redAccent),
            ),
          ),
        ],
      ),
    );

    if (confirm != true || !mounted) return;

    setState(() => isLoading = true);

    try {
      // Clear locally cached private media before switching accounts.
      try {
        await MediaCache.clear();
      } catch (_) {}
      PostMediaUrls.clear();

      // Sign out first. The root auth stream switches its home to LoginPage.
      await _client.auth.signOut();

      if (!mounted) return;

      // SettingsPage was pushed above the root auth screen. Remove that
      // route so the newly displayed LoginPage becomes visible immediately.
      Navigator.of(context).popUntil((route) => route.isFirst);
    } catch (e) {
      if (!mounted) return;

      setState(() => isLoading = false);

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Logout failed: $e')),
      );
    }
  }

  Widget _sectionTitle(String title) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 25, 20, 10),
    child: Text(
      title,
      style: const TextStyle(
        color: AppColors.muted,
        fontWeight: FontWeight.bold,
        letterSpacing: 1.5,
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.backgroundDeep,
      appBar: AppBar(
        title: const Text('Settings'),
        backgroundColor: AppColors.backgroundDeep,
      ),
      body: isLoading
          ? const Center(
              child: CircularProgressIndicator(color: AppColors.mint),
            )
          : ListView(
              children: [
                _sectionTitle('PRIVACY'),
                SwitchListTile.adaptive(
                  value: isPrivate,
                  onChanged: isSavingPrivacy ? null : _setPrivate,
                  activeThumbColor: AppColors.mint,
                  secondary: const Icon(
                    Icons.lock_outline,
                    color: AppColors.mint,
                  ),
                  title: const Text(
                    'Private Account',
                    style: TextStyle(
                      color: AppColors.ivory,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  subtitle: const Text(
                    'Approve follow requests before people can see your posts.',
                    style: TextStyle(color: AppColors.muted),
                  ),
                ),
                ListTile(
                  leading: const Icon(
                    Icons.person_add_alt_1_outlined,
                    color: AppColors.mint,
                  ),
                  title: const Text(
                    'Follow Requests',
                    style: TextStyle(
                      color: AppColors.ivory,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  subtitle: const Text(
                    'Review people who want to follow you.',
                    style: TextStyle(color: AppColors.muted),
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (pendingRequestsCount > 0)
                        CircleAvatar(
                          radius: 12,
                          backgroundColor: AppColors.mint,
                          child: Text(
                            '$pendingRequestsCount',
                            style: const TextStyle(
                              color: AppColors.background,
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      const SizedBox(width: 8),
                      const Icon(Icons.chevron_right, color: AppColors.muted),
                    ],
                  ),
                  onTap: _openRequests,
                ),
                _sectionTitle('GENERAL'),
                ListTile(
                  leading: const Icon(
                    Icons.logout_rounded,
                    color: AppColors.mint,
                  ),
                  title: const Text(
                    'Log Out',
                    style: TextStyle(
                      color: AppColors.ivory,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  subtitle: const Text(
                    'Sign out of your HolagramX account',
                    style: TextStyle(color: AppColors.muted),
                  ),
                  trailing: const Icon(
                    Icons.chevron_right,
                    color: AppColors.muted,
                  ),
                  onTap: logout,
                ),
              ],
            ),
    );
  }
}
