import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:image_cropper/image_cropper.dart';
import 'package:path_provider/path_provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../../core/database/app_database.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../shared/utils/image_sizing.dart';
import '../../../../shared/services/media_cache.dart';
import '../../../../shared/widgets/motion.dart';
import '../../../chats/presentation/controllers/chat_controller.dart';
import '../../../posts/data/repositories/post_repository.dart';
import '../../../posts/domain/entities/post.dart';
import '../../../posts/presentation/widgets/post_image.dart';
import '../../../pulse/presentation/widgets/pulse_profile_section.dart';
import '../../data/repositories/follow_list_repository.dart';
import 'follow_list_page.dart';
import 'settings_page.dart';

class ProfilePage extends StatefulWidget {
  final AppDatabase database;
  final ValueChanged<String>? onOpenPost;
  final ChatController chatController;

  const ProfilePage({
    super.key,
    required this.database,
    required this.chatController,
    this.onOpenPost,
  });

  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage>
    with SingleTickerProviderStateMixin {
  final ImagePicker _picker = ImagePicker();
  final ImageCropper _cropper = ImageCropper();
  final SupabaseClient _supabase = Supabase.instance.client;
  final PostRepository _postRepository = PostRepository();

  late final String? userId;
  late final TabController _tabController;

  String name = 'Your Name';
  String username = 'username';
  String bio = 'Welcome to my world on HolagramX.';

  String? imagePath;
  String? avatarUrl;

  bool isLoading = true;
  bool isRefreshing = false;
  bool isLoadingPosts = true;
  String? postsError;
  bool isUploadingAvatar = false;
  bool isPrivateAccount = false;

  List<Map<String, dynamic>> posts = [];
  int followersCount = 0;
  int followingCount = 0;

  @override
  void initState() {
    super.initState();

    userId = _supabase.auth.currentUser?.id;
    _tabController = TabController(length: 2, vsync: this);

    loadProfile();
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  Future<void> loadProfile() async {
    if (userId == null) {
      if (mounted) setState(() => isLoading = false);
      return;
    }

    // Start the posts + counters right away: they no longer wait for the
    // profile details, so the grid appears as soon as the data arrives.
    final remoteFuture = loadRemoteData();
    unawaited(
      remoteFuture.then<void>(
        (_) {
          if (!mounted) return;
          setState(() {
            isLoadingPosts = false;
            postsError = null;
          });
        },
        onError: (Object error, StackTrace stackTrace) {
          debugPrint('Load profile posts error: $error');
          if (!mounted) return;
          setState(() {
            isLoadingPosts = false;
            postsError = error.toString();
          });
        },
      ),
    );

    try {
      // Keep local data as a fallback.
      final localProfiles = await (widget.database.select(
        widget.database.userProfiles,
      )..where((profile) => profile.id.equals(userId!))).get();

      if (localProfiles.isNotEmpty) {
        final profile = localProfiles.first;
        name = profile.name;
        username = profile.username;
        bio = profile.bio;
        imagePath = profile.imagePath;
      }

      // Supabase is the main source for online profile information.
      final onlineProfile = await _supabase
          .from('profiles')
          .select('full_name, username, bio, avatar_url, is_private')
          .eq('id', userId!)
          .maybeSingle();

      if (onlineProfile != null) {
        name = (onlineProfile['full_name'] ?? name).toString();
        username = (onlineProfile['username'] ?? username).toString();
        bio = (onlineProfile['bio'] ?? bio).toString();
        isPrivateAccount = onlineProfile['is_private'] as bool? ?? false;

        final onlineAvatar = onlineProfile['avatar_url']?.toString();

        if (onlineAvatar != null && onlineAvatar.isNotEmpty) {
          avatarUrl = onlineAvatar;
        }
      }
    } catch (e) {
      debugPrint('Load profile error: $e');
    }

    if (mounted) {
      setState(() => isLoading = false);
    }
  }

  Future<void> retryPosts() async {
    setState(() {
      isLoadingPosts = true;
      postsError = null;
    });

    try {
      await loadRemoteData();
      if (!mounted) return;
      setState(() => isLoadingPosts = false);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        isLoadingPosts = false;
        postsError = e.toString();
      });
    }
  }

