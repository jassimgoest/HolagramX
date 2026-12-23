import 'package:flutter/material.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../shared/widgets/app_avatar.dart';
import '../../../../shared/widgets/app_feedback.dart';
import '../../../../shared/widgets/app_state_views.dart';
import '../../../chats/presentation/controllers/chat_controller.dart';
import '../../../posts/data/repositories/post_repository.dart';
import '../../data/repositories/follow_list_repository.dart';
import '../../domain/entities/follow_list_user.dart';
import 'user_profile_page.dart';

/// Followers and following of one profile, in two tabs.
class FollowListPage extends StatefulWidget {
  final String profileId;
  final String title;
  final FollowListKind initialKind;
  final ChatController chatController;
  final int followersCount;
  final int followingCount;

  const FollowListPage({
    super.key,
    required this.profileId,
    required this.title,
    required this.initialKind,
    required this.chatController,
    this.followersCount = 0,
    this.followingCount = 0,
  });

  @override
  State<FollowListPage> createState() => _FollowListPageState();
}

class _FollowListPageState extends State<FollowListPage>
    with SingleTickerProviderStateMixin {
  final FollowListRepository _repository = FollowListRepository();

  late final TabController _tabController = TabController(
    length: 2,
    vsync: this,
    initialIndex: widget.initialKind == FollowListKind.followers ? 0 : 1,
  );

  late Future<bool> _canView = _repository.canViewList(widget.profileId);

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  void _retry() {
    setState(() {
      _canView = _repository.canViewList(widget.profileId);
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title),
        bottom: TabBar(
          controller: _tabController,
          indicatorColor: AppColors.mint,
          labelColor: AppColors.mint,
          unselectedLabelColor: AppColors.muted,
          dividerColor: AppColors.borderSoft,
          labelStyle: const TextStyle(fontWeight: FontWeight.w700),
          tabs: [
            Tab(text: 'Followers  ${widget.followersCount}'),
            Tab(text: 'Following  ${widget.followingCount}'),
          ],
        ),
      ),
      body: FutureBuilder<bool>(
        future: _canView,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const LoadingView();
          }

          if (snapshot.hasError) {
            return ErrorView(
              message: snapshot.error.toString(),
              onRetry: _retry,
            );
          }

          if (snapshot.data != true) {
            return const EmptyView(
              icon: Icons.lock_outline_rounded,
              title: 'This account is private',
              subtitle: 'Follow this account to see who follows it.',
            );
          }

          return TabBarView(
            controller: _tabController,
            children: [
              _FollowListTab(
                profileId: widget.profileId,
                kind: FollowListKind.followers,
                chatController: widget.chatController,
              ),
              _FollowListTab(
                profileId: widget.profileId,
                kind: FollowListKind.following,
                chatController: widget.chatController,
              ),
            ],
          );
        },
      ),
    );
  }
}

class _FollowListTab extends StatefulWidget {
  final String profileId;
  final FollowListKind kind;
  final ChatController chatController;

  const _FollowListTab({
    required this.profileId,
    required this.kind,
    required this.chatController,
  });

  @override
  State<_FollowListTab> createState() => _FollowListTabState();
}

