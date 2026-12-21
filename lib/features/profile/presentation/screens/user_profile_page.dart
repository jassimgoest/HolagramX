
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../chats/presentation/controllers/chat_controller.dart';
import '../../../chats/presentation/screens/chat_page.dart';
import '../../../posts/data/repositories/post_repository.dart';
import '../../../posts/domain/entities/post.dart';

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
  bool isLoading = true;
  bool isFollowLoading = false;
  bool isMessageLoading = false;

  String? errorMessage;

  String get currentUserId => client.auth.currentUser!.id;

  bool get isMe => currentUserId == widget.userId;

  @override
  void initState() {
    super.initState();
    loadProfile();
  }

  Future<void> loadProfile() async {
    setState(() {
      isLoading = true;
      errorMessage = null;
    });

    try {
      final results = await Future.wait<dynamic>([
        (() async {
          return await client
              .from('profiles')
              .select('id, full_name, username, bio, avatar_url')
              .eq('id', widget.userId)
              .single();
        })(),
        (() async {
          return await client
              .from('follows')
              .select('follower_id')
              .eq('following_id', widget.userId);
        })(),
        (() async {
          return await client
              .from('follows')
              .select('following_id')
              .eq('follower_id', widget.userId);
        })(),
        postRepository.fetchPosts(userId: widget.userId),
      ]);

      final profileData =
          Map<String, dynamic>.from(results[0] as Map);

      final followers = results[1] as List;
      final following = results[2] as List;
      final userPosts = results[3] as List<Post>;

      var followingState = false;

      if (!isMe) {
        final followRow = await client
            .from('follows')
            .select('follower_id')
            .eq('follower_id', currentUserId)
            .eq('following_id', widget.userId)
            .maybeSingle();

        followingState = followRow != null;
      }

      if (!mounted) return;

      setState(() {
        profile = profileData;
        followersCount = followers.length;
        followingCount = following.length;
        posts = userPosts;
        isFollowing = followingState;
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

  Future<void> toggleFollow() async {
    if (isFollowLoading || isMe) return;

    final previousState = isFollowing;

    setState(() {
      isFollowLoading = true;
      isFollowing = !previousState;
      followersCount += previousState ? -1 : 1;
    });

    try {
      await postRepository.toggleFollow(
        widget.userId,
        previousState,
      );
    } catch (e) {
      if (!mounted) return;

      setState(() {
        isFollowing = previousState;
        followersCount += previousState ? 1 : -1;
      });

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Follow failed: $e'),
        ),
      );
    } finally {
      if (mounted) {
        setState(() {
          isFollowLoading = false;
        });
      }
    }
  }

  Future<void> openChat() async {
    if (isMessageLoading) return;

    setState(() {
      isMessageLoading = true;
    });

    try {
      final contact =
          await widget.chatController.startConversation(
        widget.userId,
      );

      final conversationId = contact.conversationId;

      if (conversationId == null || conversationId.isEmpty) {
        throw Exception('Could not open this conversation.');
      }

      await widget.chatController.openConversation(
        conversationId,
      );

      if (!mounted) return;

      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (context) => ChatPage(
            contact: contact,
            controller: widget.chatController,
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Could not open chat: $e'),
        ),
      );
    } finally {
      if (mounted) {
        setState(() {
          isMessageLoading = false;
        });
      }
    }
  }

  String get displayName {
    final fullName =
        (profile?['full_name'] as String?)?.trim() ?? '';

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
        child: CircularProgressIndicator(
          color: AppColors.mint,
        ),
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
                style: const TextStyle(
                  color: AppColors.ivory,
                ),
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
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                20,
                24,
                20,
                20,
              ),
              child: Column(
                children: [
                  CircleAvatar(
                    radius: 48,
                    backgroundColor: AppColors.surfaceLight,
                    backgroundImage:
                        avatarUrl != null && avatarUrl.isNotEmpty
                            ? NetworkImage(avatarUrl)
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
                      style: const TextStyle(
                        color: AppColors.muted,
                      ),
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
                    mainAxisAlignment:
                        MainAxisAlignment.spaceEvenly,
                    children: [
                      _StatItem(
                        label: 'Posts',
                        count: posts.length,
                      ),
                      _StatItem(
                        label: 'Followers',
                        count: followersCount,
                      ),
                      _StatItem(
                        label: 'Following',
                        count: followingCount,
                      ),
                    ],
                  ),
                  if (!isMe) ...[
                    const SizedBox(height: 22),
                    Row(
                      children: [
                        Expanded(
                          child: ElevatedButton(
                            onPressed: isMessageLoading
                                ? null
                                : openChat,
                            style: ElevatedButton.styleFrom(
                              backgroundColor: AppColors.mint,
                              foregroundColor:
                                  AppColors.background,
                              padding:
                                  const EdgeInsets.symmetric(
                                vertical: 13,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius:
                                    BorderRadius.circular(12),
                              ),
                            ),
                            child: isMessageLoading
                                ? const SizedBox(
                                    height: 18,
                                    width: 18,
                                    child:
                                        CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Text(
                                    'Message',
                                    style: TextStyle(
                                      fontWeight:
                                          FontWeight.bold,
                                    ),
                                  ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: OutlinedButton(
                            onPressed: isFollowLoading
                                ? null
                                : toggleFollow,
                            style: OutlinedButton.styleFrom(
                              foregroundColor: AppColors.mint,
                              side: const BorderSide(
                                color: AppColors.mint,
                              ),
                              padding:
                                  const EdgeInsets.symmetric(
                                vertical: 13,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius:
                                    BorderRadius.circular(12),
                              ),
                            ),
                            child: Text(
                              isFollowing
                                  ? 'Following'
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
                  const Divider(
                    color: AppColors.border,
                  ),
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
          if (posts.isEmpty)
            const SliverFillRemaining(
              hasScrollBody: false,
              child: Center(
                child: Text(
                  'No posts yet.',
                  style: TextStyle(
                    color: AppColors.muted,
                  ),
                ),
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.all(3),
              sliver: SliverGrid(
                delegate: SliverChildBuilderDelegate(
                  (context, index) {
                    final post = posts[index];

                    return GestureDetector(
                      onTap: () => _showPost(post),
                      child: Container(
                        color: AppColors.surface,
                        child: post.mediaType == 'image' &&
                                post.mediaUrl.isNotEmpty
                            ? Image.network(
                                post.mediaUrl,
                                fit: BoxFit.cover,
                                errorBuilder: (
                                  context,
                                  error,
                                  stackTrace,
                                ) {
                                  return const Icon(
                                    Icons.broken_image_outlined,
                                    color: AppColors.muted,
                                  );
                                },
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
                  },
                  childCount: posts.length,
                ),
                gridDelegate:
                    const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 3,
                  crossAxisSpacing: 3,
                  mainAxisSpacing: 3,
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
            if (post.mediaType == 'image' &&
                post.mediaUrl.isNotEmpty)
              Image.network(
                post.mediaUrl,
                fit: BoxFit.contain,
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
                  style: const TextStyle(
                    color: AppColors.ivory,
                  ),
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

  const _StatItem({
    required this.label,
    required this.count,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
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
        Text(
          label,
          style: const TextStyle(
            color: AppColors.muted,
          ),
        ),
      ],
    );
  }
}
