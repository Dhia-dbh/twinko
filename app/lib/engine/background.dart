import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Keeps a scan running while the app is in the background (Android): a
/// foreground service with a progress notification.  Does nothing elsewhere.
class BackgroundWork {
  BackgroundWork._();

  static const _channel = MethodChannel('twinko/android');
  static DateTime _lastUpdate = DateTime(0);
  static bool _on = false;

  /// The Android API level; 0 elsewhere or when unknown.
  static Future<int> androidSdk() async {
    if (!Platform.isAndroid) return 0;
    try {
      return await _channel.invokeMethod<int>('sdkInt') ?? 0;
    } catch (_) {
      return 0;
    }
  }

  static Future<void> start(String text) async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod('start', {'text': text});
      _on = true;
    } catch (_) {
      // Without the service the scan still runs while the app is open.
    }
  }

  /// Notifications are rate-limited by Android: at most one update a second.
  static void update(String text, int done, int total) {
    if (!_on) return;
    final now = DateTime.now();
    if (now.difference(_lastUpdate) < const Duration(seconds: 1)) return;
    _lastUpdate = now;
    _channel.invokeMethod('update', {'text': text, 'done': done, 'total': total}).catchError((_) {});
  }

  /// Ends the service.  [doneText] is left as a notification only when the
  /// app is not on screen, to say the scan is over.
  static Future<void> stop({String? doneText}) async {
    if (!_on) return;
    _on = false;
    final away = WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed;
    try {
      await _channel.invokeMethod('stop', {'doneText': away ? doneText : null});
    } catch (_) {}
  }
}
