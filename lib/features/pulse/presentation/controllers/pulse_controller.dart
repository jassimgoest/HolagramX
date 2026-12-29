import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../../data/repositories/pulse_repository.dart';
import '../../domain/entities/pulse.dart';

/// State for a list of Pulses: the global feed (userId == null) or the Pulses
/// of one profile.
class PulseController extends ChangeNotifier {
  static const int pageSize = 8;

  final PulseRepository repository;
  final String? userId;

  PulseController(this.repository, {this.userId}) {
    PulseEvents.changed.addListener(_onPulseEvent);
  }

  List<Pulse> pulses = [];

  bool isLoading = false;
  bool isRefreshing = false;
  bool isLoadingMore = false;
  bool hasMore = true;
  bool hasLoaded = false;
  String? errorMessage;

  final Set<String> _likesInFlight = {};
  DateTime? _loadMoreRetryAfter;
  int _generation = 0;
  bool _disposed = false;

  @override
  void notifyListeners() {
    if (_disposed) return;
    super.notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    PulseEvents.changed.removeListener(_onPulseEvent);
    super.dispose();
  }

  void _onPulseEvent() {
    // Only refresh lists that were already opened once.
    if (hasLoaded) refresh();
  }

  /// Loads the first page the first time it is needed.
  Future<void> ensureLoaded() async {
    if (hasLoaded || isLoading) return;
    await refresh();
  }

  Future<void> refresh() async {
    if (_disposed) return;

    final generation = ++_generation;
    final hadItems = pulses.isNotEmpty;

    isLoading = !hadItems;
    isRefreshing = hadItems;
    isLoadingMore = false;
    errorMessage = null;
    _loadMoreRetryAfter = null;
    notifyListeners();

    try {
      final page = await repository.fetchPage(userId: userId, limit: pageSize);
      if (_disposed || generation != _generation) return;

      pulses = page;
      hasMore = page.length == pageSize;
      hasLoaded = true;

      // Get the first two videos' links ready before the player asks for
      // them, so the first Pulse starts without an extra round trip.
      for (final pulse in page.take(2)) {
        _warmUp(pulse.videoPath);
        final poster = pulse.thumbnailPath;
        if (poster != null) _warmUp(poster);
      }
    } catch (e) {
      if (_disposed || generation != _generation) return;
      errorMessage = e.toString();
    } finally {
      if (!_disposed && generation == _generation) {
        isLoading = false;
        isRefreshing = false;
        notifyListeners();
      }
    }
  }

  void _warmUp(String path) {
    repository.signedUrl(path).then<void>((_) {}, onError: (Object error) {});
  }

  Future<void> loadMore() async {
    if (_disposed || isLoading || isRefreshing || isLoadingMore) return;
    if (!hasMore || pulses.isEmpty) return;

    final retryAfter = _loadMoreRetryAfter;
    if (retryAfter != null && DateTime.now().isBefore(retryAfter)) return;

    final generation = _generation;
    final last = pulses.last;

    isLoadingMore = true;
    notifyListeners();

    try {
      final page = await repository.fetchPage(
        userId: userId,
        limit: pageSize,
        beforeCreatedAt: last.createdAt,
        beforeId: last.id,
      );
      if (_disposed || generation != _generation) return;

      final known = pulses.map((pulse) => pulse.id).toSet();
      pulses = [...pulses, ...page.where((pulse) => known.add(pulse.id))];
      hasMore = page.length == pageSize;
      _loadMoreRetryAfter = null;
    } catch (e) {
      if (generation == _generation) {
        _loadMoreRetryAfter = DateTime.now().add(const Duration(seconds: 5));
        debugPrint('Could not load more Pulses: $e');
      }
    } finally {
      if (!_disposed && generation == _generation) {
        isLoadingMore = false;
        notifyListeners();
      }
    }
  }

  Future<void> publish({
    required File video,
    required String caption,
    File? thumbnail,
    int? durationMs,
    int? width,
    int? height,
  }) async {
    await repository.createPulse(
      video: video,
      caption: caption,
      thumbnail: thumbnail,
      durationMs: durationMs,
      width: width,
      height: height,
    );

    // Every list that was already opened refreshes itself from PulseEvents.
  }

  /// Updates the like instantly and rolls back (rethrowing) if the server fails.
  Future<void> toggleLike(Pulse pulse) async {
    if (_likesInFlight.contains(pulse.id)) return;

    final index = pulses.indexWhere((item) => item.id == pulse.id);
    if (index == -1) return;

    final previous = pulses[index];
    final liked = !previous.isLiked;

    _likesInFlight.add(pulse.id);

    pulses[index] = previous.copyWith(
      isLiked: liked,
      likesCount: math.max(0, previous.likesCount + (liked ? 1 : -1)),
    );
    notifyListeners();

    try {
      await repository.setLiked(previous.id, liked);
    } catch (e) {
      final current = pulses.indexWhere((item) => item.id == previous.id);

      if (current != -1) {
        pulses[current] = pulses[current].copyWith(
          isLiked: previous.isLiked,
          likesCount: previous.likesCount,
        );
        notifyListeners();
      }

      rethrow;
    } finally {
      _likesInFlight.remove(pulse.id);
    }
  }

  /// Called by the comments sheet so the counter stays correct.
  void adjustCommentsCount(String pulseId, int delta) {
    final index = pulses.indexWhere((item) => item.id == pulseId);
    if (index == -1) return;

    final current = pulses[index];
    pulses[index] = current.copyWith(
      commentsCount: math.max(0, current.commentsCount + delta),
    );
    notifyListeners();
  }

  Future<void> deletePulse(Pulse pulse) async {
    await repository.deletePulse(pulse);

    pulses = pulses.where((item) => item.id != pulse.id).toList();
    notifyListeners();
  }
}
