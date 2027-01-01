import 'dart:async';

import 'package:flutter/material.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../shared/services/media_cache.dart';
import '../../domain/entities/chat_contact.dart';
import '../controllers/chat_controller.dart';
import 'chat_page.dart';
import 'group_chats_page.dart';

class ChatsPage extends StatefulWidget {
  final ChatController controller;

  const ChatsPage({super.key, required this.controller});

  @override
  State<ChatsPage> createState() => _ChatsPageState();
}

class _ChatsPageState extends State<ChatsPage> {
  final TextEditingController searchController = TextEditingController();
  final Set<String> _openingUsers = <String>{};

  Timer? _searchDebounce;

  bool isSearching = false;
  bool isLoadingSearch = false;

  String searchQuery = '';
  String? searchError;

  int _searchRequestId = 0;

  List<ChatContact> searchResults = [];

  String _formatTime(BuildContext context, DateTime date) {
    final now = DateTime.now();
    final localDate = date.toLocal();

    if (localDate.year == now.year &&
        localDate.month == now.month &&
        localDate.day == now.day) {
      return TimeOfDay.fromDateTime(localDate).format(context);
    }

    final yesterday = DateTime(
      now.year,
      now.month,
      now.day,
    ).subtract(const Duration(days: 1));

    if (localDate.year == yesterday.year &&
        localDate.month == yesterday.month &&
        localDate.day == yesterday.day) {
      return 'Yesterday';
    }

    return '${localDate.day}/${localDate.month}';
  }

  void _searchUsers(String value) {
    final query = value.trim();

    _searchDebounce?.cancel();

    final requestId = ++_searchRequestId;

    setState(() {
      searchQuery = query;
      searchError = null;

      if (query.isEmpty) {
        searchResults = [];
        isLoadingSearch = false;
      } else {
        isLoadingSearch = true;
      }
    });

    if (query.isEmpty) return;

    _searchDebounce = Timer(const Duration(milliseconds: 350), () async {
      try {
        final results = await widget.controller.searchUsers(query);

        if (!mounted ||
            requestId != _searchRequestId ||
            searchController.text.trim() != query) {
          return;
        }

        setState(() {
          searchResults = results;
          isLoadingSearch = false;
        });
      } catch (_) {
        if (!mounted || requestId != _searchRequestId) return;

        setState(() {
          searchResults = [];
          searchError = 'Search failed. Please try again.';
          isLoadingSearch = false;
        });
      }
    });
  }

  void _toggleSearch() {
    _searchDebounce?.cancel();
    _searchRequestId++;

    setState(() {
      isSearching = !isSearching;
      searchController.clear();
      searchQuery = '';
      searchResults = [];
      searchError = null;
      isLoadingSearch = false;
    });
  }

