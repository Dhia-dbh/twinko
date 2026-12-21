import 'package:flutter/services.dart';

/// Tells a Shift press on its own (released before any other key) from Shift
/// held as a modifier, as in Shift+1.
class LoneShift {
  bool _armed = false;

  static bool _isShift(LogicalKeyboardKey k) => k == LogicalKeyboardKey.shiftLeft || k == LogicalKeyboardKey.shiftRight;

  /// Feed every key event; true when [e] ends a lone Shift press.
  bool complete(KeyEvent e) {
    final shift = _isShift(e.logicalKey);
    if (e is KeyDownEvent) {
      _armed = shift;
    } else if (e is KeyUpEvent && shift) {
      final lone = _armed;
      _armed = false;
      return lone;
    }
    return false;
  }

  /// A mouse press while Shift is held makes it a modifier too.
  void cancel() => _armed = false;
}
