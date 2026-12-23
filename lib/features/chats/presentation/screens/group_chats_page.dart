import 'dart:async';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:video_player/video_player.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../shared/utils/image_sizing.dart';
import '../../data/repositories/group_chat_repository.dart';
import '../../domain/entities/group_chat.dart';

class GroupChatsPage extends StatefulWidget {
  const GroupChatsPage({super.key});

  @override
  State<GroupChatsPage> createState() => _GroupChatsPageState();
}

class _GroupChatsPageState extends State<GroupChatsPage> {
  final GroupChatRepository _repository = GroupChatRepository();
  late Future<List<GroupSummary>> _groupsFuture;

  @override
  void initState() {
    super.initState();
    _groupsFuture = _repository.getGroups();
  }

  Future<void> _refresh() async {
    final future = _repository.getGroups();
    setState(() => _groupsFuture = future);
    await future;
  }

  Future<void> _createGroup() async {
    final created = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => const CreateGroupPage()),
    );
    if (created == true && mounted) _refresh();
  }

  void _openGroup(GroupSummary group) {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => GroupChatPage(group: group)),
    ).then((_) {
      if (mounted) _refresh();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'GROUP CHATS',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w800,
                letterSpacing: 1.2,
              ),
            ),
            SizedBox(height: 2),
            Text(
              'Talk together on HolagramX',
              style: TextStyle(
                fontSize: 11,
                color: AppColors.muted,
                fontWeight: FontWeight.normal,
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Create group',
            onPressed: _createGroup,
            icon: const Icon(Icons.group_add_rounded, color: AppColors.mint),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _createGroup,
        icon: const Icon(Icons.add),
        label: const Text('New group'),
      ),
      body: RefreshIndicator(
        color: AppColors.mint,
        onRefresh: _refresh,
        child: FutureBuilder<List<GroupSummary>>(
          future: _groupsFuture,
          builder: (context, snapshot) {
            if (snapshot.connectionState == ConnectionState.waiting) {
              return const Center(
                child: CircularProgressIndicator(color: AppColors.mint),
              );
            }
            if (snapshot.hasError) {
              return _GroupEmptyState(
                icon: Icons.wifi_off_rounded,
                title: 'Could not load groups',
                subtitle: 'Check your connection and pull to refresh.',
                action: TextButton(
                  onPressed: _refresh,
                  child: const Text('Try again'),
                ),
              );
            }
            final groups = snapshot.data ?? const <GroupSummary>[];
            if (groups.isEmpty) {
              return ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                children: const [
                  SizedBox(height: 150),
                  _GroupEmptyState(
                    icon: Icons.groups_2_outlined,
                    title: 'No group chats yet',
                    subtitle:
                        'Create a group and invite people who follow you back.',
                  ),
                ],
              );
            }
            return ListView.separated(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 100),
              itemCount: groups.length,
              separatorBuilder: (context, index) => const SizedBox(height: 8),
              itemBuilder: (context, index) {
                final group = groups[index];
                return Material(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(18),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(18),
                    onTap: () => _openGroup(group),
                    child: Padding(
                      padding: const EdgeInsets.all(13),
                      child: Row(
                        children: [
                          Container(
                            width: 52,
                            height: 52,
                            decoration: BoxDecoration(
                              color: AppColors.mint.withValues(alpha: .12),
                              borderRadius: BorderRadius.circular(17),
                              border: Border.all(
                                color: AppColors.mint.withValues(alpha: .22),
                              ),
                            ),
                            child: const Icon(
                              Icons.groups_rounded,
                              color: AppColors.mint,
                              size: 27,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  group.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: AppColors.ivory,
                                    fontWeight: FontWeight.w700,
                                    fontSize: 15,
                                  ),
                                ),
                                const SizedBox(height: 5),
                                Text(
                                  group.lastMessage,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: AppColors.muted,
                                    fontSize: 12,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  '${group.memberCount} members',
                                  style: const TextStyle(
                                    color: AppColors.textSecondary,
                                    fontSize: 10,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const Icon(
                            Icons.chevron_right_rounded,
                            color: AppColors.muted,
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            );
          },
        ),
      ),
    );
  }
}

class CreateGroupPage extends StatefulWidget {
  final String? existingGroupId;
  const CreateGroupPage({super.key, this.existingGroupId});

  @override
  State<CreateGroupPage> createState() => _CreateGroupPageState();
}

class _CreateGroupPageState extends State<CreateGroupPage> {
  final GroupChatRepository _repository = GroupChatRepository();
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _searchController = TextEditingController();
  final Set<String> _selectedIds = {};
  List<GroupCandidate> _candidates = [];
  bool _loading = true;
  bool _saving = false;
  String? _error;

  bool get _isAdding => widget.existingGroupId != null;

  @override
  void initState() {
    super.initState();
    _loadCandidates();
  }

  Future<void> _loadCandidates() async {
    try {
      final candidates = await _repository.getMutualFollowCandidates();
      if (!mounted) return;
      setState(() {
        _candidates = candidates;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.toString();
        _loading = false;
      });
    }
  }

  List<GroupCandidate> get _filteredCandidates {
    final query = _searchController.text.trim().toLowerCase();
    if (query.isEmpty) return _candidates;
    return _candidates
        .where(
          (candidate) =>
              candidate.name.toLowerCase().contains(query) ||
              candidate.username.toLowerCase().contains(query),
        )
        .toList();
  }

  Future<void> _submit() async {
    if (_saving) return;
    if (!_isAdding && _nameController.text.trim().length < 2) {
      setState(() => _error = 'Enter a group name (at least 2 characters).');
      return;
    }
    if (_selectedIds.isEmpty) {
      setState(() => _error = 'Select at least one person.');
      return;
    }

    setState(() {
      _saving = true;
      _error = null;
    });

    try {
      if (_isAdding) {
        await _repository.addMembers(
          widget.existingGroupId!,
          _selectedIds.toList(),
        );
      } else {
        await _repository.createGroup(
          _nameController.text,
          _selectedIds.toList(),
        );
      }
      if (!mounted) return;
      Navigator.pop(context, true);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.toString();
        _saving = false;
      });
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final candidates = _filteredCandidates;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          _isAdding ? 'ADD MEMBERS' : 'CREATE GROUP',
          style: const TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w800,
            letterSpacing: 1,
          ),
        ),
      ),
      body: Column(
        children: [
          if (!_isAdding)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: TextField(
                controller: _nameController,
                maxLength: 60,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(
                  labelText: 'Group name',
                  hintText: 'e.g. Weekend Crew',
                  prefixIcon: Icon(Icons.groups_rounded, color: AppColors.mint),
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: TextField(
              controller: _searchController,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                hintText: 'Search mutual followers',
                prefixIcon: Icon(Icons.search_rounded),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 4),
            child: Row(
              children: [
                const Expanded(
                  child: Text(
                    'Only mutual followers appear here.',
                    style: TextStyle(color: AppColors.muted, fontSize: 12),
                  ),
                ),
                Text(
                  '${_selectedIds.length} selected',
                  style: const TextStyle(
                    color: AppColors.mint,
                    fontWeight: FontWeight.w700,
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              child: Text(
                _error!,
                style: const TextStyle(color: AppColors.error, fontSize: 12),
              ),
            ),
          Expanded(
            child: _loading
                ? const Center(
                    child: CircularProgressIndicator(color: AppColors.mint),
                  )
                : _error != null && _candidates.isEmpty
                ? _GroupEmptyState(
                    icon: Icons.wifi_off_rounded,
                    title: 'Could not load people',
                    subtitle: _error!,
                    action: TextButton(
                      onPressed: () {
                        setState(() {
                          _loading = true;
                          _error = null;
                        });
                        _loadCandidates();
                      },
                      child: const Text('Retry'),
                    ),
                  )
                : candidates.isEmpty
                ? const _GroupEmptyState(
                    icon: Icons.people_outline,
                    title: 'No eligible people',
                    subtitle: 'You need a mutual follow before adding someone.',
                  )
                : ListView.builder(
                    itemCount: candidates.length,
                    itemBuilder: (context, index) {
                      final person = candidates[index];
                      final selected = _selectedIds.contains(person.id);
                      return ListTile(
                        leading: _PersonAvatar(person: person),
                        title: Text(
                          person.name,
                          style: const TextStyle(
                            color: AppColors.ivory,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        subtitle: Text(
                          '@${person.username}',
                          style: const TextStyle(
                            color: AppColors.muted,
                            fontSize: 12,
                          ),
                        ),
                        trailing: Checkbox(
                          value: selected,
                          activeColor: AppColors.mint,
                          checkColor: AppColors.background,
                          onChanged: _saving
                              ? null
                              : (value) {
                                  setState(() {
                                    if (value == true) {
                                      _selectedIds.add(person.id);
                                    } else {
                                      _selectedIds.remove(person.id);
                                    }
                                  });
                                },
                        ),
                        onTap: _saving
                            ? null
                            : () {
                                setState(() {
                                  if (selected) {
                                    _selectedIds.remove(person.id);
                                  } else {
                                    _selectedIds.add(person.id);
                                  }
                                });
                              },
                      );
                    },
                  ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: _saving ? null : _submit,
                  icon: _saving
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: AppColors.background,
                          ),
                        )
                      : Icon(
                          _isAdding
                              ? Icons.person_add_alt_1_rounded
                              : Icons.group_add_rounded,
                        ),
                  label: Text(
                    _saving
                        ? 'Please wait…'
                        : _isAdding
                        ? 'Add selected members'
                        : 'Create group',
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class GroupChatPage extends StatefulWidget {
  final GroupSummary group;
  const GroupChatPage({super.key, required this.group});

  @override
  State<GroupChatPage> createState() => _GroupChatPageState();
}

class _GroupChatPageState extends State<GroupChatPage> {
  final GroupChatRepository _repository = GroupChatRepository();
  final TextEditingController _messageController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  final ImagePicker _picker = ImagePicker();

  final List<GroupChatMessage> _messages = [];
  RealtimeChannel? _channel;
  bool _loading = true;
  bool _sending = false;
  bool _loadingOlder = false;
  bool _hasMoreOlder = false;
  bool _refreshingMessages = false;
  bool _refreshRequested = false;
  bool _refreshShouldScroll = false;
  int _memberCount = 0;
  bool _disposed = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _memberCount = widget.group.memberCount;
    _scrollController.addListener(_onScroll);
    _loadMessages(scroll: true);
    _subscribe();
  }

  Future<void> _loadMessages({bool scroll = false}) async {
    if (_refreshingMessages) {
      _refreshRequested = true;
      _refreshShouldScroll = _refreshShouldScroll || scroll;
      return;
    }
    _refreshingMessages = true;
    try {
      final messages = await _repository.getMessages(widget.group.id);
      if (_disposed) return;
      final byId = <String, GroupChatMessage>{
        for (final message in _messages) message.id: message,
        for (final message in messages) message.id: message,
      };
      final merged = byId.values.toList()
        ..sort((a, b) {
          final byTime = a.createdAt.compareTo(b.createdAt);
          return byTime != 0 ? byTime : a.id.compareTo(b.id);
        });
      setState(() {
        _messages
          ..clear()
          ..addAll(merged);
        _hasMoreOlder = messages.length == 60;
        _loading = false;
        _error = null;
      });
      if (scroll) _scrollBottom();
    } catch (error) {
      if (_disposed) return;
      setState(() {
        _loading = false;
        _error = error.toString();
      });
    } finally {
      _refreshingMessages = false;
      if (_refreshRequested && !_disposed) {
        final shouldScroll = _refreshShouldScroll;
        _refreshRequested = false;
        _refreshShouldScroll = false;
        unawaited(_loadMessages(scroll: shouldScroll));
      }
    }
  }

  void _onScroll() {
    if (_disposed ||
        !_scrollController.hasClients ||
        _scrollController.position.pixels > 120 ||
        !_hasMoreOlder ||
        _loadingOlder) {
      return;
    }
    _loadOlderMessages();
  }

  Future<void> _loadOlderMessages() async {
    if (_messages.isEmpty || _loadingOlder) return;
    final messenger = ScaffoldMessenger.of(context);
    final oldPixels = _scrollController.position.pixels;
    final oldMaxExtent = _scrollController.position.maxScrollExtent;
    setState(() => _loadingOlder = true);
    try {
      final fetched = await _repository.getMessages(
        widget.group.id,
        beforeMessage: _messages.first,
      );
      if (_disposed) return;
      final known = _messages.map((message) => message.id).toSet();
      final older = fetched.where((message) => known.add(message.id)).toList();
      setState(() {
        _messages.insertAll(0, older);
        _hasMoreOlder = fetched.length == 60 && older.isNotEmpty;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_disposed || !_scrollController.hasClients) return;
        final addedExtent =
            _scrollController.position.maxScrollExtent - oldMaxExtent;
        if (addedExtent > 0) {
          _scrollController.jumpTo(
            (oldPixels + addedExtent)
                .clamp(0.0, _scrollController.position.maxScrollExtent)
                .toDouble(),
          );
        }
      });
    } catch (error) {
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(content: Text('Could not load older messages: $error')),
      );
    } finally {
      if (!_disposed) setState(() => _loadingOlder = false);
    }
  }

  void _subscribe() {
    _channel = Supabase.instance.client
        .channel('group-chat-${widget.group.id}-${_repository.currentUserId}')
        .onPostgresChanges(
          event: PostgresChangeEvent.insert,
          schema: 'public',
          table: 'chat_group_messages',
          callback: (payload) {
            if (payload.newRecord['group_id'] == widget.group.id) {
              final shouldScroll =
                  !_scrollController.hasClients ||
                  (_scrollController.position.maxScrollExtent -
                          _scrollController.position.pixels <
                      120);
              unawaited(_loadMessages(scroll: shouldScroll));
            }
          },
        )
        .subscribe();
  }

  Future<void> _sendText() async {
    final text = _messageController.text.trim();
    if (text.isEmpty || _sending) return;
    _messageController.clear();
    setState(() => _sending = true);
    try {
      await _repository.sendText(widget.group.id, text);
      await _loadMessages(scroll: true);
    } catch (error) {
      if (!mounted) return;
      _messageController.text = text;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Message could not be sent: $error')),
      );
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _sendMedia(String type) async {
    if (_sending) return;
    try {
      final file = type == 'image'
          ? await _picker.pickImage(
              source: ImageSource.gallery,
              imageQuality: 90,
              maxWidth: 2048,
              maxHeight: 2048,
            )
          : await _picker.pickVideo(
              source: ImageSource.gallery,
              maxDuration: const Duration(minutes: 5),
            );
      if (file == null || !mounted) return;
      setState(() => _sending = true);
      await _repository.sendMedia(widget.group.id, file, type);
      await _loadMessages(scroll: true);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Media could not be sent: $error')),
      );
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  void _scrollBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_disposed && _scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
        );
      }
    });
  }

  Future<void> _manageMembers() async {
    final added = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => CreateGroupPage(existingGroupId: widget.group.id),
      ),
    );
    if (added == true && mounted) {
      try {
        final groups = await _repository.getGroups();
        final updated = groups.where((group) => group.id == widget.group.id);
        if (updated.isNotEmpty && mounted) {
          setState(() => _memberCount = updated.first.memberCount);
        }
      } catch (_) {}
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('Members added.')));
      }
    }
  }

  Future<void> _leaveGroup() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: const Text(
          'Leave group?',
          style: TextStyle(color: AppColors.ivory),
        ),
        content: const Text(
          'You will no longer receive messages from this group.',
          style: TextStyle(color: AppColors.muted),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Leave'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await _repository.leaveGroup(widget.group.id);
      if (mounted) Navigator.pop(context);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not leave group: $error')),
        );
      }
    }
  }

  Widget _messageMedia(GroupChatMessage message) {
    final path = message.mediaPath;
    if (path == null) return const SizedBox.shrink();
    return FutureBuilder<String>(
      future: _repository.getMediaUrl(path),
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Container(
            width: 220,
            height: 124,
            decoration: BoxDecoration(
              color: AppColors.surfaceLight,
              borderRadius: BorderRadius.circular(14),
            ),
            child: const Center(
              child: Icon(Icons.broken_image_outlined, color: AppColors.muted),
            ),
          );
        }
        if (!snapshot.hasData) {
          return Container(
            width: 220,
            height: 165,
            decoration: BoxDecoration(
              color: AppColors.surfaceLight,
              borderRadius: BorderRadius.circular(14),
            ),
            child: const Center(
              child: CircularProgressIndicator(
                color: AppColors.mint,
                strokeWidth: 2,
              ),
            ),
          );
        }
        if (message.messageType == 'video') {
          return _GroupVideoPlayer(url: snapshot.data!);
        }
        return ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: Image.network(
            snapshot.data!,
            width: 220,
            height: 165,
            fit: BoxFit.cover,
            cacheWidth: imageCacheWidth(context, 220),
            filterQuality: FilterQuality.medium,
            errorBuilder: (context, error, stackTrace) => const SizedBox(
              width: 220,
              height: 120,
              child: Center(
                child: Icon(
                  Icons.broken_image_outlined,
                  color: AppColors.muted,
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  @override
  void dispose() {
    _disposed = true;
    _messageController.dispose();
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    if (_channel != null) {
      Supabase.instance.client.removeChannel(_channel!);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.group.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
            ),
            Text(
              '$_memberCount members',
              style: const TextStyle(
                fontSize: 11,
                color: AppColors.muted,
                fontWeight: FontWeight.normal,
              ),
            ),
          ],
        ),
        actions: [
          if (widget.group.myRole == 'owner')
            IconButton(
              tooltip: 'Add members',
              onPressed: _manageMembers,
              icon: const Icon(
                Icons.person_add_alt_1_rounded,
                color: AppColors.mint,
              ),
            ),
          PopupMenuButton<String>(
            onSelected: (value) {
              if (value == 'leave') _leaveGroup();
              if (value == 'members') _showMembers();
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'members', child: Text('View members')),
              PopupMenuItem(value: 'leave', child: Text('Leave group')),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: _loading
                ? const Center(
                    child: CircularProgressIndicator(color: AppColors.mint),
                  )
                : _error != null && _messages.isEmpty
                ? _GroupEmptyState(
                    icon: Icons.wifi_off_rounded,
                    title: 'Could not load messages',
                    subtitle: _error!,
                    action: TextButton(
                      onPressed: _loadMessages,
                      child: const Text('Retry'),
                    ),
                  )
                : _messages.isEmpty
                ? const _GroupEmptyState(
                    icon: Icons.forum_outlined,
                    title: 'Start the conversation',
                    subtitle: 'Send the first message to your group.',
                  )
                : Stack(
                    children: [
                      ListView.builder(
                        controller: _scrollController,
                        padding: const EdgeInsets.fromLTRB(12, 16, 12, 16),
                        itemCount: _messages.length,
                        itemBuilder: (context, index) =>
                            _messageBubble(_messages[index]),
                      ),
                      if (_loadingOlder)
                        const Positioned(
                          top: 8,
                          left: 0,
                          right: 0,
                          child: Center(
                            child: SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: AppColors.mint,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
          ),
          SafeArea(
            top: false,
            child: Container(
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
              decoration: const BoxDecoration(
                color: AppColors.backgroundDeep,
                border: Border(top: BorderSide(color: AppColors.borderSoft)),
              ),
              child: Row(
                children: [
                  PopupMenuButton<String>(
                    enabled: !_sending,
                    icon: const Icon(
                      Icons.add_circle_outline_rounded,
                      color: AppColors.mint,
                    ),
                    onSelected: _sendMedia,
                    itemBuilder: (_) => const [
                      PopupMenuItem(value: 'image', child: Text('Photo')),
                      PopupMenuItem(value: 'video', child: Text('Video')),
                    ],
                  ),
                  Expanded(
                    child: TextField(
                      controller: _messageController,
                      minLines: 1,
                      maxLines: 5,
                      maxLength: 10000,
                      buildCounter: (
                        _, {
                        required currentLength,
                        required isFocused,
                        maxLength,
                      }) => null,
                      textCapitalization: TextCapitalization.sentences,
                      onSubmitted: (_) => _sendText(),
                      decoration: InputDecoration(
                        hintText: 'Message ${widget.group.name}…',
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 15,
                          vertical: 12,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(22),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filled(
                    onPressed: _sending ? null : _sendText,
                    style: IconButton.styleFrom(
                      backgroundColor: AppColors.mint,
                      foregroundColor: AppColors.background,
                    ),
                    icon: _sending
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: AppColors.background,
                            ),
                          )
                        : const Icon(Icons.send_rounded),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _messageBubble(GroupChatMessage message) {
    final mine = message.isMe;
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 300),
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: mine
              ? AppColors.mint.withValues(alpha: .16)
              : AppColors.surface,
          borderRadius: BorderRadius.only(
            topLeft: const Radius.circular(16),
            topRight: const Radius.circular(16),
            bottomLeft: Radius.circular(mine ? 16 : 4),
            bottomRight: Radius.circular(mine ? 4 : 16),
          ),
          border: Border.all(
            color: mine
                ? AppColors.mint.withValues(alpha: .2)
                : AppColors.borderSoft,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (!mine)
              Padding(
                padding: const EdgeInsets.only(bottom: 5),
                child: Text(
                  message.senderName,
                  style: const TextStyle(
                    color: AppColors.mint,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            if (message.messageType == 'text')
              Text(
                message.content,
                style: const TextStyle(
                  color: AppColors.ivory,
                  fontSize: 14,
                  height: 1.35,
                ),
              )
            else
              _messageMedia(message),
            const SizedBox(height: 4),
            Align(
              alignment: Alignment.bottomRight,
              child: Text(
                TimeOfDay.fromDateTime(message.createdAt).format(context),
                style: const TextStyle(
                  color: AppColors.textSecondary,
                  fontSize: 9,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showMembers() async {
    try {
      final members = await _repository.getMembers(widget.group.id);
      if (!mounted) return;
      showModalBottomSheet<void>(
        context: context,
        backgroundColor: AppColors.surface,
        showDragHandle: true,
        builder: (context) => SafeArea(
          child: SizedBox(
            height: 420,
            child: Column(
              children: [
                const Padding(
                  padding: EdgeInsets.all(16),
                  child: Text(
                    'GROUP MEMBERS',
                    style: TextStyle(
                      color: AppColors.ivory,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 1,
                    ),
                  ),
                ),
                Expanded(
                  child: ListView.builder(
                    itemCount: members.length,
                    itemBuilder: (_, index) {
                      final member = members[index];
                      return ListTile(
                        leading: _PersonAvatar(person: member, size: 22),
                        title: Text(
                          member.name,
                          style: const TextStyle(color: AppColors.ivory),
                        ),
                        subtitle: Text(
                          '@${member.username}',
                          style: const TextStyle(color: AppColors.muted),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not load members: $error')),
        );
      }
    }
  }
}

class _PersonAvatar extends StatelessWidget {
  final GroupCandidate person;
  final double size;
  const _PersonAvatar({required this.person, this.size = 24});

  @override
  Widget build(BuildContext context) {
    final url = person.avatarUrl;
    return CircleAvatar(
      radius: size,
      backgroundColor: AppColors.surfaceLight,
      backgroundImage: url != null && url.isNotEmpty ? NetworkImage(url) : null,
      child: url == null || url.isEmpty
          ? Text(
              person.name.isNotEmpty ? person.name[0].toUpperCase() : '?',
              style: TextStyle(
                color: AppColors.mint,
                fontSize: size * .8,
                fontWeight: FontWeight.bold,
              ),
            )
          : null,
    );
  }
}

class _GroupEmptyState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final Widget? action;

  const _GroupEmptyState({
    required this.icon,
    required this.title,
    required this.subtitle,
    this.action,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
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
            const SizedBox(height: 16),
            Text(
              title,
              textAlign: TextAlign.center,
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
            ?action,
          ],
        ),
      ),
    );
  }
}

class _GroupVideoPlayer extends StatefulWidget {
  final String url;
  const _GroupVideoPlayer({required this.url});

  @override
  State<_GroupVideoPlayer> createState() => _GroupVideoPlayerState();
}

class _GroupVideoPlayerState extends State<_GroupVideoPlayer> {
  late final VideoPlayerController _controller;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _controller = VideoPlayerController.networkUrl(Uri.parse(widget.url))
      ..initialize()
          .then((_) {
            if (mounted) setState(() {});
          })
          .catchError((_) {
            if (mounted) setState(() => _failed = true);
          });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_failed) {
      return Container(
        width: 220,
        height: 124,
        decoration: BoxDecoration(
          color: AppColors.surfaceLight,
          borderRadius: BorderRadius.circular(14),
        ),
        child: const Center(
          child: Icon(Icons.broken_image_outlined, color: AppColors.muted),
        ),
      );
    }
    if (!_controller.value.isInitialized) {
      return Container(
        width: 220,
        height: 124,
        decoration: BoxDecoration(
          color: AppColors.surfaceLight,
          borderRadius: BorderRadius.circular(14),
        ),
        child: const Center(
          child: CircularProgressIndicator(
            color: AppColors.mint,
            strokeWidth: 2,
          ),
        ),
      );
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: SizedBox(
        width: 220,
        child: AspectRatio(
          aspectRatio: _controller.value.aspectRatio,
          child: Stack(
            alignment: Alignment.center,
            children: [
              VideoPlayer(_controller),
              IconButton.filled(
                onPressed: () {
                  setState(() {
                    _controller.value.isPlaying
                        ? _controller.pause()
                        : _controller.play();
                  });
                },
                style: IconButton.styleFrom(
                  backgroundColor: Colors.black54,
                  foregroundColor: AppColors.ivory,
                ),
                icon: Icon(
                  _controller.value.isPlaying
                      ? Icons.pause_rounded
                      : Icons.play_arrow_rounded,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
