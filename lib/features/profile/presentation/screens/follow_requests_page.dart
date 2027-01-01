import 'package:flutter/material.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../shared/services/media_cache.dart';
import '../../../posts/data/repositories/post_repository.dart';

class FollowRequestsPage extends StatefulWidget {
  const FollowRequestsPage({super.key});

  @override
  State<FollowRequestsPage> createState() => _FollowRequestsPageState();
}

class _FollowRequestsPageState extends State<FollowRequestsPage> {
  final _repository = PostRepository();
  List<Map<String, dynamic>> _requests = [];
  bool _loading = true;
  final Set<String> _busyIds = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final requests = await _repository.getIncomingFollowRequests();
      if (!mounted) return;
      setState(() => _requests = requests);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not load follow requests: $e')),
      );
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _respond(String id, bool accept) async {
    if (_busyIds.contains(id)) return;
    setState(() => _busyIds.add(id));
    try {
      await _repository.respondToFollowRequest(requestId: id, accept: accept);
      if (!mounted) return;
      setState(() => _requests.removeWhere((request) => request['id'] == id));
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(accept ? 'Follow request accepted.' : 'Follow request declined.')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not update request: $e')),
      );
    } finally {
      if (mounted) setState(() => _busyIds.remove(id));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.backgroundDeep,
      appBar: AppBar(
        title: const Text('Follow Requests'),
        backgroundColor: AppColors.backgroundDeep,
        foregroundColor: AppColors.ivory,
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator(color: AppColors.mint))
          : _requests.isEmpty
              ? const Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.person_add_alt_1_outlined, color: AppColors.muted, size: 48),
                      SizedBox(height: 12),
                      Text('No pending requests', style: TextStyle(color: AppColors.ivory)),
                    ],
                  ),
                )
              : RefreshIndicator(
                  color: AppColors.mint,
                  onRefresh: _load,
                  child: ListView.separated(
                    padding: const EdgeInsets.all(16),
                    itemCount: _requests.length,
                    separatorBuilder: (_, _) => const Divider(color: AppColors.border),
                    itemBuilder: (context, index) {
                      final request = _requests[index];
                      final profile = Map<String, dynamic>.from(request['requester'] as Map? ?? {});
                      final id = request['id'].toString();
                      final username = (profile['username'] ?? '').toString();
                      final name = (profile['full_name'] ?? '').toString();
                      final avatar = (profile['avatar_url'] ?? '').toString();
                      final busy = _busyIds.contains(id);
                      return ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: CircleAvatar(
                          backgroundColor: AppColors.surface,
                          backgroundImage: avatar.isNotEmpty ? MediaCache.imageProvider(avatar, scope: 'avatar') : null,
                          child: avatar.isEmpty ? const Icon(Icons.person, color: AppColors.mint) : null,
                        ),
                        title: Text(name.isNotEmpty ? name : (username.isNotEmpty ? username : 'HolagramX user'),
                            style: const TextStyle(color: AppColors.ivory, fontWeight: FontWeight.w600)),
                        subtitle: Text(username.isNotEmpty ? '@$username' : 'Wants to follow you',
                            style: const TextStyle(color: AppColors.muted)),
                        trailing: busy
                            ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.mint))
                            : Wrap(
                                spacing: 4,
                                children: [
                                  IconButton(
                                    tooltip: 'Accept',
                                    onPressed: () => _respond(id, true),
                                    icon: const Icon(Icons.check_circle, color: AppColors.mint),
                                  ),
                                  IconButton(
                                    tooltip: 'Decline',
                                    onPressed: () => _respond(id, false),
                                    icon: const Icon(Icons.cancel_outlined, color: Colors.redAccent),
                                  ),
                                ],
                              ),
                      );
                    },
                  ),
                ),
    );
  }
}
