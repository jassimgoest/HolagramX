import 'package:flutter/widgets.dart';

/// Pixel width to decode a network image at, so it stays sharp on this screen.
///
/// Use it for `Image.network(cacheWidth: ...)`. Set only the width, never the
/// height as well: giving both stretches the picture to that exact size.
int imageCacheWidth(BuildContext context, double logicalWidth) {
  final pixelRatio = MediaQuery.devicePixelRatioOf(context);
  final pixels = (logicalWidth * pixelRatio).round();

  return pixels.clamp(96, 2400).toInt();
}

/// Width of one cell in a grid that spans the screen.
double gridCellWidth(BuildContext context, {int columns = 3}) {
  return MediaQuery.sizeOf(context).width / columns;
}
