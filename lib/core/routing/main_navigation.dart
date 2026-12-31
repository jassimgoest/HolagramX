import 'dart:async';

import 'package:flutter/material.dart';

import '../services/push_notifications.dart';
import '../theme/app_colors.dart';
import '../database/app_database.dart';
import '../../features/calls/data/services/call_coordinator.dart';

import '../../features/chats/data/repositories/chat_repository.dart';
import '../../features/chats/data/repositories/group_chat_repository.dart';
import '../../features/chats/presentation/controllers/chat_controller.dart';
import '../../features/chats/presentation/screens/chats_page.dart';
import '../../features/chats/presentation/screens/chat_page.dart';
import '../../features/chats/presentation/screens/group_chats_page.dart';
import '../../features/chats/domain/entities/group_chat.dart';

import '../../features/profile/presentation/screens/profile_page.dart';

import '../../features/posts/presentation/controllers/post_controller.dart';
import '../../features/posts/data/repositories/post_repository.dart';
import '../../features/posts/presentation/screens/create_post_page.dart';
import '../../features/posts/presentation/screens/home_feed_page.dart';
import '../../features/posts/presentation/screens/explore_page.dart';

import '../../features/pulse/data/repositories/pulse_repository.dart';
import '../../features/pulse/presentation/controllers/pulse_controller.dart';
import '../../features/pulse/presentation/screens/pulse_page.dart';

class MainNavigation extends StatefulWidget {
  final AppDatabase database;

  const MainNavigation({super.key, required this.database});

  @override
  State<MainNavigation> createState() => _MainNavigationState();
}

class _MainNavigationState extends State<MainNavigation> {
  static const int _homeTab = 0;
  static const int _pulseTab = 1;
  static const int _messagesTab = 2;
  static const int _createTab = 3;
  static const int _exploreTab = 4;
  static const int _profileTab = 5;

  int selectedIndex = _homeTab;

  // Tabs are built the first time they are opened. Home and Messages start
  // with the app; the others (Explore, Pulse, Profile, Create) only load their
  // data when the user actually visits them, which keeps start-up fast.
  final Set<int> _visitedTabs = {_homeTab, _messagesTab};

  late final PostController postController;
  late final ChatController chatController;
  late final PulseRepository pulseRepository;
  late final PulseController pulseController;

  @override
  void initState() {
    super.initState();

    CallCoordinator.instance.browsePageBuilder =
        () => MainNavigation(database: widget.database);

    chatController = ChatController(ChatRepository());
    postController = PostController(PostRepository());
    pulseRepository = PulseRepository();
    pulseController = PulseController(pulseRepository);

    // These controllers are owned by this navigation shell and are
    // initialized once for the signed-in session.
    unawaited(chatController.initialize());
    unawaited(postController.initialize());

    PushNotifications.pendingRoute.addListener(_onPushRoute);
    WidgetsBinding.instance.addPostFrameCallback((_) => _onPushRoute());
  }

  bool _handlingPushRoute = false;

