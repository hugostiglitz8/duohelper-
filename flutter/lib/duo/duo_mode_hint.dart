// DuoDesk: taps in mouse mode that look as if they were meant for touch mode
// (the owner, 2026-12-27: "let's try it for now"). In mouse mode a tap clicks where
// the pointer is, not where the finger is. Two in a row up on the picture, away
// from the pointer and without having moved it, and the pointer glides to the
// finger and back, with the glow it has when mouse mode begins. That shows
// which mode it is, and changes nothing.
//
// Whether there is something to click under the pointer the phone can't know.

import 'package:flutter/widgets.dart';

class DuoModeHint {
  static final DuoModeHint instance = DuoModeHint();

  /// A thumb rests in this lower part of the screen and taps there.
  static const thumbs = 0.4;

  /// Nearer than this it could as well be meant for the pointer.
  static const near = 90.0;

  static const _twice = Duration(milliseconds: 450); // a double click
  static const _pause = Duration(seconds: 20);
  static const _together = Duration(seconds: 8);

  int _odd = 0;
  bool _moved = false;
  Offset?
      _place; // where the finger was after moving the pointer: it clicks there
  Offset? _last;
  DateTime? _at, _shown;

  void moved() {
    _moved = true;
    _odd = 0;
  }

  /// Mouse mode begins: count from here.
  void forget() {
    _odd = 0;
    _moved = false;
    _place = null;
  }

  /// A tap with the finger at [finger], while the pointer is at [pointer]. True:
  /// show which mode it is.
  bool tapped(Offset finger, Offset pointer, Size screen, {DateTime? now}) {
    final t = now ?? DateTime.now(), at = _at, last = _last;
    _at = t;
    _last = finger;
    final since = at == null ? null : t.difference(at);
    if (_moved) {
      _moved = false;
      _place = finger;
      return false;
    }
    if (since != null &&
        since < _twice &&
        last != null &&
        (finger - last).distance < 44) return false; // a double click
    final place = _place;
    if (finger.dy > screen.height * (1 - thumbs) ||
        (finger - pointer).distance < near ||
        place != null && (finger - place).distance < 60) {
      _odd = 0;
      return false;
    }
    if (since != null && since > _together) _odd = 0;
    if (++_odd < 2) return false;
    _odd = 0;
    final shown = _shown;
    if (shown != null && t.difference(shown) < _pause) return false;
    _shown = t;
    return true;
  }
}
