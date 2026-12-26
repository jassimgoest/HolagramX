import 'package:flutter/foundation.dart';

/// One mute switch shared by every Pulse player (kept while the app runs).
class PulseSound {
  PulseSound._();

  static final ValueNotifier<bool> muted = ValueNotifier<bool>(false);
}
