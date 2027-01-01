import 'dart:async';

import 'package:flutter/material.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../shared/utils/image_sizing.dart';
import '../../../../shared/services/media_cache.dart';
import '../widgets/post_image.dart';
import '../../../chats/domain/entities/chat_contact.dart';
import '../../../chats/presentation/controllers/chat_controller.dart';
import '../../../posts/domain/entities/post.dart';
import '../../../posts/presentation/controllers/post_controller.dart';
import '../../../profile/presentation/screens/user_profile_page.dart';

class ExplorePage extends StatefulWidget {
  final PostController postController;
  final ChatController chatController;
  final ValueChanged<String> onOpenPost;

  const ExplorePage({
    super.key,
    required this.postController,
    required this.chatController,
    required this.onOpenPost,
  });

  @override
  State<ExplorePage> createState() => _ExplorePageState();
}

class _ExplorePageState extends State<ExplorePage> {
  final TextEditingController _searchController = TextEditingController();
  final ScrollController _gridScrollController = ScrollController();
  Timer? _debounce;
  String _query = '';
  String _activeTab = 'Posts';
  bool _searchingPeople = false;
  String? _searchError;
  List<ChatContact> _people = [];
  int _requestId = 0;

  List<Post> get _filteredPosts {
    final query = _query.toLowerCase();
    if (query.isEmpty) return widget.postController.posts;
    return widget.postController.posts
        .where((post) {
          return post.caption.toLowerCase().contains(query) ||
              post.username.toLowerCase().contains(query) ||
              post.fullName.toLowerCase().contains(query);
        })
        .toList(growable: false);
  }

  @override
  void initState() {
    super.initState();
    _gridScrollController.addListener(_onGridScroll);
  }

  void _onGridScroll() {
    if (!_gridScrollController.hasClients ||
        widget.postController.isLoadingMore ||
        !widget.postController.hasMorePosts) {
      return;
    }
    final position = _gridScrollController.position;
    if (position.maxScrollExtent - position.pixels < 500) {
      widget.postController.loadMorePosts();
    }
  }

  void _onSearchChanged(String value) {
    _debounce?.cancel();
    final query = value.trim();
    final requestId = ++_requestId;
    setState(() {
      _query = query;
      _searchError = null;
      if (query.isEmpty) {
        _people = [];
        _searchingPeople = false;
      } else if (_activeTab == 'People') {
        _searchingPeople = true;
      }
    });

    if (query.isEmpty || _activeTab != 'People') return;

    _debounce = Timer(const Duration(milliseconds: 320), () async {
      try {
        final results = await widget.chatController.searchUsers(query);
        if (!mounted || requestId != _requestId) return;
        setState(() {
          _people = results;
          _searchingPeople = false;
        });
      } catch (error) {
        if (!mounted || requestId != _requestId) return;
        setState(() {
          _people = [];
          _searchingPeople = false;
          _searchError = error.toString();
        });
      }
    });
  }

  void _changeTab(String tab) {
    if (_activeTab == tab) return;
    _debounce?.cancel();
    setState(() {
      _activeTab = tab;
      _people = [];
      _searchError = null;
      _searchingPeople = _query.isNotEmpty && tab == 'People';
    });
    if (_query.isNotEmpty && tab == 'People') {
      _onSearchChanged(_query);
    }
  }

