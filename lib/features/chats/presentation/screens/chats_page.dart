import 'package:flutter/material.dart';

import '../../../../core/theme/app_colors.dart';
import '../../domain/entities/chat_contact.dart';
import '../controllers/chat_controller.dart';
import 'chat_page.dart';

class ChatsPage extends StatefulWidget {
  final ChatController controller;

  const ChatsPage({super.key, required this.controller});

  @override
  State<ChatsPage> createState() => _ChatsPageState();
}

class _ChatsPageState extends State<ChatsPage> {
  final TextEditingController searchController = TextEditingController();

  bool isSearching = false;
  bool isLoadingSearch = false;

  String searchQuery = '';
  List<ChatContact> searchResults = [];

  String _formatTime(BuildContext context, DateTime date) {
    final now = DateTime.now();

    if (date.year == now.year &&
        date.month == now.month &&
        date.day == now.day) {
      return TimeOfDay.fromDateTime(date).format(context);
    }

    if (now.difference(date).inDays == 1) {
      return 'Yesterday';
    }

    return '${date.day}/${date.month}';
  }

  Future<void> _searchUsers(String value) async {
    final query = value.trim();

    setState(() {
      searchQuery = query;
    });

    if (query.isEmpty) {
      setState(() {
        searchResults = [];
        isLoadingSearch = false;
      });
      return;
    }

    setState(() {
      isLoadingSearch = true;
    });

    final results = await widget.controller.searchUsers(query);

    if (!mounted || searchController.text.trim() != query) {
      return;
    }

    setState(() {
      searchResults = results;
      isLoadingSearch = false;
    });
  }

  void _toggleSearch() {
    setState(() {
      isSearching = !isSearching;

      if (!isSearching) {
        searchController.clear();
        searchQuery = '';
        searchResults = [];
        isLoadingSearch = false;
      }
    });
  }

  Future<void> _openContact(ChatContact contact) async {
    try {
      ChatContact conversationContact = contact;

      if (contact.conversationId == null) {
        conversationContact = await widget.controller.startConversation(
          contact.id,
        );
      }

      final conversationId = conversationContact.conversationId;

      if (conversationId == null) {
        throw Exception('Could not create conversation.');
      }

      await widget.controller.openConversation(conversationId);

      if (!mounted) return;

      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => ChatPage(
            contact: conversationContact,
            controller: widget.controller,
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not open conversation: $e')),
      );
    }
  }

  Widget _avatar(ChatContact contact) {
    final imageUrl = contact.avatarUrl;

    return CircleAvatar(
      radius: 27,
      backgroundColor: AppColors.surfaceLight,
      backgroundImage: imageUrl != null && imageUrl.isNotEmpty
          ? NetworkImage(imageUrl)
          : null,
      child: imageUrl == null || imageUrl.isEmpty
          ? Text(
              contact.name.isNotEmpty ? contact.name[0].toUpperCase() : '?',
              style: const TextStyle(
                color: AppColors.mint,
                fontSize: 20,
                fontWeight: FontWeight.bold,
              ),
            )
          : null,
    );
  }

  Widget _buildContact(BuildContext context, ChatContact contact) {
    final time = _formatTime(context, contact.lastMessageAt);

    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
      leading: _avatar(contact),
      title: Text(
        contact.name,
        style: const TextStyle(
          color: AppColors.ivory,
          fontWeight: FontWeight.bold,
        ),
      ),
      subtitle: Padding(
        padding: const EdgeInsets.only(top: 5),
        child: Text(
          contact.lastMessage.isEmpty
              ? '@${contact.username}'
              : contact.lastMessage,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(color: AppColors.muted),
        ),
      ),
      trailing: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Text(
            time,
            style: const TextStyle(color: AppColors.muted, fontSize: 11),
          ),
          const SizedBox(height: 6),
          if (contact.unreadCount > 0)
            Container(
              padding: const EdgeInsets.all(6),
              decoration: const BoxDecoration(
                color: AppColors.mint,
                shape: BoxShape.circle,
              ),
              child: Text(
                '${contact.unreadCount}',
                style: const TextStyle(
                  color: AppColors.background,
                  fontSize: 10,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
        ],
      ),
      onTap: () => _openContact(contact),
    );
  }

  @override
  void dispose() {
    searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: isSearching
            ? TextField(
                controller: searchController,
                autofocus: true,
                style: const TextStyle(color: AppColors.ivory),
                decoration: const InputDecoration(
                  hintText: 'Search people...',
                  border: InputBorder.none,
                  filled: false,
                ),
                onChanged: _searchUsers,
              )
            : const Text(
                'HOLAGRAMX',
                style: TextStyle(fontWeight: FontWeight.bold, letterSpacing: 2),
              ),
        actions: [
          IconButton(
            onPressed: _toggleSearch,
            icon: Icon(isSearching ? Icons.close : Icons.search),
          ),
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

            if (searchQuery.isEmpty) {
              return const Center(
                child: Text(
                  'Search by name or username',
                  style: TextStyle(color: AppColors.muted),
                ),
              );
            }

            if (searchResults.isEmpty) {
              return const Center(
                child: Text(
                  'No users found',
                  style: TextStyle(color: AppColors.muted),
                ),
              );
            }

            return ListView.builder(
              itemCount: searchResults.length,
              itemBuilder: (context, index) {
                final user = searchResults[index];

                return ListTile(
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 8,
                  ),
                  leading: _avatar(user),
                  title: Text(
                    user.name,
                    style: const TextStyle(
                      color: AppColors.ivory,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  subtitle: Text(
                    '@${user.username}',
                    style: const TextStyle(color: AppColors.muted),
                  ),
                  trailing: const Icon(
                    Icons.chat_bubble_outline,
                    color: AppColors.mint,
                  ),
                  onTap: () => _openContact(user),
                );
              },
            );
          }

          final contacts = widget.controller.contacts;

          if (contacts.isEmpty) {
            return const Center(
              child: Text(
                'No conversations yet. Search for people to start chatting.',
                textAlign: TextAlign.center,
                style: TextStyle(color: AppColors.muted, fontSize: 15),
              ),
            );
          }

          return ListView.builder(
            itemCount: contacts.length,
            itemBuilder: (context, index) {
              return _buildContact(context, contacts[index]);
            },
          );
        },
      ),
    );
  }
}
