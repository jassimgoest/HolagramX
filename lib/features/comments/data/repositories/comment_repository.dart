import 'package:supabase_flutter/supabase_flutter.dart';

import '../../domain/entities/comment.dart';

class CommentRepository {
  final SupabaseClient client = Supabase.instance.client;

  String get currentUserId {
    final user = client.auth.currentUser;
    if (user == null) throw Exception('You must be logged in.');
    return user.id;
  }

  String _table(CommentKind kind) =>
      kind == CommentKind.post ? 'post_comments' : 'pulse_comments';

  String _targetColumn(CommentKind kind) =>
      kind == CommentKind.post ? 'post_id' : 'pulse_id';

  /// Newest first. Pass the last comment of the previous page as the cursor.
  Future<List<Comment>> fetchPage({
    required CommentKind kind,
    required String targetId,
    DateTime? beforeCreatedAt,
    String? beforeId,
    int limit = 20,
  }) async {
    final response = await client.rpc(
      'get_comments_page',
      params: {
        'p_kind': kind.name,
        'p_target_id': targetId,
        'p_before_created_at': beforeCreatedAt?.toUtc().toIso8601String(),
        'p_before_id': beforeId,
        'p_limit': limit.clamp(1, 50).toInt(),
      },
    );

    return (response as List)
        .map((row) => Comment.fromRow(Map<String, dynamic>.from(row as Map)))
        .toList(growable: false);
  }

  Future<Map<String, dynamic>?>? _profileFuture;

  /// The signed-in user's name and photo, loaded once and reused.
  Future<Map<String, dynamic>?> _myProfile() {
    return _profileFuture ??= client
        .from('profiles')
        .select('full_name, username, avatar_url')
        .eq('id', currentUserId)
        .maybeSingle();
  }

  Future<Comment> add({
    required CommentKind kind,
    required String targetId,
    required String body,
  }) async {
    final text = body.trim();

    if (text.isEmpty) throw Exception('Write a comment first.');
    if (text.length > 500) throw Exception('A comment can have 500 letters.');

    final row = await client
        .from(_table(kind))
        .insert({
          _targetColumn(kind): targetId,
          'user_id': currentUserId,
          'body': text,
        })
        .select('id, user_id, body, created_at')
        .single();

    Map<String, dynamic>? profile;
    try {
      profile = await _myProfile();
    } catch (_) {}

    return Comment.fromRow({...row, ...?profile});
  }

  Future<void> delete({
    required CommentKind kind,
    required String commentId,
  }) async {
    await client.from(_table(kind)).delete().eq('id', commentId);
  }
}