  Future<void> _openContact(ChatContact contact) async {
    if (_openingUsers.contains(contact.id)) return;

    setState(() {
      _openingUsers.add(contact.id);
    });

    try {
      var conversationContact = contact;

      if (contact.conversationId == null) {
        conversationContact = await widget.controller.startConversation(
          contact.id,
        );
      }

      final conversationId = conversationContact.conversationId;

      if (conversationId == null || conversationId.isEmpty) {
        throw Exception('Could not create conversation.');
      }

      await widget.controller.openConversation(conversationId);

      if (!mounted) return;

      await Navigator.push(
        context,
        MaterialPageRoute<void>(
          builder: (_) => ChatPage(
            contact: conversationContact,
            controller: widget.controller,
          ),
        ),
      );
    } catch (error) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Could not open conversation: $error'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } finally {
      if (mounted) {
        setState(() {
          _openingUsers.remove(contact.id);
        });
      }
    }
  }

  Widget _avatar(ChatContact contact, {double radius = 27}) {
    final imageUrl = contact.avatarUrl;

    return CircleAvatar(
      radius: radius,
      backgroundColor: AppColors.surfaceLight,
      child: ClipOval(
        child: imageUrl != null && imageUrl.isNotEmpty
            ? Image(
                image: MediaCache.imageProvider(imageUrl, scope: 'avatar'),
                width: radius * 2,
                height: radius * 2,
                fit: BoxFit.cover,
                gaplessPlayback: true,
                errorBuilder: (context, error, stackTrace) =>
                    _avatarFallback(contact, radius),
              )
            : _avatarFallback(contact, radius),
      ),
    );
  }

  Widget _avatarFallback(ChatContact contact, double radius) {
    return SizedBox(
      width: radius * 2,
      height: radius * 2,
      child: Center(
        child: Text(
          contact.name.isNotEmpty ? contact.name[0].toUpperCase() : '?',
          style: TextStyle(
            color: AppColors.mint,
            fontSize: radius * .72,
            fontWeight: FontWeight.bold,
          ),
        ),
      ),
    );
  }

  Widget _contactTile(
    BuildContext context,
    ChatContact contact, {
    bool searchResult = false,
  }) {
    final isOpening = _openingUsers.contains(contact.id);

    final preview = contact.lastMessage.isNotEmpty
        ? contact.lastMessage
        : '@${contact.username}';

    // Someone wrote to me and I have not opened the chat yet.
    final hasUnread = !searchResult && contact.unreadCount > 0;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
      child: Material(
        color: hasUnread
            ? AppColors.surfaceLight
            : AppColors.surface.withValues(alpha: .72),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(
            color: hasUnread
                ? AppColors.mint.withValues(alpha: .5)
                : Colors.transparent,
          ),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: isOpening ? null : () => _openContact(contact),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 12),
            child: Row(
              children: [
                _avatar(contact, radius: 27),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          if (hasUnread) ...[
                            Container(
                              width: 9,
                              height: 9,
                              decoration: const BoxDecoration(
                                color: AppColors.mint,
                                shape: BoxShape.circle,
                              ),
                            ),
                            const SizedBox(width: 7),
                          ],
                          Flexible(
                            child: Text(
                              contact.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: AppColors.ivory,
                                fontWeight: hasUnread
                                    ? FontWeight.w900
                                    : FontWeight.w700,
                                fontSize: 15,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 5),
                      Text(
                        preview,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: hasUnread ? AppColors.ivory : AppColors.muted,
                          fontWeight: hasUnread
                              ? FontWeight.w600
                              : FontWeight.w400,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                if (isOpening)
                  const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: AppColors.mint,
                    ),
                  )
                else if (searchResult)
                  const Icon(
                    Icons.arrow_forward_ios_rounded,
                    size: 15,
                    color: AppColors.mint,
                  )
                else
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        _formatTime(context, contact.lastMessageAt),
                        style: TextStyle(
                          color: hasUnread
                              ? AppColors.mint
                              : AppColors.textSecondary,
                          fontWeight: hasUnread
                              ? FontWeight.w700
                              : FontWeight.w400,
                          fontSize: 10,
                        ),
                      ),
                      const SizedBox(height: 7),
                      if (contact.unreadCount > 0)
                        Container(
                          constraints: const BoxConstraints(minWidth: 19),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 3,
                          ),
                          decoration: const BoxDecoration(
                            color: AppColors.mint,
                            shape: BoxShape.circle,
                          ),
                          child: Text(
                            '${contact.unreadCount}',
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              color: AppColors.background,
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                    ],
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _emptyState({
    required IconData icon,
    required String title,
    required String subtitle,
  }) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 68,
              height: 68,
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(22),
              ),
              child: Icon(icon, color: AppColors.mint, size: 30),
            ),
            const SizedBox(height: 17),
            Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: AppColors.ivory,
                fontSize: 17,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 7),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: AppColors.muted,
                fontSize: 13,
                height: 1.5,
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 20,
        title: isSearching
            ? TextField(
                controller: searchController,
                autofocus: true,
                onChanged: _searchUsers,
                style: const TextStyle(color: AppColors.ivory),
                decoration: const InputDecoration(
                  hintText: 'Search by name or username',
                  border: InputBorder.none,
                  filled: false,
                  isDense: true,
                ),
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'MESSAGES',
                    style: TextStyle(
                      color: AppColors.ivory,
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 1.5,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Your conversations',
                    style: TextStyle(
                      color: AppColors.muted,
                      fontSize: 11,
                      fontWeight: FontWeight.normal,
                    ),
                  ),
                ],
              ),
        actions: [
          if (!isSearching)
            IconButton(
              tooltip: 'Group chats',
              onPressed: () {
                Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => const GroupChatsPage(),
                  ),
                );
              },
              icon: const Icon(Icons.groups_2_outlined, color: AppColors.mint),
            ),
          IconButton(
            tooltip: isSearching ? 'Close search' : 'Search people',
            onPressed: _toggleSearch,
            icon: Icon(
              isSearching ? Icons.close_rounded : Icons.search_rounded,
              color: AppColors.mint,
            ),
          ),
          const SizedBox(width: 6),
        ],
      ),
      body: AnimatedBuilder(
        animation: widget.controller,
        builder: (context, child) {
          if (widget.controller.isLoading && !isSearching) {
            return const Center(
              child: CircularProgressIndicator(color: AppColors.mint),
            );
          }

          if (isSearching) {
            if (isLoadingSearch) {
              return const Center(
                child: CircularProgressIndicator(color: AppColors.mint),
              );
            }

            if (searchError != null) {
              return _emptyState(
                icon: Icons.wifi_off_rounded,
                title: 'Could not search',
                subtitle: searchError!,
              );
            }

            if (searchQuery.isEmpty) {
              return _emptyState(
                icon: Icons.person_search_rounded,
                title: 'Find someone',
                subtitle:
                    'Search by a person’s name or username to start a chat.',
              );
            }

            if (searchResults.isEmpty) {
              return _emptyState(
                icon: Icons.search_off_rounded,
                title: 'No users found',
                subtitle: 'Try another name or username.',
              );
            }

            return ListView.builder(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: const EdgeInsets.only(top: 12, bottom: 24),
              itemCount: searchResults.length,
              itemBuilder: (context, index) {
                return _contactTile(
                  context,
                  searchResults[index],
                  searchResult: true,
                );
              },
            );
          }

          final contacts = widget.controller.contacts;

          if (contacts.isEmpty) {
            return _emptyState(
              icon: Icons.forum_outlined,
              title: 'No conversations yet',
              subtitle: 'Search for someone and start your first conversation.',
            );
          }

          return ListView.builder(
            padding: const EdgeInsets.only(top: 10, bottom: 24),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            itemCount: contacts.length,
            itemBuilder: (context, index) {
              return _contactTile(context, contacts[index]);
            },
          );
        },
      ),
    );
  }
}
