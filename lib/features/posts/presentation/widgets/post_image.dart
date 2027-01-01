import 'package:flutter/material.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../shared/services/media_cache.dart';
import '../../data/repositories/post_media_urls.dart';

/// A post picture. The box is drawn immediately; the picture fades in as soon
/// as its signed link is ready and the bytes arrive.
class PostImage extends StatelessWidget {
  final String mediaPath;
  final double? width;
  final double? height;
  final BoxFit fit;
  final int? cacheWidth;
  final FilterQuality filterQuality;
  final double iconSize;

  const PostImage({
    super.key,
    required this.mediaPath,
    this.width,
    this.height,
    this.fit = BoxFit.cover,
    this.cacheWidth,
    this.filterQuality = FilterQuality.medium,
    this.iconSize = 30,
  });

  Widget _box(IconData? icon) {
    return SizedBox(
      width: width,
      height: height,
      child: ColoredBox(
        color: AppColors.surfaceLight,
        child: icon == null
            ? null
            : Center(
                child: Icon(icon, color: AppColors.muted, size: iconSize),
              ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (mediaPath.isEmpty) return _box(Icons.image_not_supported_outlined);

    return FutureBuilder<String>(
      future: PostMediaUrls.displaySigned(mediaPath),
      builder: (context, snapshot) {
        final url = snapshot.data;

        if (url == null || url.isEmpty) {
          return _box(snapshot.hasError ? Icons.broken_image_outlined : null);
        }

        return Image(
          image: MediaCache.imageProvider(
            url,
            scope: 'post',
            cacheWidth: cacheWidth,
          ),
          width: width,
          height: height,
          fit: fit,
          filterQuality: filterQuality,
          gaplessPlayback: true,
          frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
            if (wasSynchronouslyLoaded) return child;

            return Stack(
              fit: StackFit.passthrough,
              children: [
                _box(null),
                AnimatedOpacity(
                  opacity: frame == null ? 0 : 1,
                  duration: const Duration(milliseconds: 260),
                  curve: Curves.easeOut,
                  child: child,
                ),
              ],
            );
          },
          errorBuilder: (context, error, stackTrace) =>
              _box(Icons.broken_image_outlined),
        );
      },
    );
  }
}