  Future<void> _onPushRoute() async {
    final route = PushNotifications.pendingRoute.value;
    if (route == null || !mounted || _handlingPushRoute) return;

    _handlingPushRoute = true;
    PushNotifications.pendingRoute.value = null;

    try {
      setState(() {
        _visitedTabs.add(_messagesTab);
        selectedIndex = _messagesTab;
      });

      if (route.type == 'direct_message' && route.conversationId != null) {
        final conversationId = route.conversationId!;
        final contact = await chatController.contactForConversationId(
          conversationId,
        );
        if (contact == null || !mounted) return;

        await chatController.openConversation(conversationId);
        if (!mounted) return;

        await Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => ChatPage(
              contact: contact,
              controller: chatController,
            ),
          ),
        );
      } else if (route.type == 'group_message' && route.groupId != null) {
        final groups = await GroupChatRepository().getGroups();
        if (!mounted) return;
        GroupSummary? target;
        for (final group in groups) {
          if (group.id == route.groupId) {
            target = group;
            break;
          }
        }
        if (target == null || !mounted) return;

        await Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => GroupChatPage(group: target!),
          ),
        );
      }
    } catch (e, stackTrace) {
      debugPrint('HolagramX: could not open notification destination: $e');
      debugPrintStack(stackTrace: stackTrace);
    } finally {
      _handlingPushRoute = false;
    }
  }

  @override
  void dispose() {
    PushNotifications.pendingRoute.removeListener(_onPushRoute);
    chatController.dispose();
    postController.dispose();
    pulseController.dispose();
    super.dispose();
  }

  void _openPostInHome(String postId) {
    setState(() {
      selectedIndex = _homeTab;
    });

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      postController.requestPost(postId);
    });
  }

  Widget _tab(int index, Widget Function() builder) {
    if (!_visitedTabs.contains(index)) return const SizedBox.shrink();
    return builder();
  }

  List<Widget> _buildPages() {
    return [
      HomeFeedPage(controller: postController, chatController: chatController),
      _tab(
        _pulseTab,
        () => PulsePage(
          controller: pulseController,
          repository: pulseRepository,
          chatController: chatController,
          isActive: selectedIndex == _pulseTab,
        ),
      ),
      ChatsPage(controller: chatController),
      _tab(
        _createTab,
        () => CreatePostPage(
          controller: postController,
          pulseController: pulseController,
          isActive: selectedIndex == _createTab,
        ),
      ),
      _tab(
        _exploreTab,
        () => ExplorePage(
          postController: postController,
          chatController: chatController,
          onOpenPost: _openPostInHome,
        ),
      ),
      _tab(
        _profileTab,
        () => ProfilePage(
          database: widget.database,
          chatController: chatController,
          onOpenPost: _openPostInHome,
        ),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: IndexedStack(index: selectedIndex, children: _buildPages()),
      bottomNavigationBar: AnimatedBuilder(
        animation: chatController,
        builder: (context, child) => _buildNavigationBar(),
      ),
    );
  }

  Widget _buildNavigationBar() {
    final unread = chatController.totalUnread;

    return DecoratedBox(
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: AppColors.borderSoft)),
      ),
      child: NavigationBar(
        selectedIndex: selectedIndex,
        onDestinationSelected: (index) {
          if (index == selectedIndex) return;

          setState(() {
            _visitedTabs.add(index);
            selectedIndex = index;
          });
        },
        backgroundColor: AppColors.background,
        indicatorColor: AppColors.surfaceLight,
        elevation: 0,
        height: 68,
        labelBehavior: NavigationDestinationLabelBehavior.onlyShowSelected,
        destinations: [
          const NavigationDestination(
            icon: Icon(Icons.home_outlined),
            selectedIcon: Icon(Icons.home),
            label: 'Home',
          ),
          const NavigationDestination(
            icon: Icon(Icons.bolt_outlined),
            selectedIcon: Icon(Icons.bolt_rounded),
            label: 'Pulse',
          ),
          NavigationDestination(
            icon: _MessagesIcon(unread: unread, selected: false),
            selectedIcon: _MessagesIcon(unread: unread, selected: true),
            label: unread > 0 ? 'Messages ($unread)' : 'Messages',
          ),
          const NavigationDestination(
            icon: Icon(Icons.add_box_outlined),
            selectedIcon: Icon(Icons.add_box),
            label: 'Create',
          ),
          const NavigationDestination(
            icon: Icon(Icons.explore_outlined),
            selectedIcon: Icon(Icons.explore),
            label: 'Explore',
          ),
          const NavigationDestination(
            icon: Icon(Icons.person_outline),
            selectedIcon: Icon(Icons.person),
            label: 'Profile',
          ),
        ],
      ),
    );
  }
}

/// Messages icon with a red-dot style counter while there are unread chats.
class _MessagesIcon extends StatelessWidget {
  final int unread;
  final bool selected;

  const _MessagesIcon({required this.unread, required this.selected});

  @override
  Widget build(BuildContext context) {
    return Badge(
      isLabelVisible: unread > 0,
      backgroundColor: AppColors.like,
      textColor: Colors.white,
      label: Text(unread > 99 ? '99+' : '$unread'),
      child: Icon(selected ? Icons.chat_bubble : Icons.chat_bubble_outline),
    );
  }
}