  Future<void> loadRemoteData() async {
    if (userId == null) return;

    final results = await Future.wait<dynamic>([
      _postRepository.fetchPosts(userId: userId, limit: 200),
      _supabase.rpc('get_profile_stats', params: {'p_profile_id': userId}),
    ]);

    final profilePosts = results[0] as List<Post>;
    final statsRows = results[1] as List;
    final stats = statsRows.isEmpty
        ? <String, dynamic>{}
        : Map<String, dynamic>.from(statsRows.first as Map);

    followersCount = (stats['followers_count'] as num?)?.toInt() ?? 0;
    followingCount = (stats['following_count'] as num?)?.toInt() ?? 0;

    posts = profilePosts
        .map((post) {
          return <String, dynamic>{
            'id': post.id,
            'caption': post.caption,
            'media_type': post.mediaType,
            'media_path': post.mediaPath,
            'created_at': post.createdAt.toIso8601String(),
          };
        })
        .toList(growable: false);
  }

  Future<void> refreshProfile() async {
    if (isRefreshing) return;

    setState(() => isRefreshing = true);

    try {
      final onlineProfile = await _supabase
          .from('profiles')
          .select('full_name, username, bio, avatar_url, is_private')
          .eq('id', userId!)
          .maybeSingle();

      if (onlineProfile != null) {
        name = (onlineProfile['full_name'] ?? name).toString();
        username = (onlineProfile['username'] ?? username).toString();
        bio = (onlineProfile['bio'] ?? bio).toString();
        isPrivateAccount = onlineProfile['is_private'] as bool? ?? false;

        final url = onlineProfile['avatar_url']?.toString();
        avatarUrl = (url != null && url.isNotEmpty) ? url : null;
      }

      await loadRemoteData();
    } catch (e) {
      if (!mounted) return;

      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Could not refresh profile: $e')));
    }

    if (mounted) {
      setState(() => isRefreshing = false);
    }
  }

  Future<void> saveProfile() async {
    if (userId == null) return;

    // Preserve local profile data.
    await (widget.database.update(
      widget.database.userProfiles,
    )..where((profile) => profile.id.equals(userId!))).write(
      UserProfilesCompanion(
        name: Value(name),
        username: Value(username),
        bio: Value(bio),
        imagePath: Value(imagePath),
      ),
    );

    // Save profile information online.
    await _supabase
        .from('profiles')
        .update({
          'full_name': name,
          'username': username,
          'bio': bio,
          'avatar_url': avatarUrl,
        })
        .eq('id', userId!);
  }

