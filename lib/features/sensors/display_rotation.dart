import 'package:flutter/services.dart';

/// Reads the current display rotation from the native side for the compass
/// azimuth correction (sensor parity, 2026-10-24).
///
/// Compass math runs in the device's natural frame; when the screen is rotated
/// the heading shown on the map must be corrected. Organic Maps recovers the
/// same quarter-turn offsets in its Java layer; Navora asks the platform (the
/// Flutter SDK version used here does not expose `Display.rotation`).
///
/// Never throws: a missing host (tests, desktop, iOS) degrades to 0 = portrait,
/// which is the correct default for a phone held upright.
class DisplayRotationChannel {
  const DisplayRotationChannel({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel(channelName);

  static const String channelName = 'navora/display';
  static const String methodGetRotation = 'getRotation';

  final MethodChannel _channel;

  /// Quarter turns 0..3; 0 when the platform channel is unavailable.
  Future<int> readQuarterTurns() async {
    try {
      final value = await _channel.invokeMethod<int>(methodGetRotation);
      if (value == null) return 0;
      return ((value % 4) + 4) % 4;
    } on MissingPluginException {
      return 0;
    } on PlatformException {
      return 0;
    }
  }
}
