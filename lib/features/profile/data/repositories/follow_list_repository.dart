import 'package:supabase_flutter/supabase_flutter.dart';

import '../../domain/entities/follow_list_user.dart';

enum FollowListKind { followers, following }

class FollowListRepository {
  final SupabaseClient client = Supabase.instance.client;

  /// Whether the signed-in user may see this profile's content and lists.
  /// Private accounts only show them to the owner and accepted followers.
  Future<bool> canViewList(String profileId) async {
    final result = await client.rpc(
      'can_view_profile_content',
      params: {'p_profile_id': profileId},
    );

    return result as bool? ?? false;
  }

  Future<List<FollowListUser>> fetchPage({
    required String profileId,
    required FollowListKind kind,
    int offset = 0,
    int limit = 30,
  }) async {
    final response = await client.rpc(
      'get_profile_follow_list',
      params: {
        'p_profile_id': profileId,
        'p_kind': kind.name,
        'p_limit': limit,
        'p_offset': offset,
      },
    );

    return (response as List)
        .map(
          (row) =>
              FollowListUser.fromRow(Map<String, dynamic>.from(row as Map)),
        )
        .toList(growable: false);
  }
}
