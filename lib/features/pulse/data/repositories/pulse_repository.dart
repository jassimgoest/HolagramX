import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../domain/entities/pulse.dart';

/// Lets screens that show Pulse lists (a profile grid, the Pulse tab) know
/// that something was published or deleted.
class PulseEvents {
  PulseEvents._();

  static final ValueNotifier<int> changed = ValueNotifier<int>(0);

  static void notifyChanged() => changed.value++;
}

class _CachedUrl {
  final Future<String> future;
  final DateTime expiresAt;

  const _CachedUrl(this.future, this.expiresAt);
}

class PulseRepository {
  static const String bucket = 'pulse-media';

  /// Matches the bucket limit configured in the SQL migration.
  static const int maxVideoBytes = 60 * 1024 * 1024;
  static const Duration maxDuration = Duration(seconds: 90);

  static const int _signedUrlSeconds = 60 * 60;
  static const int _maxCachedUrls = 400;

  // Signed URLs are reused so scrolling back never asks the server again.
  static final Map<String, _CachedUrl> _urlCache = {};

  final SupabaseClient client = Supabase.instance.client;

  String get currentUserId {
    final user = client.auth.currentUser;
    if (user == null) throw Exception('You must be logged in.');
    return user.id;
  }

  Future<List<Pulse>> fetchPage({
    String? userId,
    int limit = 10,
    DateTime? beforeCreatedAt,
    String? beforeId,
  }) async {
    final response = await client.rpc(
      'get_pulses_page',
      params: {
        'p_user_id': userId,
        'p_before_created_at': beforeCreatedAt?.toUtc().toIso8601String(),
        'p_before_id': beforeId,
        'p_limit': limit.clamp(1, 50).toInt(),
      },
    );

    return (response as List)
        .map((row) => Pulse.fromRow(Map<String, dynamic>.from(row as Map)))
        .toList(growable: false);
  }

  /// Signed link to a file in the private bucket (cached for ~50 minutes).
  Future<String> signedUrl(String path) {
    final now = DateTime.now();
    final cached = _urlCache[path];

    if (cached != null && now.isBefore(cached.expiresAt)) return cached.future;

    if (_urlCache.length >= _maxCachedUrls) {
      _urlCache.removeWhere((_, value) => !now.isBefore(value.expiresAt));
      if (_urlCache.length >= _maxCachedUrls) _urlCache.clear();
    }

    final future = client.storage
        .from(bucket)
        .createSignedUrl(path, _signedUrlSeconds);

    _urlCache[path] = _CachedUrl(future, now.add(const Duration(minutes: 50)));

    // A failed request must not stay cached.
    future.then<void>(
      (_) {},
      onError: (Object error, StackTrace stackTrace) {
        final current = _urlCache[path];
        if (current != null && identical(current.future, future)) {
          _urlCache.remove(path);
        }
      },
    );

    return future;
  }

  Future<void> createPulse({
    required File video,
    required String caption,
    File? thumbnail,
    int? durationMs,
    int? width,
    int? height,
  }) async {
    final userId = currentUserId;

    if (!await video.exists()) {
      throw Exception('The selected video was not found.');
    }

    if (await video.length() > maxVideoBytes) {
      throw Exception('The video is larger than 60 MB.');
    }

    final stamp = DateTime.now().microsecondsSinceEpoch;
    final extension = _extensionOf(video.path, fallback: 'mp4');
    final videoPath = '$userId/$stamp.$extension';
    final thumbPath = '$userId/$stamp.jpg';

    String? uploadedThumb;

    try {
      await client.storage
          .from(bucket)
          .upload(
            videoPath,
            video,
            fileOptions: FileOptions(
              contentType: _videoContentType(extension),
              cacheControl: '31536000',
            ),
          );

      // The poster image is optional: a failure here must not lose the video.
      if (thumbnail != null && await thumbnail.exists()) {
        try {
          await client.storage
              .from(bucket)
              .upload(
                thumbPath,
                thumbnail,
                fileOptions: const FileOptions(
                  contentType: 'image/jpeg',
                  cacheControl: '31536000',
                ),
              );
          uploadedThumb = thumbPath;
        } catch (e) {
          debugPrint('Pulse poster upload failed: $e');
        }
      }

      await client.from('pulses').insert({
        'user_id': userId,
        'caption': caption,
        'video_path': videoPath,
        'thumbnail_path': uploadedThumb,
        'duration_ms': durationMs,
        'width': width,
        'height': height,
      });
    } catch (e) {
      try {
        await client.storage.from(bucket).remove([
          videoPath,
          ?uploadedThumb,
        ]);
      } catch (_) {}

      rethrow;
    }

    PulseEvents.notifyChanged();
  }

  Future<void> setLiked(String pulseId, bool liked) async {
    final userId = currentUserId;

    if (liked) {
      try {
        await client.from('pulse_likes').insert({
          'pulse_id': pulseId,
          'user_id': userId,
        });
      } on PostgrestException catch (e) {
        // 23505 = already liked (double tap / retry): that is fine.
        if (e.code != '23505') rethrow;
      }
      return;
    }

    await client
        .from('pulse_likes')
        .delete()
        .eq('pulse_id', pulseId)
        .eq('user_id', userId);
  }

  Future<void> deletePulse(Pulse pulse) async {
    await client.from('pulses').delete().eq('id', pulse.id);

    try {
      await client.storage.from(bucket).remove([
        pulse.videoPath,
        if (pulse.thumbnailPath != null) pulse.thumbnailPath!,
      ]);
    } catch (e) {
      debugPrint('Could not remove Pulse files: $e');
    }

    PulseEvents.notifyChanged();
  }

  String _extensionOf(String path, {required String fallback}) {
    final dot = path.lastIndexOf('.');
    if (dot == -1 || dot == path.length - 1) return fallback;

    final extension = path.substring(dot + 1).toLowerCase();
    return RegExp(r'^[a-z0-9]{2,5}$').hasMatch(extension)
        ? extension
        : fallback;
  }

  String _videoContentType(String extension) {
    switch (extension) {
      case 'mov':
        return 'video/quicktime';
      case 'm4v':
        return 'video/x-m4v';
      case 'webm':
        return 'video/webm';
      case '3gp':
        return 'video/3gpp';
      default:
        return 'video/mp4';
    }
  }
}
