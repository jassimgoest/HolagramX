import 'package:flutter_test/flutter_test.dart';

import 'package:holagramx/features/profile/domain/entities/follow_list_user.dart';
import 'package:holagramx/shared/utils/formatters.dart';

void main() {
  group('FollowListUser', () {
    test('reads a row returned by get_profile_follow_list', () {
      final user = FollowListUser.fromRow({
        'id': 'user-1',
        'full_name': 'Ahmed Ali',
        'username': 'ahmed',
        'avatar_url': null,
        'is_following': true,
        'is_requested': false,
        'is_me': false,
      });

      expect(user.id, 'user-1');
      expect(user.displayName, 'Ahmed Ali');
      expect(user.isFollowing, true);
      expect(user.isRequested, false);
      expect(user.isMe, false);
    });

    test('missing values fall back to safe defaults', () {
      final user = FollowListUser.fromRow({'id': 'user-2'});

      expect(user.displayName, kFallbackUserName);
      expect(user.isFollowing, false);
      expect(user.isMe, false);
    });

    test('copyWith changes only the follow state', () {
      const user = FollowListUser(id: 'user-3', fullName: '', username: 'sara');

      final requested = user.copyWith(isRequested: true);

      expect(requested.isRequested, true);
      expect(requested.isFollowing, false);
      expect(requested.displayName, 'sara');
      expect(requested.id, user.id);
    });
  });
}
