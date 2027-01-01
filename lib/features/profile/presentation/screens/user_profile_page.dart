import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../chats/presentation/controllers/chat_controller.dart';
import '../../../chats/presentation/screens/chat_page.dart';
import '../../../posts/domain/entities/post.dart';
import '../../../../shared/utils/image_sizing.dart';
import '../../../../shared/services/media_cache.dart';
import '../../../posts/data/repositories/post_repository.dart';
import '../../../posts/presentation/widgets/post_image.dart';
import '../../data/repositories/follow_list_repository.dart';
import '../../../pulse/presentation/widgets/pulse_profile_section.dart';
import 'follow_list_page.dart';

class UserProfilePage extends StatefulWidget {
  final String userId;
  final ChatController chatController;

  const UserProfilePage({
    super.key,
    required this.userId,
    required this.chatController,
  });

  @override
  State<UserProfilePage> createState() => _UserProfilePageState();
}

class _UserProfilePageState extends State<UserProfilePage> {
  final client = Supabase.instance.client;
  final postRepository = PostRepository();

  Map<String, dynamic>? profile;
  List<Post> posts = [];

  int followersCount = 0;
  int followingCount = 0;

  bool isFollowing = false;
  bool hasPendingRequest = false;
  bool isPrivateAccount = false;
  bool canViewPosts = true;
  bool isLoading = true;
  bool isFollowLoading = false;
  bool isMessageLoading = false;
  bool isLoadingMorePosts = false;
  bool hasMorePosts = true;

  static const int _profilePageSize = 20;
  final ScrollController _profileScrollController = ScrollController();
  bool _showPulse = false;
  DateTime? _loadMoreRetryAfter;

  String? errorMessage;

  String get currentUserId => client.auth.currentUser!.id;

  bool get isMe => currentUserId == widget.userId;

  @override
  void initState() {
    super.initState();
    _profileScrollController.addListener(_handleProfileScroll);
    loadProfile();
  }

  @override
  void dispose() {
    _profileScrollController.removeListener(_handleProfileScroll);
    _profileScrollController.dispose();
    super.dispose();
  }

  void _handleProfileScroll() {
    if (!_profileScrollController.hasClients ||
        isLoadingMorePosts ||
        !hasMorePosts ||
        !canViewPosts) {
      return;
    }

    // After a failed request wait a few seconds instead of retrying (and
    // showing an error) on every scroll event.
    final retryAfter = _loadMoreRetryAfter;
    if (retryAfter != null && DateTime.now().isBefore(retryAfter)) return;

    final position = _profileScrollController.position;
    if (position.maxScrollExtent - position.pixels < 600) {
      _loadMorePosts();
    }
  }

  Future<void> _loadMorePosts() async {
    if (isLoadingMorePosts || !hasMorePosts || posts.isEmpty || !canViewPosts) {
      return;
    }

    setState(() => isLoadingMorePosts = true);
    final cursor = posts.last;

    try {
      final nextPage = await postRepository.fetchPosts(
        userId: widget.userId,
        beforeCreatedAt: cursor.createdAt,
        beforeId: cursor.id,
        limit: _profilePageSize,
      );

      if (!mounted) return;

      final knownIds = posts.map((post) => post.id).toSet();
      final uniquePosts = nextPage
          .where((post) => knownIds.add(post.id))
          .toList(growable: false);

      setState(() {
        posts = [...posts, ...uniquePosts];
        hasMorePosts = nextPage.length == _profilePageSize;
      });
      _loadMoreRetryAfter = null;
    } catch (e) {
      _loadMoreRetryAfter = DateTime.now().add(const Duration(seconds: 5));
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Could not load more posts: $e')));
    } finally {
      if (mounted) setState(() => isLoadingMorePosts = false);
    }
  }

