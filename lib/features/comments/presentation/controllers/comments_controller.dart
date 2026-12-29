import 'package:flutter/foundation.dart';

import '../../data/repositories/comment_repository.dart';
import '../../domain/entities/comment.dart';

/// State of one comments sheet (a post's or a Pulse's).
class CommentsController extends ChangeNotifier {
  static const int pageSize = 20;

  final CommentRepository repository;
  final CommentKind kind;
  final String targetId;

  /// Reports +1 / -1 so the counter on the card stays in step.
  final ValueChanged<int> onCountChanged;

  CommentsController({
    required this.repository,
    required this.kind,
    required this.targetId,
    required this.onCountChanged,
  });

  List<Comment> comments = [];
  bool isLoading = true;
  bool isLoadingMore = false;
  bool isSending = false;
  bool hasMore = true;
  String? errorMessage;

  bool _disposed = false;
  DateTime? _loadMoreRetryAfter;

  @override
  void notifyListeners() {
    if (_disposed) return;
    super.notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  Future<void> load() async {
    isLoading = comments.isEmpty;
    errorMessage = null;
    notifyListeners();

    try {
      final page = await repository.fetchPage(
        kind: kind,
        targetId: targetId,
        limit: pageSize,
      );

      comments = page;
      hasMore = page.length == pageSize;
    } catch (e) {
      errorMessage = e.toString();
    }

    isLoading = false;
    notifyListeners();
  }

  Future<void> loadMore() async {
    if (isLoading || isLoadingMore || !hasMore || comments.isEmpty) return;

    final retryAfter = _loadMoreRetryAfter;
    if (retryAfter != null && DateTime.now().isBefore(retryAfter)) return;

    final last = comments.last;

    isLoadingMore = true;
    notifyListeners();

    try {
      final page = await repository.fetchPage(
        kind: kind,
        targetId: targetId,
        beforeCreatedAt: last.createdAt,
        beforeId: last.id,
        limit: pageSize,
      );

      final known = comments.map((comment) => comment.id).toSet();
      comments = [...comments, ...page.where((item) => known.add(item.id))];
      hasMore = page.length == pageSize;
      _loadMoreRetryAfter = null;
    } catch (e) {
      _loadMoreRetryAfter = DateTime.now().add(const Duration(seconds: 5));
      debugPrint('Could not load more comments: $e');
    }

    isLoadingMore = false;
    notifyListeners();
  }

  /// Returns true when the comment was saved.
  Future<bool> send(String body) async {
    if (isSending) return false;

    isSending = true;
    errorMessage = null;
    notifyListeners();

    try {
      final comment = await repository.add(
        kind: kind,
        targetId: targetId,
        body: body,
      );

      comments = [comment, ...comments];
      onCountChanged(1);
      return true;
    } catch (e) {
      errorMessage = e.toString().replaceFirst('Exception: ', '');
      return false;
    } finally {
      isSending = false;
      notifyListeners();
    }
  }

  /// Removes the comment at once and puts it back if the server refuses.
  Future<bool> remove(Comment comment) async {
    final index = comments.indexWhere((item) => item.id == comment.id);
    if (index == -1) return false;

    comments = [...comments]..removeAt(index);
    onCountChanged(-1);
    notifyListeners();

    try {
      await repository.delete(kind: kind, commentId: comment.id);
      return true;
    } catch (e) {
      final restored = [...comments]
        ..insert(index.clamp(0, comments.length).toInt(), comment);
      comments = restored;
      errorMessage = e.toString();
      onCountChanged(1);
      notifyListeners();
      return false;
    }
  }
}
