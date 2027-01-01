import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';

/// Pure-Dart image resizing/encoding. Processing runs in an isolate on mobile
/// so large photos do not block Flutter's UI thread.
class MediaImageOptimizer {
  MediaImageOptimizer._();

  static Future<File> optimizeForUpload(
    File source, {
    int maxDimension = 1440,
    int quality = 78,
  }) async {
    if (!await source.exists()) return source;

    final extension = _extension(source.path);
    // Preserve animated images and formats that may not decode on every
    // platform. The upload path remains unchanged for those files.
    if (extension == 'gif' || extension == 'heic' || extension == 'heif') {
      return source;
    }

    try {
      final input = await source.readAsBytes();
      final output = await compute<Map<String, Object>, Uint8List?>(
        _encodeJpeg,
        <String, Object>{
          'bytes': input,
          'maxDimension': maxDimension,
          'quality': quality,
        },
      );

      if (output == null || output.isEmpty || output.length >= input.length) {
        return source;
      }

      final temp = await getTemporaryDirectory();
      final target = File(
        '${temp.path}/hx_media_${DateTime.now().microsecondsSinceEpoch}.jpg',
      );
      await target.writeAsBytes(output, flush: true);
      return target;
    } catch (error) {
      debugPrint('Image optimization skipped: $error');
      return source;
    }
  }

  /// Creates a small JPEG poster for a photo message/post. Returns null when
  /// the source format cannot safely be decoded.
  static Future<File?> createThumbnail(
    File source, {
    int maxDimension = 480,
    int quality = 68,
  }) async {
    if (!await source.exists()) return null;

    final extension = _extension(source.path);
    if (extension == 'gif' || extension == 'heic' || extension == 'heif') {
      return null;
    }

    try {
      final input = await source.readAsBytes();
      final output = await compute<Map<String, Object>, Uint8List?>(
        _encodeJpeg,
        <String, Object>{
          'bytes': input,
          'maxDimension': maxDimension,
          'quality': quality,
        },
      );
      if (output == null || output.isEmpty) return null;

      final temp = await getTemporaryDirectory();
      final target = File(
        '${temp.path}/hx_thumb_${DateTime.now().microsecondsSinceEpoch}.jpg',
      );
      await target.writeAsBytes(output, flush: true);
      return target;
    } catch (error) {
      debugPrint('Image thumbnail skipped: $error');
      return null;
    }
  }

  static String _extension(String path) {
    final dot = path.lastIndexOf('.');
    return dot < 0 ? '' : path.substring(dot + 1).toLowerCase();
  }
}

Uint8List? _encodeJpeg(Map<String, Object> job) {
  final bytes = job['bytes'] as Uint8List;
  final maxDimension = job['maxDimension'] as int;
  final quality = job['quality'] as int;

  final decoded = img.decodeImage(bytes);
  if (decoded == null) return null;

  // JPEG does not support alpha. Keep transparent images untouched instead of
  // silently flattening their backgrounds.
  if (decoded.hasAlpha) return null;

  final oriented = img.bakeOrientation(decoded);
  final longestSide = math.max(oriented.width, oriented.height);
  final scale = math.min(1.0, maxDimension / longestSide);
  final width = math.max(1, (oriented.width * scale).round());
  final height = math.max(1, (oriented.height * scale).round());

  final resized = scale < 1
      ? img.copyResize(oriented, width: width, height: height)
      : oriented;

  return Uint8List.fromList(img.encodeJpg(resized, quality: quality));
}
