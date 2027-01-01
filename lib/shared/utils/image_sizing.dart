import 'package:flutter/widgets.dart';

/// Pixel width to decode a network image at, so it stays sharp on this screen.
///
/// Pass this to MediaCache.imageProvider(cacheWidth: ...) to decode a
/// suitably sized image while preserving its original aspect ratio.
int imageCacheWidth(BuildContext context, double logicalWidth) {
  final pixelRatio = MediaQuery.devicePixelRatioOf(context);
  final pixels = (logicalWidth * pixelRatio).round();

  return pixels.clamp(96, 2400).toInt();
}

/// Width of one cell in a grid that spans the screen.
double gridCellWidth(BuildContext context, {int columns = 3}) {
  return MediaQuery.sizeOf(context).width / columns;
}