  Future<void> loadProfile() async {
    setState(() {
      isLoading = true;
      errorMessage = null;
    });

    try {
      // Load public profile details and access state first. Do not request
      // private media until the server confirms that this viewer may see it.
      final results = await Future.wait<dynamic>([
        client
            .from('profiles')
            .select('id, full_name, username, bio, avatar_url, is_private')
            .eq('id', widget.userId)
            .single(),
        client.rpc(
          'get_profile_stats',
          params: {'p_profile_id': widget.userId},
        ),
        client.rpc(
          'can_view_profile_content',
          params: {'p_profile_id': widget.userId},
        ),
        postRepository.hasPendingFollowRequest(widget.userId),
        // Requested at the same time: the server's row level security only
        // returns posts this viewer is allowed to see, so there is no need to
        // wait for the privacy answers first.
        postRepository.fetchPosts(
          userId: widget.userId,
          limit: _profilePageSize,
        ),
      ]);

      final profileData = Map<String, dynamic>.from(results[0] as Map);
      final statsRows = results[1] as List;
      final stats = statsRows.isEmpty
          ? <String, dynamic>{}
          : Map<String, dynamic>.from(statsRows.first as Map);
      final privateAccount = profileData['is_private'] as bool? ?? false;
      final canViewPrivatePosts = results[2] as bool? ?? false;
      final pendingRequest = results[3] as bool? ?? false;
      final mayViewPosts = !privateAccount || canViewPrivatePosts;

      final userPosts = mayViewPosts ? results[4] as List<Post> : <Post>[];

      final followingState = stats['is_following'] as bool? ?? false;
      final nextFollowersCount =
          (stats['followers_count'] as num?)?.toInt() ?? 0;
      final nextFollowingCount =
          (stats['following_count'] as num?)?.toInt() ?? 0;

      if (!mounted) return;

      setState(() {
        profile = profileData;
        followersCount = nextFollowersCount;
        followingCount = nextFollowingCount;
        posts = userPosts;
        hasMorePosts = userPosts.length == _profilePageSize;
        isLoadingMorePosts = false;
        isFollowing = followingState;
        hasPendingRequest = pendingRequest;
        isPrivateAccount = privateAccount;
        canViewPosts = !privateAccount || canViewPrivatePosts;
        isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;

      setState(() {
        errorMessage = e.toString();
        isLoading = false;
      });
    }
  }

  void _openFollowList(FollowListKind kind) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => FollowListPage(
          profileId: widget.userId,
          title: displayName,
          initialKind: kind,
          chatController: widget.chatController,
          followersCount: followersCount,
          followingCount: followingCount,
        ),
      ),
    );
  }

  Future<void> toggleFollow() async {
    if (isFollowLoading || isMe) return;

    final wasFollowing = isFollowing;
    setState(() => isFollowLoading = true);

    try {
      if (wasFollowing) {
        await postRepository.unfollow(widget.userId);
        if (!mounted) return;
        setState(() {
          isFollowing = false;
          followersCount = (followersCount - 1).clamp(0, 1 << 30).toInt();
          canViewPosts = !isPrivateAccount;
          posts = isPrivateAccount ? [] : posts;
        });
      } else if (hasPendingRequest && isPrivateAccount) {
        await client
            .from('follow_requests')
            .delete()
            .eq('requester_id', currentUserId)
            .eq('target_user_id', widget.userId)
            .eq('status', 'pending');
        if (!mounted) return;
        setState(() => hasPendingRequest = false);
      } else {
        final result = await postRepository.requestFollow(widget.userId);
        if (!mounted) return;
        if (result == 'following') {
          setState(() {
            isFollowing = true;
            followersCount += 1;
            canViewPosts = true;
          });
          await loadProfile();
        } else {
          setState(() => hasPendingRequest = true);
        }
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not update follow status: $e')),
      );
    } finally {
      if (mounted) setState(() => isFollowLoading = false);
    }
  }

  Future<void> openChat() async {
    if (isMessageLoading) return;

    setState(() {
      isMessageLoading = true;
    });

    try {
      final contact = await widget.chatController.startConversation(
        widget.userId,
      );

      final conversationId = contact.conversationId;

      if (conversationId == null || conversationId.isEmpty) {
        throw Exception('Could not open this conversation.');
      }

      await widget.chatController.openConversation(conversationId);

      if (!mounted) return;

      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (context) =>
              ChatPage(contact: contact, controller: widget.chatController),
        ),
      );
    } catch (e) {
      if (!mounted) return;

      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Could not open chat: $e')));
    } finally {
      if (mounted) {
        setState(() {
          isMessageLoading = false;
        });
      }
    }
  }

  String get displayName {
    final fullName = (profile?['full_name'] as String?)?.trim() ?? '';

    final username = profile?['username'] as String? ?? '';

    if (fullName.isNotEmpty) return fullName;
    if (username.isNotEmpty) return username;

    return 'HolagramX User';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.background,
        foregroundColor: AppColors.ivory,
        title: const Text(
          'PROFILE',
          style: TextStyle(
            color: AppColors.mint,
            fontWeight: FontWeight.bold,
            letterSpacing: 2,
          ),
        ),
      ),
      body: _buildBody(),
    );
  }

  Widget _buildBody() {
    if (isLoading) {
      return const Center(
        child: CircularProgressIndicator(color: AppColors.mint),
      );
    }

    if (errorMessage != null || profile == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.person_off_outlined,
                color: AppColors.muted,
                size: 48,
              ),
              const SizedBox(height: 12),
              Text(
                errorMessage ?? 'Profile not found.',
                textAlign: TextAlign.center,
                style: const TextStyle(color: AppColors.ivory),
              ),
              const SizedBox(height: 16),
              ElevatedButton(
                onPressed: loadProfile,
                child: const Text('Try again'),
              ),
            ],
          ),
        ),
      );
    }

    final username = profile!['username'] as String? ?? '';
    final bio = profile!['bio'] as String? ?? '';
    final avatarUrl = profile!['avatar_url'] as String?;

    return RefreshIndicator(
      color: AppColors.mint,
      onRefresh: loadProfile,
      child: CustomScrollView(
        controller: _profileScrollController,
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 24, 20, 20),
              child: Column(
                children: [
                  CircleAvatar(
                    radius: 48,
                    backgroundColor: AppColors.surfaceLight,
                    backgroundImage: avatarUrl != null && avatarUrl.isNotEmpty
                        ? MediaCache.imageProvider(avatarUrl, scope: 'avatar')
                        : null,
                    child: avatarUrl == null || avatarUrl.isEmpty
                        ? const Icon(
                            Icons.person,
                            color: AppColors.mint,
                            size: 42,
                          )
                        : null,
                  ),
                  const SizedBox(height: 14),
                  Text(
                    displayName,
                    style: const TextStyle(
                      color: AppColors.ivory,
                      fontSize: 21,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  if (username.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      '@$username',
                      style: const TextStyle(color: AppColors.muted),
                    ),
                  ],
                  if (bio.trim().isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Text(
                      bio,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: AppColors.ivory,
                        height: 1.5,
                      ),
                    ),
                  ],
                  const SizedBox(height: 22),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      _StatItem(label: 'Posts', count: posts.length),
                      _StatItem(
                        label: 'Followers',
                        count: followersCount,
                        onTap: () => _openFollowList(FollowListKind.followers),
                      ),
                      _StatItem(
                        label: 'Following',
                        count: followingCount,
                        onTap: () => _openFollowList(FollowListKind.following),
                      ),
                    ],
                  ),
                  if (!isMe) ...[
                    const SizedBox(height: 22),
                    Row(
                      children: [
                        Expanded(
                          child: ElevatedButton(
                            onPressed: isMessageLoading ? null : openChat,
                            style: ElevatedButton.styleFrom(
                              backgroundColor: AppColors.mint,
                              foregroundColor: AppColors.background,
                              padding: const EdgeInsets.symmetric(vertical: 13),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                            child: isMessageLoading
                                ? const SizedBox(
                                    height: 18,
                                    width: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Text(
                                    'Message',
                                    style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: OutlinedButton(
                            onPressed: isFollowLoading ? null : toggleFollow,
                            style: OutlinedButton.styleFrom(
                              foregroundColor: AppColors.mint,
                              side: const BorderSide(color: AppColors.mint),
                              padding: const EdgeInsets.symmetric(vertical: 13),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                            child: Text(
                              isFollowing
                                  ? 'Following'
                                  : hasPendingRequest
                                  ? 'Requested'
                                  : 'Follow',
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 26),
                  const Divider(color: AppColors.border),
                  const Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      'POSTS',
                      style: TextStyle(
                        color: AppColors.mint,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 1.5,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (canViewPosts)
            SliverToBoxAdapter(
              child: _ContentSwitch(
                showPulse: _showPulse,
                onChanged: (value) => setState(() => _showPulse = value),
              ),
            ),
          if (isPrivateAccount && !canViewPosts)
            SliverFillRemaining(
              hasScrollBody: false,
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(28),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.lock_outline_rounded,
                        color: AppColors.mint,
                        size: 48,
                      ),
                      const SizedBox(height: 14),
                      const Text(
                        'This account is private',
                        style: TextStyle(
                          color: AppColors.ivory,
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        hasPendingRequest
                            ? 'Your follow request is waiting for approval.'
                            : 'Send a follow request to see this account’s posts.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: AppColors.muted),
                      ),
                    ],
                  ),
                ),
              ),
            )
          else if (_showPulse)
            PulseProfileSection(
              key: ValueKey('pulse-${widget.userId}'),
              userId: widget.userId,
              chatController: widget.chatController,
              sliver: true,
            )
          else if (posts.isEmpty)
            const SliverFillRemaining(
              hasScrollBody: false,
              child: Center(
                child: Text(
                  'No posts yet.',
                  style: TextStyle(color: AppColors.muted),
                ),
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.all(3),
              sliver: SliverGrid(
                delegate: SliverChildBuilderDelegate((context, index) {
                  final post = posts[index];

                  return GestureDetector(
                    onTap: () => _showPost(post),
                    child: Container(
                      color: AppColors.surface,
                      child:
                          post.mediaType == 'image' && post.mediaPath.isNotEmpty
                          ? PostImage(
                              mediaPath: post.mediaPath,
                              fit: BoxFit.cover,
                              cacheWidth: imageCacheWidth(
                                context,
                                gridCellWidth(context),
                              ),
                            )
                          : const Center(
                              child: Icon(
                                Icons.play_circle_outline,
                                color: AppColors.mint,
                                size: 42,
                              ),
                            ),
                    ),
                  );
                }, childCount: posts.length),
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 3,
                  crossAxisSpacing: 3,
                  mainAxisSpacing: 3,
                ),
              ),
            ),
          if (canViewPosts &&
              !_showPulse &&
              posts.isNotEmpty &&
              (hasMorePosts || isLoadingMorePosts))
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 20),
                child: Center(
                  child: isLoadingMorePosts
                      ? const CircularProgressIndicator(color: AppColors.mint)
                      : const SizedBox.shrink(),
                ),
              ),
            ),
        ],
      ),
    );
  }

  void _showPost(Post post) {
    showDialog(
      context: context,
      builder: (dialogContext) => Dialog(
        backgroundColor: AppColors.surface,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (post.mediaType == 'image' && post.mediaPath.isNotEmpty)
              PostImage(
                mediaPath: post.mediaPath,
                width: double.infinity,
                height: 340,
                fit: BoxFit.contain,
                cacheWidth: imageCacheWidth(
                  context,
                  MediaQuery.sizeOf(context).width,
                ),
                filterQuality: FilterQuality.high,
              )
            else
              const Padding(
                padding: EdgeInsets.all(30),
                child: Icon(
                  Icons.play_circle_outline,
                  color: AppColors.mint,
                  size: 60,
                ),
              ),
            if (post.caption.isNotEmpty)
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  post.caption,
                  style: const TextStyle(color: AppColors.ivory),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _StatItem extends StatelessWidget {
  final String label;
  final int count;
  final VoidCallback? onTap;

  const _StatItem({required this.label, required this.count, this.onTap});

  @override
  Widget build(BuildContext context) {
    final content = Column(
      children: [
        Text(
          '$count',
          style: const TextStyle(
            color: AppColors.ivory,
            fontSize: 19,
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 4),
        Text(label, style: const TextStyle(color: AppColors.muted)),
      ],
    );

    if (onTap == null) return content;

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        child: content,
      ),
    );
  }
}

/// Switch between a profile's photo posts and its Pulses.
class _ContentSwitch extends StatelessWidget {
  final bool showPulse;
  final ValueChanged<bool> onChanged;

  const _ContentSwitch({required this.showPulse, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: _SwitchItem(
            icon: Icons.grid_on_outlined,
            selected: !showPulse,
            onTap: () => onChanged(false),
          ),
        ),
        Expanded(
          child: _SwitchItem(
            icon: Icons.bolt_rounded,
            selected: showPulse,
            onTap: () => onChanged(true),
          ),
        ),
      ],
    );
  }
}

class _SwitchItem extends StatelessWidget {
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  const _SwitchItem({
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Icon(
              icon,
              color: selected ? AppColors.mint : AppColors.muted,
            ),
          ),
          AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            height: 2,
            color: selected ? AppColors.mint : AppColors.borderSoft,
          ),
        ],
      ),
    );
  }
}
