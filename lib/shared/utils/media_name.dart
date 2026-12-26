import 'dart:io';

/// Size (and optional poster) of a picked photo or video.
class MediaInfo {
  final int? width;
  final int? height;
  final File? thumbnail;

  const MediaInfo({this.width, this.height, this.thumbnail});

  bool get hasSize => width != null && height != null;
}

/// What the file name of a chat upload says about its media.
///
/// Uploads are named `<stamp>_<width>x<height>[T].<ext>`; the size lets the
/// chat reserve the right space before the picture loads (no jumping list) and
/// `T` says a poster image exists at `<path>.thumb.jpg`. Older files without
/// the suffix keep working with defaults.
class MediaNameInfo {
  final double? aspectRatio;
  final bool hasThumbnail;

  const MediaNameInfo({this.aspectRatio, this.hasThumbnail = false});

  static final RegExp _pattern = RegExp(
    r'_(\d{2,5})x(\d{2,5})(T?)\.[A-Za-z0-9]{2,5}$',
  );

  static MediaNameInfo parse(String path) {
    final match = _pattern.firstMatch(path);
    if (match == null) return const MediaNameInfo();

    final width = int.parse(match.group(1)!);
    final height = int.parse(match.group(2)!);

    return MediaNameInfo(
      aspectRatio: height == 0 ? null : width / height,
      hasThumbnail: match.group(3) == 'T',
    );
  }

  /// `<stamp>_<w>x<h>[T]` (without extension) for a new upload.
  static String stem(int stamp, MediaInfo info) {
    if (!info.hasSize) return '$stamp';

    return '${stamp}_${info.width}x${info.height}${info.thumbnail != null ? 'T' : ''}';
  }

  static String thumbnailPath(String mediaPath) => '$mediaPath.thumb.jpg';
}
