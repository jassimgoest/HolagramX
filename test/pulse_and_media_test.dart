import 'package:flutter_test/flutter_test.dart';

import 'package:holagramx/features/pulse/domain/entities/pulse.dart';
import 'package:holagramx/shared/utils/media_name.dart';

void main() {
  group('MediaNameInfo', () {
    test('reads size and poster flag from a new upload name', () {
      final info = MediaNameInfo.parse('chat/user/1735000000_720x1280T.mp4');

      expect(info.aspectRatio, closeTo(720 / 1280, 0.0001));
      expect(info.hasThumbnail, true);
    });

    test('photo names carry a size but no poster', () {
      final info = MediaNameInfo.parse('chat/user/1735000000_1600x1200.jpg');

      expect(info.aspectRatio, closeTo(4 / 3, 0.0001));
      expect(info.hasThumbnail, false);
    });

    test('old names without a suffix still work', () {
      final info = MediaNameInfo.parse('chat/user/1735000000123456.jpg');

      expect(info.aspectRatio, isNull);
      expect(info.hasThumbnail, false);
    });

    test('builds names and poster paths', () {
      expect(
        MediaNameInfo.stem(5, const MediaInfo(width: 640, height: 480)),
        '5_640x480',
      );
      expect(MediaNameInfo.stem(5, const MediaInfo()), '5');
      expect(MediaNameInfo.thumbnailPath('a/b/5.mp4'), 'a/b/5.mp4.thumb.jpg');
    });
  });

  group('Pulse', () {
    final row = {
      'id': 'p1',
      'user_id': 'u1',
      'caption': 'hello',
      'video_path': 'u1/1.mp4',
      'thumbnail_path': 'u1/1.jpg',
      'duration_ms': 12000,
      'width': 720,
      'height': 1280,
      'created_at': '2026-12-25T10:00:00Z',
      'likes_count': 3,
      'is_liked': true,
      'full_name': 'Sara Ali',
      'username': 'sara',
      'avatar_url': null,
    };

    test('reads a row from get_pulses_page', () {
      final pulse = Pulse.fromRow(row);

      expect(pulse.displayName, 'Sara Ali');
      expect(pulse.likesCount, 3);
      expect(pulse.isLiked, true);
      expect(pulse.aspectRatio, closeTo(9 / 16, 0.0001));
    });

    test('defaults to a portrait ratio when the size is unknown', () {
      final pulse = Pulse.fromRow({...row, 'width': null, 'height': null});

      expect(pulse.aspectRatio, closeTo(9 / 16, 0.0001));
    });

    test('copyWith only changes likes', () {
      final pulse = Pulse.fromRow(row).copyWith(isLiked: false, likesCount: 2);

      expect(pulse.isLiked, false);
      expect(pulse.likesCount, 2);
      expect(pulse.caption, 'hello');
    });
  });
}
