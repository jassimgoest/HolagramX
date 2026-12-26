import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:video_thumbnail/video_thumbnail.dart';

import 'media_name.dart';

export 'media_name.dart';

/// Reads the pixel size of an image file.
Future<({int width, int height})?> readImageSize(File file) async {
  try {
    final bytes = await file.readAsBytes();
    final codec = await ui.instantiateImageCodec(bytes);

    try {
      final frame = await codec.getNextFrame();
      final size = (width: frame.image.width, height: frame.image.height);
      frame.image.dispose();
      return size;
    } finally {
      codec.dispose();
    }
  } catch (e) {
    debugPrint('Could not read image size: $e');
    return null;
  }
}

/// Collects size information for a photo.
Future<MediaInfo> inspectImage(File file) async {
  final size = await readImageSize(file);

  return MediaInfo(width: size?.width, height: size?.height);
}

/// Creates a poster frame for a video and reads its size. Never throws: a
/// failure only means the chat shows a plain placeholder.
Future<MediaInfo> inspectVideo(File file) async {
  try {
    final path = await VideoThumbnail.thumbnailFile(
      video: file.path,
      imageFormat: ImageFormat.JPEG,
      maxWidth: 640,
      quality: 78,
      timeMs: 300,
    );

    if (path == null) return const MediaInfo();

    final thumbnail = File(path);
    final size = await readImageSize(thumbnail);

    return MediaInfo(
      width: size?.width,
      height: size?.height,
      thumbnail: thumbnail,
    );
  } catch (e) {
    debugPrint('Could not create a video poster: $e');
    return const MediaInfo();
  }
}
