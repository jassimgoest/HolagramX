import 'package:flutter/material.dart';

import '../../core/theme/app_colors.dart';
import '../utils/image_sizing.dart';
import '../services/media_cache.dart';

/// Round avatar that shows the user's photo, or their initial as a fallback.
class AppAvatar extends StatelessWidget {
  final String? imageUrl;
  final String name;
  final double radius;

  const AppAvatar({super.key, this.imageUrl, this.name = '', this.radius = 22});

  String get _initial {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return '?';
    return String.fromCharCode(trimmed.runes.first).toUpperCase();
  }

  Widget _fallback() {
    return Center(
      child: Text(
        _initial,
        style: TextStyle(
          color: AppColors.mint,
          fontSize: radius * 0.85,
          fontWeight: FontWeight.w800,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final url = imageUrl;
    final hasImage = url != null && url.isNotEmpty;
    final size = radius * 2;

    return Container(
      width: size,
      height: size,
      decoration: const BoxDecoration(
        color: AppColors.surfaceLight,
        shape: BoxShape.circle,
      ),
      clipBehavior: Clip.antiAlias,
      child: hasImage
          ? Image(
              image: MediaCache.imageProvider(
                url,
                scope: 'avatar',
                cacheWidth: imageCacheWidth(context, size),
              ),
              width: size,
              height: size,
              fit: BoxFit.cover,
              filterQuality: FilterQuality.medium,
              gaplessPlayback: true,
              errorBuilder: (context, error, stackTrace) => _fallback(),
            )
          : _fallback(),
    );
  }
}
