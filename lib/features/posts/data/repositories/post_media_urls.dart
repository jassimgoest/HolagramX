import 'package:supabase_flutter/supabase_flutter.dart';

class _Entry {
  final Future<String> future;
  final DateTime reuseUntil;
  String? url;

  _Entry(this.future, this.reuseUntil);
}

/// Signed links to the private `post-media` bucket.
///
/// Links are requested only when a picture is about to be shown (the feed no
/// longer waits for every link before it draws anything) and are shared by the
/// whole app, so scrolling back, refreshing or opening a profile never asks
/// the server twice. A resolved link is available at once through [peek],
/// which lets pictures appear without a placeholder flash.
class PostMediaUrls {
  PostMediaUrls._();

  static const String bucket = 'post-media';
  static const int _signedSeconds = 60 * 60;
  static const Duration _reuseFor = Duration(minutes: 45);
  static const int _maxEntries = 800;

  static final Map<String, _Entry> _cache = {};
  static final Map<String, DateTime> _missingThumbnails = {};

  static String thumbnailPath(String mediaPath) => '$mediaPath.thumb.jpg';

  /// Feed/grid image: use the small poster for new uploads and fall back to
  /// the original image for posts created before thumbnails were introduced.
  static Future<String> displaySigned(String mediaPath) async {
    final thumbPath = thumbnailPath(mediaPath);
    final until = _missingThumbnails[thumbPath];
    if (until != null && DateTime.now().isBefore(until)) {
      return signed(mediaPath);
    }

    try {
      return await signed(thumbPath);
    } catch (_) {
      _missingThumbnails[thumbPath] =
          DateTime.now().add(const Duration(hours: 12));
      return signed(mediaPath);
    }
  }

  static String _key(String path) =>
      '${Supabase.instance.client.auth.currentUser?.id ?? ''}|$path';

  /// The link if it was already resolved and is still fresh, otherwise null.
  static String? peek(String path) {
    final entry = _cache[_key(path)];
    if (entry == null || !DateTime.now().isBefore(entry.reuseUntil)) {
      return null;
    }
    return entry.url;
  }

  static Future<String> signed(String path) {
    final key = _key(path);
    final now = DateTime.now();
    final cached = _cache[key];

    if (cached != null && now.isBefore(cached.reuseUntil)) return cached.future;

    if (_cache.length >= _maxEntries) {
      _cache.removeWhere((_, entry) => !now.isBefore(entry.reuseUntil));
      if (_cache.length >= _maxEntries) _cache.clear();
    }

    final future = Supabase.instance.client.storage
        .from(bucket)
        .createSignedUrl(path, _signedSeconds);

    final entry = _Entry(future, now.add(_reuseFor));
    _cache[key] = entry;

    future.then<void>(
      (url) => entry.url = url,
      onError: (Object error, StackTrace stackTrace) {
        // A failed request must not stay cached.
        if (identical(_cache[key], entry)) _cache.remove(key);
      },
    );

    return future;
  }

  static void clear() {
    _cache.clear();
    _missingThumbnails.clear();
  }
}