  Future<void> changeProfileImage() async {
    if (userId == null || isUploadingAvatar) return;

    try {
      final XFile? image = await _picker.pickImage(
        source: ImageSource.gallery,
        imageQuality: 80,
        maxWidth: 512,
        maxHeight: 512,
      );

      if (image == null || !mounted) return;

      final CroppedFile? croppedImage = await _cropper.cropImage(
        sourcePath: image.path,
        compressFormat: ImageCompressFormat.jpg,
        compressQuality: 80,
        maxWidth: 512,
        maxHeight: 512,
        aspectRatio: const CropAspectRatio(ratioX: 1, ratioY: 1),
        uiSettings: [
          AndroidUiSettings(
            toolbarTitle: 'Edit Profile Picture',
            toolbarColor: AppColors.background,
            toolbarWidgetColor: AppColors.mint,
            activeControlsWidgetColor: AppColors.mint,
            backgroundColor: AppColors.background,
            cropFrameColor: AppColors.mint,
            cropGridColor: AppColors.mint,
            initAspectRatio: CropAspectRatioPreset.square,
            lockAspectRatio: true,
          ),
          IOSUiSettings(
            title: 'Edit Profile Picture',
            aspectRatioLockEnabled: true,
            resetAspectRatioEnabled: false,
          ),
        ],
      );

      if (croppedImage == null || !mounted) return;

      setState(() => isUploadingAvatar = true);

      // Keep a local copy as a fallback.
      final directory = await getApplicationDocumentsDirectory();
      final newPath = '${directory.path}/profile_$userId.jpg';

      final savedImage = await File(croppedImage.path).copy(newPath);

      // Verify the authenticated user before uploading.
      final authenticatedUserId = _supabase.auth.currentUser?.id;

      if (authenticatedUserId == null) {
        throw Exception('You must be signed in to upload a profile picture.');
      }

      if (authenticatedUserId != userId) {
        throw Exception('User session mismatch. Please sign in again.');
      }

      // Create a unique path inside the authenticated user's folder.
      final fileName = '${DateTime.now().microsecondsSinceEpoch}.jpg';

      final storagePath = '$authenticatedUserId/$fileName';

      // Upload to Supabase Storage.
      await _supabase.storage
          .from('avatars')
          .upload(
            storagePath,
            savedImage,
            fileOptions: const FileOptions(
              contentType: 'image/jpeg',
              cacheControl: '1209600',
              upsert: false,
            ),
          );

      // Get the public URL.
      final newAvatarUrl = _supabase.storage
          .from('avatars')
          .getPublicUrl(storagePath);

      // Save the new online avatar URL.
      await _supabase
          .from('profiles')
          .update({'avatar_url': newAvatarUrl})
          .eq('id', authenticatedUserId);

      if (!mounted) return;

      setState(() {
        imagePath = savedImage.path;
        avatarUrl = newAvatarUrl;
      });

      // Preserve the local profile too.
      await saveProfile();

      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Profile picture uploaded successfully!')),
      );
    } catch (e) {
      debugPrint('Profile picture upload error: $e');

      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not upload profile picture: $e')),
      );
    } finally {
      if (mounted) {
        setState(() => isUploadingAvatar = false);
      }
    }
  }

  ImageProvider? get profileImageProvider {
    if (avatarUrl != null && avatarUrl!.isNotEmpty) {
      return MediaCache.imageProvider(avatarUrl!, scope: 'avatar');
    }

    if (imagePath != null && File(imagePath!).existsSync()) {
      return FileImage(File(imagePath!));
    }

    return null;
  }

  void showProfileImage() {
    final provider = profileImageProvider;

    if (provider == null) {
      changeProfileImage();
      return;
    }

    showDialog(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.95),
      builder: (dialogContext) {
        return Dialog(
          backgroundColor: Colors.transparent,
          insetPadding: const EdgeInsets.all(12),
          child: Stack(
            alignment: Alignment.topRight,
            children: [
              Center(
                child: InteractiveViewer(
                  minScale: 1,
                  maxScale: 4,
                  child: Image(
                    image: provider,
                    fit: BoxFit.contain,
                    errorBuilder: (context, error, stackTrace) {
                      return const Icon(
                        Icons.broken_image,
                        color: AppColors.muted,
                        size: 70,
                      );
                    },
                  ),
                ),
              ),
              IconButton(
                onPressed: () => Navigator.pop(dialogContext),
                icon: const Icon(Icons.close, color: Colors.white, size: 30),
              ),
            ],
          ),
        );
      },
    );
  }

  Future<void> editProfile() async {
    final result = await showDialog<_ProfileEditResult>(
      context: context,
      builder: (dialogContext) {
        return _EditProfileDialog(name: name, username: username, bio: bio);
      },
    );

    if (result == null || !mounted) return;

    final newName = result.name.trim();
    final newUsername = result.username
        .trim()
        .replaceAll(' ', '')
        .replaceAll('@', '');
    final newBio = result.bio.trim();

    if (newUsername.isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Username is required!')));
      return;
    }

    final oldName = name;
    final oldUsername = username;
    final oldBio = bio;

    setState(() {
      name = newName.isNotEmpty ? newName : name;
      username = newUsername;
      bio = newBio;
    });

    try {
      await saveProfile();

      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Profile updated successfully!')),
      );
    } catch (e) {
      if (!mounted) return;

      setState(() {
        name = oldName;
        username = oldUsername;
        bio = oldBio;
      });

      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Could not update profile: $e')));
    }
  }

  void shareProfile() {
    Clipboard.setData(ClipboardData(text: 'HolagramX profile: @$username'));

    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Profile information copied!')),
    );
  }

  void openPost(Map<String, dynamic> post) {
    final postId = post['id']?.toString();

    if (postId != null && postId.isNotEmpty && widget.onOpenPost != null) {
      widget.onOpenPost!(postId);
      return;
    }

    final mediaType = (post['media_type'] ?? 'image').toString();
    final mediaPath = (post['media_path'] ?? '').toString();
    final caption = (post['caption'] ?? '').toString();

    showDialog(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.85),
      builder: (dialogContext) {
        return Dialog(
          backgroundColor: AppColors.surface,
          insetPadding: const EdgeInsets.all(16),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.all(14),
                  child: Row(
                    children: [
                      buildSmallAvatar(),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          '@$username',
                          style: const TextStyle(
                            color: AppColors.ivory,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      IconButton(
                        onPressed: () => Navigator.pop(dialogContext),
                        icon: const Icon(Icons.close, color: AppColors.muted),
                      ),
                    ],
                  ),
                ),
                if (mediaType == 'video')
                  Container(
                    width: double.infinity,
                    height: 300,
                    color: Colors.black,
                    child: const Center(
                      child: Icon(
                        Icons.play_circle_outline,
                        color: AppColors.mint,
                        size: 75,
                      ),
                    ),
                  )
                else if (mediaPath.isNotEmpty)
                  PostImage(
                    mediaPath: mediaPath,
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
                  brokenMedia(),
                Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Row(
                        children: [
                          Icon(
                            Icons.cloud_done_outlined,
                            color: AppColors.mint,
                            size: 22,
                          ),
                          SizedBox(width: 7),
                          Text(
                            'Published post',
                            style: TextStyle(
                              color: AppColors.ivory,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                      if (caption.trim().isNotEmpty) ...[
                        const SizedBox(height: 12),
                        Text(
                          caption,
                          style: const TextStyle(
                            color: AppColors.ivory,
                            fontSize: 14,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget brokenMedia() {
    return Container(
      height: 250,
      color: AppColors.surfaceLight,
      child: const Center(
        child: Icon(
          Icons.broken_image_outlined,
          color: AppColors.muted,
          size: 50,
        ),
      ),
    );
  }

  Widget buildSmallAvatar() {
    return CircleAvatar(
      radius: 18,
      backgroundColor: AppColors.surfaceLight,
      backgroundImage: profileImageProvider,
      child: profileImageProvider == null
          ? const Icon(Icons.person, color: AppColors.mint)
          : null,
    );
  }

  void openFollowList(FollowListKind kind) {
    final id = userId;
    if (id == null) return;

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => FollowListPage(
          profileId: id,
          title: username.isNotEmpty ? '@$username' : name,
          initialKind: kind,
          chatController: widget.chatController,
          followersCount: followersCount,
          followingCount: followingCount,
        ),
      ),
    );
  }

  Widget buildStat(String value, String label, {VoidCallback? onTap}) {
    final content = Column(
      children: [
        Text(
          value,
          style: const TextStyle(
            color: AppColors.ivory,
            fontSize: 19,
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 5),
        Text(
          label,
          style: const TextStyle(color: AppColors.muted, fontSize: 12),
        ),
      ],
    );

    if (onTap == null) return content;

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        child: content,
      ),
    );
  }

  Widget buildProfileImage() {
    return GestureDetector(
      onTap: showProfileImage,
      child: Stack(
        children: [
          CircleAvatar(
            radius: 43,
            backgroundColor: AppColors.surfaceLight,
            backgroundImage: profileImageProvider,
            child: profileImageProvider == null
                ? const Icon(Icons.person, size: 48, color: AppColors.mint)
                : null,
          ),
          Positioned(
            bottom: 0,
            right: 0,
            child: GestureDetector(
              onTap: changeProfileImage,
              child: Container(
                padding: const EdgeInsets.all(6),
                decoration: const BoxDecoration(
                  color: AppColors.mint,
                  shape: BoxShape.circle,
                ),
                child: isUploadingAvatar
                    ? const SizedBox(
                        width: 15,
                        height: 15,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: AppColors.background,
                        ),
                      )
                    : const Icon(
                        Icons.camera_alt,
                        size: 15,
                        color: AppColors.background,
                      ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget emptyContent(IconData icon, String message) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 45, color: AppColors.mint),
          const SizedBox(height: 12),
          Text(message, style: const TextStyle(color: AppColors.muted)),
        ],
      ),
    );
  }

  Widget buildPostGrid(List<Map<String, dynamic>> filteredPosts) {
    if (isLoadingPosts && filteredPosts.isEmpty) {
      return GridView.builder(
        physics: const NeverScrollableScrollPhysics(),
        padding: const EdgeInsets.all(3),
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 3,
          crossAxisSpacing: 3,
          mainAxisSpacing: 3,
        ),
        itemCount: 9,
        itemBuilder: (context, index) => const PulseBox(radius: 4),
      );
    }

    if (postsError != null && filteredPosts.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.cloud_off_rounded, color: AppColors.muted),
            const SizedBox(height: 10),
            const Text(
              'Could not load posts',
              style: TextStyle(color: AppColors.muted),
            ),
            TextButton(onPressed: retryPosts, child: const Text('Try again')),
          ],
        ),
      );
    }

    if (filteredPosts.isEmpty) {
      return emptyContent(Icons.photo_library_outlined, 'No Posts Yet');
    }

    return GridView.builder(
      padding: const EdgeInsets.all(3),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        crossAxisSpacing: 3,
        mainAxisSpacing: 3,
      ),
      itemCount: filteredPosts.length,
      itemBuilder: (context, index) {
        final post = filteredPosts[index];
        final mediaType = (post['media_type'] ?? 'image').toString();
        final mediaPath = (post['media_path'] ?? '').toString();

        return GestureDetector(
          onTap: () => openPost(post),
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (mediaType == 'video')
                Container(
                  color: AppColors.surfaceLight,
                  child: const Icon(
                    Icons.play_circle_outline,
                    color: AppColors.mint,
                    size: 35,
                  ),
                )
              else if (mediaPath.isNotEmpty)
                PostImage(
                  mediaPath: mediaPath,
                  fit: BoxFit.cover,
                  cacheWidth: imageCacheWidth(context, gridCellWidth(context)),
                )
              else
                Container(
                  color: AppColors.surfaceLight,
                  child: const Icon(
                    Icons.broken_image_outlined,
                    color: AppColors.muted,
                  ),
                ),
              if (mediaType == 'video')
                const Positioned(
                  right: 6,
                  top: 6,
                  child: Icon(Icons.play_arrow, color: Colors.white, size: 20),
                ),
            ],
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    if (isLoading) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator(color: AppColors.mint)),
      );
    }

    if (userId == null) {
      return const Scaffold(
        body: Center(
          child: Text(
            'Please sign in to view your profile.',
            style: TextStyle(color: AppColors.ivory),
          ),
        ),
      );
    }

    final imagePosts = posts
        .where((post) => post['media_type'] != 'video')
        .toList();

    final videoPosts = posts
        .where((post) => post['media_type'] == 'video')
        .toList();

    return Scaffold(
      appBar: AppBar(
        title: Text(
          username,
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
        actions: [
          IconButton(
            onPressed: refreshProfile,
            icon: isRefreshing
                ? const SizedBox(
                    width: 19,
                    height: 19,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: AppColors.mint,
                    ),
                  )
                : const Icon(Icons.refresh),
          ),
          IconButton(
            onPressed: () async {
              await Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const SettingsPage()),
              );
              if (mounted) await refreshProfile();
            },
            icon: const Icon(Icons.settings_outlined),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              children: [
                Row(
                  children: [
                    buildProfileImage(),
                    const SizedBox(width: 25),
                    Expanded(
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceAround,
                        children: [
                          buildStat(posts.length.toString(), 'Posts'),
                          buildStat(
                            followersCount.toString(),
                            'Followers',
                            onTap: () =>
                                openFollowList(FollowListKind.followers),
                          ),
                          buildStat(
                            followingCount.toString(),
                            'Following',
                            onTap: () =>
                                openFollowList(FollowListKind.following),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    name,
                    style: const TextStyle(
                      color: AppColors.ivory,
                      fontSize: 17,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                if (isPrivateAccount)
                  const Align(
                    alignment: Alignment.centerLeft,
                    child: Padding(
                      padding: EdgeInsets.only(top: 5),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.lock_outline,
                            size: 13,
                            color: AppColors.mint,
                          ),
                          SizedBox(width: 5),
                          Text(
                            'Private account',
                            style: TextStyle(
                              color: AppColors.muted,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                const SizedBox(height: 6),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    bio,
                    style: const TextStyle(
                      color: AppColors.muted,
                      fontSize: 13,
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: editProfile,
                        child: const Text('Edit Profile'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: OutlinedButton(
                        onPressed: shareProfile,
                        child: const Text('Share Profile'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const Divider(color: AppColors.border),
          TabBar(
            controller: _tabController,
            indicatorColor: AppColors.mint,
            labelColor: AppColors.mint,
            unselectedLabelColor: AppColors.muted,
            tabs: const [
              Tab(icon: Icon(Icons.grid_on_outlined)),
              Tab(icon: Icon(Icons.bolt_rounded)),
            ],
          ),
          Expanded(
            child: TabBarView(
              controller: _tabController,
              children: [
                buildPostGrid(imagePosts),
                if (userId != null)
                  PulseProfileSection(
                    userId: userId!,
                    chatController: widget.chatController,
                  )
                else
                  buildPostGrid(videoPosts),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// --------------------------------------------------
// Edit Profile Dialog
// --------------------------------------------------

class _ProfileEditResult {
  final String name;
  final String username;
  final String bio;

  const _ProfileEditResult({
    required this.name,
    required this.username,
    required this.bio,
  });
}

class _EditProfileDialog extends StatefulWidget {
  final String name;
  final String username;
  final String bio;

  const _EditProfileDialog({
    required this.name,
    required this.username,
    required this.bio,
  });

  @override
  State<_EditProfileDialog> createState() => _EditProfileDialogState();
}

class _EditProfileDialogState extends State<_EditProfileDialog> {
  late final TextEditingController nameController;
  late final TextEditingController usernameController;
  late final TextEditingController bioController;

  @override
  void initState() {
    super.initState();

    nameController = TextEditingController(text: widget.name);
    usernameController = TextEditingController(text: widget.username);
    bioController = TextEditingController(text: widget.bio);
  }

  @override
  void dispose() {
    nameController.dispose();
    usernameController.dispose();
    bioController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: AppColors.surface,
      title: const Text(
        'Edit Profile',
        style: TextStyle(color: AppColors.ivory),
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: nameController,
              decoration: const InputDecoration(
                hintText: 'Your name',
                labelText: 'Name',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: usernameController,
              decoration: const InputDecoration(
                hintText: 'Username',
                labelText: 'Username',
                prefixText: '@',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: bioController,
              maxLines: 3,
              decoration: const InputDecoration(
                hintText: 'Your bio',
                labelText: 'Bio',
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        ElevatedButton(
          onPressed: () {
            Navigator.pop(
              context,
              _ProfileEditResult(
                name: nameController.text,
                username: usernameController.text,
                bio: bioController.text,
              ),
            );
          },
          child: const Text('Save'),
        ),
      ],
    );
  }
}
