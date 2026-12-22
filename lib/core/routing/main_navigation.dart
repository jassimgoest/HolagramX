import 'dart:async';

import 'package:flutter/material.dart';

import '../theme/app_colors.dart';
import '../database/app_database.dart';

import '../../features/chats/data/repositories/chat_repository.dart';
import '../../features/chats/presentation/controllers/chat_controller.dart';
import '../../features/chats/presentation/screens/chats_page.dart';

import '../../features/profile/presentation/screens/profile_page.dart';

import '../../features/posts/presentation/controllers/post_controller.dart';
import '../../features/posts/data/repositories/post_repository.dart';
import '../../features/posts/presentation/screens/create_post_page.dart';
import '../../features/posts/presentation/screens/home_feed_page.dart';

class MainNavigation extends StatefulWidget {
  final AppDatabase database;

  const MainNavigation({super.key, required this.database});

  @override
  State<MainNavigation> createState() => _MainNavigationState();
}

class _MainNavigationState extends State<MainNavigation> {
  int selectedIndex = 0;

  late final List<Widget> pages;
  late final PostController postController;
  late final ChatController chatController;

  @override
  void initState() {
    super.initState();

    chatController = ChatController(ChatRepository());
    postController = PostController(PostRepository());

    // These controllers are owned by this navigation shell and are
    // initialized once for the signed-in session.
    unawaited(chatController.initialize());
    unawaited(postController.initialize());

    pages = [
      HomeFeedPage(controller: postController, chatController: chatController),
      ChatsPage(controller: chatController),
      CreatePostPage(controller: postController),
      const _PlaceholderPage(
        title: 'Explore',
        subtitle: 'Discover new people and content.',
        icon: Icons.explore_outlined,
      ),
      ProfilePage(
        database: widget.database,
        onOpenPost: (postId) {
          setState(() {
            selectedIndex = 0;
          });

          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            postController.requestPost(postId);
          });
        },
      ),
    ];
  }

  @override
  void dispose() {
    chatController.dispose();
    postController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: IndexedStack(index: selectedIndex, children: pages),
      bottomNavigationBar: NavigationBar(
        selectedIndex: selectedIndex,
        onDestinationSelected: (index) {
          setState(() {
            selectedIndex = index;
          });
        },
        backgroundColor: AppColors.background,
        indicatorColor: AppColors.surfaceLight,
        elevation: 0,
        height: 68,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.home_outlined),
            selectedIcon: Icon(Icons.home),
            label: 'Home',
          ),
          NavigationDestination(
            icon: Icon(Icons.chat_bubble_outline),
            selectedIcon: Icon(Icons.chat_bubble),
            label: 'Messages',
          ),
          NavigationDestination(
            icon: Icon(Icons.add_box_outlined),
            selectedIcon: Icon(Icons.add_box),
            label: 'Create',
          ),
          NavigationDestination(
            icon: Icon(Icons.explore_outlined),
            selectedIcon: Icon(Icons.explore),
            label: 'Explore',
          ),
          NavigationDestination(
            icon: Icon(Icons.person_outline),
            selectedIcon: Icon(Icons.person),
            label: 'Profile',
          ),
        ],
      ),
    );
  }
}

class _PlaceholderPage extends StatelessWidget {
  final String title;
  final String subtitle;
  final IconData icon;

  const _PlaceholderPage({
    required this.title,
    required this.subtitle,
    required this.icon,
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(
          title.toUpperCase(),
          style: const TextStyle(fontWeight: FontWeight.bold, letterSpacing: 2),
        ),
      ),
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 58, color: AppColors.mint),
            const SizedBox(height: 16),
            Text(
              title,
              style: const TextStyle(
                color: AppColors.ivory,
                fontSize: 23,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              subtitle,
              style: const TextStyle(color: AppColors.muted, fontSize: 14),
            ),
          ],
        ),
      ),
    );
  }
}
