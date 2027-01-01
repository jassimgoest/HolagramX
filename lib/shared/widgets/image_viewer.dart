import 'package:flutter/material.dart';

import '../services/media_cache.dart';

/// Full-screen, zoomable photo viewer with a close button.
Future<void> showImageViewer(
  BuildContext context, {
  required String imageUrl,
  required String heroTag,
}) {
  return showDialog<void>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: .94),
    builder: (dialogContext) {
      return Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 28),
        child: Stack(
          children: [
            Center(
              child: InteractiveViewer(
                minScale: 0.8,
                maxScale: 5,
                boundaryMargin: const EdgeInsets.all(48),
                child: Hero(
                  tag: heroTag,
                  child: Image(
                    image: MediaCache.imageProvider(imageUrl, scope: 'image-viewer'),
                    fit: BoxFit.contain,
                    filterQuality: FilterQuality.high,
                    errorBuilder: (context, error, stackTrace) {
                      return const Icon(
                        Icons.broken_image_outlined,
                        color: Colors.white70,
                        size: 52,
                      );
                    },
                  ),
                ),
              ),
            ),
            Positioned(
              top: 4,
              right: 4,
              child: Material(
                color: Colors.black.withValues(alpha: .55),
                shape: const CircleBorder(),
                child: IconButton(
                  tooltip: 'Close photo',
                  onPressed: () => Navigator.pop(dialogContext),
                  icon: const Icon(Icons.close_rounded),
                  color: Colors.white,
                ),
              ),
            ),
          ],
        ),
      );
    },
  );
}
