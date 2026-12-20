import 'package:flutter/services.dart';

/// Android foreground service that keeps the process — and therefore the
/// embedded EasyTier node and its peer sockets — alive while Ares is
/// backgrounded or the screen is locked. A no-op on other platforms.
class EasytierKeepAlive {
  static const MethodChannel channel = MethodChannel(
    'com.hermesagent.ares/easytier_keepalive',
  );

  static bool _active = false;

  static bool get active => _active;

  static Future<void> start(String label) async {
    try {
      final started = await channel.invokeMethod<bool>('start', <String, Object?>{
        'label': label,
      });
      _active = started ?? false;
    } on PlatformException {
      _active = false;
    } on MissingPluginException {
      _active = false;
    }
  }

  static Future<void> stop() async {
    if (!_active) return;
    _active = false;
    try {
      await channel.invokeMethod<bool>('stop');
    } on PlatformException {
      // A missing/refused platform must not block the node shutdown.
    } on MissingPluginException {
      // Non-Android host.
    }
  }
}
