import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Disk cache for Supabase media.
///
/// Signed URLs contain short-lived tokens, so they must not be used as cache
/// keys. This cache uses the stable URL path and scopes it to the signed-in
/// account. Private media from one account therefore never reuses another
/// account's cache entry.
class MediaCache {
  MediaCache._();

  static final CacheManager _manager = CacheManager(
    Config(
      'holagramx_media_v1',
      stalePeriod: const Duration(days: 14),
      maxNrOfCacheObjects: 180,
    ),
  );

  static String cacheKeyForUrl(String url, {String scope = 'media'}) {
    final userId = Supabase.instance.client.auth.currentUser?.id ?? 'signed-out';
    final uri = Uri.tryParse(url);
    final stablePath = uri == null ? url : '${uri.host}${uri.path}';
    return 'hx:v1:$userId:$scope:$stablePath';
  }

  static ImageProvider<Object> imageProvider(
    String url, {
    String scope = 'media',
    int? cacheWidth,
  }) {
    // cached_network_image uses browser-managed HTTP caching on web; its disk
    // cache manager is only used on native platforms.
    final ImageProvider<Object> provider = kIsWeb
        ? NetworkImage(url)
        : CachedNetworkImageProvider(
            url,
            cacheKey: cacheKeyForUrl(url, scope: scope),
            cacheManager: _manager,
          );

    // Image(cacheWidth: ...) is only available on Image.network. For a custom
    // ImageProvider, apply decoding-size limits with ResizeImage instead.
    if (cacheWidth == null || cacheWidth <= 0) return provider;
    return ResizeImage(provider, width: cacheWidth);
  }

  /// Clear locally cached private content when the user signs out.
  static Future<void> clear() => _manager.emptyCache();
}