  Future<void> _openPerson(ChatContact person) async {
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => UserProfilePage(
          userId: person.id,
          chatController: widget.chatController,
        ),
      ),
    );
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchController.dispose();
    _gridScrollController.removeListener(_onGridScroll);
    _gridScrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'EXPLORE',
          style: TextStyle(
            color: AppColors.mint,
            fontSize: 17,
            fontWeight: FontWeight.w800,
            letterSpacing: 1.5,
          ),
        ),
        actions: [
          IconButton(
            tooltip: 'Refresh feed',
            onPressed: widget.postController.loadPosts,
            icon: const Icon(Icons.refresh_rounded, color: AppColors.mint),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            child: TextField(
              controller: _searchController,
              onChanged: _onSearchChanged,
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                hintText: 'Search people or posts',
                prefixIcon: const Icon(
                  Icons.search_rounded,
                  color: AppColors.mint,
                ),
                suffixIcon: _query.isEmpty
                    ? null
                    : IconButton(
                        onPressed: () {
                          _searchController.clear();
                          _onSearchChanged('');
                        },
                        icon: const Icon(Icons.close_rounded),
                      ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Row(
              children: [
                _tabChip('Posts', Icons.grid_view_rounded),
                const SizedBox(width: 8),
                _tabChip('People', Icons.people_alt_outlined),
              ],
            ),
          ),
          Expanded(
            child: AnimatedBuilder(
              animation: widget.postController,
              builder: (context, _) {
                if (_activeTab == 'People') return _buildPeople();
                return _buildPosts();
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _tabChip(String label, IconData icon) {
    final selected = _activeTab == label;
    return Expanded(
      child: Material(
        color: selected
            ? AppColors.mint.withValues(alpha: .14)
            : AppColors.surface,
        borderRadius: BorderRadius.circular(13),
        child: InkWell(
          borderRadius: BorderRadius.circular(13),
          onTap: () => _changeTab(label),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 11),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  icon,
                  size: 17,
                  color: selected ? AppColors.mint : AppColors.muted,
                ),
                const SizedBox(width: 7),
                Text(
                  label,
                  style: TextStyle(
                    color: selected ? AppColors.mint : AppColors.muted,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPosts() {
    final posts = _filteredPosts;
    if (widget.postController.isLoading && posts.isEmpty) {
      return const Center(
        child: CircularProgressIndicator(color: AppColors.mint),
      );
    }
    if (posts.isEmpty) {
      return _empty(
        icon: Icons.grid_off_rounded,
        title: _query.isEmpty ? 'Nothing to explore yet' : 'No matching posts',
        subtitle: _query.isEmpty
            ? 'Posts from your feed will appear here.'
            : 'Try another word or search people.',
      );
    }
    return GridView.builder(
      controller: _gridScrollController,
      padding: const EdgeInsets.fromLTRB(10, 2, 10, 20),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        crossAxisSpacing: 5,
        mainAxisSpacing: 5,
        childAspectRatio: .82,
      ),
      itemCount: posts.length,
      itemBuilder: (context, index) {
        final post = posts[index];
        return GestureDetector(
          onTap: () => widget.onOpenPost(post.id),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(11),
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (post.mediaPath.isNotEmpty)
                  PostImage(
                    mediaPath: post.mediaPath,
                    fit: BoxFit.cover,
                    cacheWidth: imageCacheWidth(
                      context,
                      gridCellWidth(context),
                    ),
                  )
                else
                  _postFallback(),
                if (post.mediaType == 'video')
                  const Align(
                    alignment: Alignment.topRight,
                    child: Padding(
                      padding: EdgeInsets.all(7),
                      child: Icon(
                        Icons.play_arrow_rounded,
                        color: Colors.white,
                        size: 22,
                      ),
                    ),
                  ),
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(7, 18, 7, 7),
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Colors.transparent, Color(0xCC000000)],
                      ),
                    ),
                    child: Text(
                      post.caption.isEmpty ? '@${post.username}' : post.caption,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildPeople() {
    if (_query.isEmpty) {
      return _empty(
        icon: Icons.person_search_rounded,
        title: 'Find your people',
        subtitle: 'Search by name or username to discover profiles.',
      );
    }
    if (_searchingPeople) {
      return const Center(
        child: CircularProgressIndicator(color: AppColors.mint),
      );
    }
    if (_searchError != null) {
      return _empty(
        icon: Icons.wifi_off_rounded,
        title: 'Search failed',
        subtitle: 'Please try again.',
      );
    }
    if (_people.isEmpty) {
      return _empty(
        icon: Icons.person_off_outlined,
        title: 'No people found',
        subtitle: 'Try another name or username.',
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(14, 0, 14, 20),
      itemCount: _people.length,
      separatorBuilder: (_, _) => const SizedBox(height: 7),
      itemBuilder: (context, index) {
        final person = _people[index];
        return Material(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(16),
          child: ListTile(
            onTap: () => _openPerson(person),
            leading: CircleAvatar(
              backgroundColor: AppColors.surfaceLight,
              backgroundImage:
                  person.avatarUrl != null && person.avatarUrl!.isNotEmpty
                  ? MediaCache.imageProvider(person.avatarUrl!, scope: 'avatar')
                  : null,
              child: person.avatarUrl == null || person.avatarUrl!.isEmpty
                  ? Text(
                      person.name.isEmpty ? '?' : person.name[0].toUpperCase(),
                      style: const TextStyle(
                        color: AppColors.mint,
                        fontWeight: FontWeight.bold,
                      ),
                    )
                  : null,
            ),
            title: Text(
              person.name,
              style: const TextStyle(
                color: AppColors.ivory,
                fontWeight: FontWeight.w700,
              ),
            ),
            subtitle: Text(
              '@${person.username}',
              style: const TextStyle(color: AppColors.muted, fontSize: 12),
            ),
            trailing: const Icon(
              Icons.arrow_forward_ios_rounded,
              size: 14,
              color: AppColors.mint,
            ),
          ),
        );
      },
    );
  }

  Widget _postFallback() {
    return Container(
      color: AppColors.surfaceLight,
      child: const Center(
        child: Icon(Icons.image_outlined, color: AppColors.mint, size: 30),
      ),
    );
  }

  Widget _empty({
    required IconData icon,
    required String title,
    required String subtitle,
  }) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(30),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: AppColors.mint, size: 42),
            const SizedBox(height: 13),
            Text(
              title,
              style: const TextStyle(
                color: AppColors.ivory,
                fontSize: 16,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 7),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: AppColors.muted,
                fontSize: 12,
                height: 1.4,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