class _FollowListTabState extends State<_FollowListTab>
    with AutomaticKeepAliveClientMixin {
  static const int _pageSize = 30;

  final FollowListRepository _repository = FollowListRepository();
  final PostRepository _postRepository = PostRepository();
  final ScrollController _scrollController = ScrollController();
  final Set<String> _busyUserIds = {};

  List<FollowListUser> _users = [];
  bool _isLoading = true;
  bool _isLoadingMore = false;
  bool _hasMore = true;
  String? _error;
  DateTime? _loadMoreRetryAfter;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    _load();
  }

  @override
  void dispose() {
    _scrollController
      ..removeListener(_onScroll)
      ..dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;

    final position = _scrollController.position;
    if (position.maxScrollExtent - position.pixels < 500) _loadMore();
  }

  /// Loads the first page. Existing rows stay visible while refreshing.
  Future<void> _load() async {
    setState(() {
      _isLoading = _users.isEmpty;
      _error = null;
      _loadMoreRetryAfter = null;
    });

    try {
      final page = await _repository.fetchPage(
        profileId: widget.profileId,
        kind: widget.kind,
        limit: _pageSize,
      );

      if (!mounted) return;

      setState(() {
        _users = page;
        _hasMore = page.length == _pageSize;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;

      setState(() {
        _isLoading = false;
        if (_users.isEmpty) _error = e.toString();
      });

      if (_users.isNotEmpty) {
        showAppSnackBar(context, 'Could not refresh: $e', isError: true);
      }
    }
  }

  Future<void> _loadMore() async {
    if (_isLoading || _isLoadingMore || !_hasMore || _users.isEmpty) return;

    final retryAfter = _loadMoreRetryAfter;
    if (retryAfter != null && DateTime.now().isBefore(retryAfter)) return;

    setState(() => _isLoadingMore = true);

    try {
      final page = await _repository.fetchPage(
        profileId: widget.profileId,
        kind: widget.kind,
        offset: _users.length,
        limit: _pageSize,
      );

      if (!mounted) return;

      final knownIds = _users.map((user) => user.id).toSet();

      setState(() {
        _users = [..._users, ...page.where((user) => knownIds.add(user.id))];
        _hasMore = page.length == _pageSize;
        _loadMoreRetryAfter = null;
      });
    } catch (e) {
      // Pause before retrying so a bad connection is not flooded.
      _loadMoreRetryAfter = DateTime.now().add(const Duration(seconds: 5));
      debugPrint('Could not load more people: $e');
    } finally {
      if (mounted) setState(() => _isLoadingMore = false);
    }
  }

  void _replaceUser(FollowListUser updated) {
    final index = _users.indexWhere((user) => user.id == updated.id);
    if (index == -1) return;

    setState(() {
      _users = [..._users]..[index] = updated;
    });
  }

  Future<void> _toggleFollow(FollowListUser user) async {
    if (_busyUserIds.contains(user.id)) return;

    setState(() => _busyUserIds.add(user.id));

    try {
      if (user.isFollowing) {
        await _postRepository.unfollow(user.id);
        _replaceUserIfMounted(
          user.copyWith(isFollowing: false, isRequested: false),
        );
      } else if (user.isRequested) {
        await _postRepository.cancelFollowRequest(user.id);
        _replaceUserIfMounted(user.copyWith(isRequested: false));
      } else {
        final result = await _postRepository.requestFollow(user.id);
        _replaceUserIfMounted(
          user.copyWith(
            isFollowing: result == 'following',
            isRequested: result == 'requested',
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        showAppSnackBar(context, 'Follow failed: $e', isError: true);
      }
    } finally {
      if (mounted) setState(() => _busyUserIds.remove(user.id));
    }
  }

  void _replaceUserIfMounted(FollowListUser updated) {
    if (mounted) _replaceUser(updated);
  }

  void _openProfile(FollowListUser user) {
    if (user.isMe) return;

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => UserProfilePage(
          userId: user.id,
          chatController: widget.chatController,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);

    if (_isLoading) return const LoadingView();

    if (_error != null) {
      return ErrorView(message: _error!, onRetry: _load);
    }

    if (_users.isEmpty) {
      final isFollowers = widget.kind == FollowListKind.followers;

      return RefreshIndicator(
        color: AppColors.mint,
        onRefresh: _load,
        child: LayoutBuilder(
          builder: (context, constraints) => SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            child: SizedBox(
              height: constraints.maxHeight,
              child: EmptyView(
                icon: Icons.people_outline_rounded,
                title: isFollowers
                    ? 'No followers yet'
                    : 'Not following anyone',
                subtitle: isFollowers
                    ? 'When people follow this account, they will appear here.'
                    : 'Accounts this person follows will appear here.',
              ),
            ),
          ),
        ),
      );
    }

    return RefreshIndicator(
      color: AppColors.mint,
      onRefresh: _load,
      child: ListView.builder(
        controller: _scrollController,
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.only(top: 6, bottom: 24),
        itemCount: _users.length + (_isLoadingMore ? 1 : 0),
        itemBuilder: (context, index) {
          if (index >= _users.length) {
            return const Padding(
              padding: EdgeInsets.symmetric(vertical: 20),
              child: Center(
                child: SizedBox(
                  width: 24,
                  height: 24,
                  child: CircularProgressIndicator(
                    strokeWidth: 2.5,
                    color: AppColors.mint,
                  ),
                ),
              ),
            );
          }

          final user = _users[index];

          return _PersonTile(
            key: ValueKey(user.id),
            user: user,
            isBusy: _busyUserIds.contains(user.id),
            onTap: () => _openProfile(user),
            onToggleFollow: () => _toggleFollow(user),
          );
        },
      ),
    );
  }
}

class _PersonTile extends StatelessWidget {
  final FollowListUser user;
  final bool isBusy;
  final VoidCallback onTap;
  final VoidCallback onToggleFollow;

  const _PersonTile({
    super.key,
    required this.user,
    required this.isBusy,
    required this.onTap,
    required this.onToggleFollow,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
        child: Row(
          children: [
            AppAvatar(
              imageUrl: user.avatarUrl,
              name: user.displayName,
              radius: 25,
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    user.displayName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: AppColors.ivory,
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if (user.username.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      '@${user.username}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: AppColors.muted,
                        fontSize: 13,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (!user.isMe) ...[
              const SizedBox(width: 10),
              _FollowButton(
                user: user,
                isBusy: isBusy,
                onPressed: onToggleFollow,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _FollowButton extends StatelessWidget {
  final FollowListUser user;
  final bool isBusy;
  final VoidCallback onPressed;

  const _FollowButton({
    required this.user,
    required this.isBusy,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final label = user.isFollowing
        ? 'Following'
        : user.isRequested
        ? 'Requested'
        : 'Follow';

    final highlighted = !user.isFollowing && !user.isRequested;

    final child = isBusy
        ? const SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : Text(label);

    const size = Size(98, 36);
    const padding = EdgeInsets.symmetric(horizontal: 14);

    if (highlighted) {
      return FilledButton(
        onPressed: isBusy ? null : onPressed,
        style: FilledButton.styleFrom(minimumSize: size, padding: padding),
        child: child,
      );
    }

    return OutlinedButton(
      onPressed: isBusy ? null : onPressed,
      style: OutlinedButton.styleFrom(minimumSize: size, padding: padding),
      child: child,
    );
  }
}
