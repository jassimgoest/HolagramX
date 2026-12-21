import '../../../../core/database/app_database.dart';
import '../../domain/entities/post.dart';

class PostModel extends Post {
  const PostModel({
    required super.id,
    required super.userId,
    required super.caption,
    required super.mediaPath,
    required super.mediaType,
    required super.createdAt,
    required super.likesCount,
  });

  factory PostModel.fromRow(PostRow row) {
    return PostModel(
      id: row.id,
      userId: row.userId,
      caption: row.caption,
      mediaPath: row.mediaPath,
      mediaType: row.mediaType,
      createdAt: row.createdAt,
      likesCount: row.likesCount,
    );
  }
}
