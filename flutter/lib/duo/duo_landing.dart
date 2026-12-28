// DuoDesk: a click must not overtake the move before it.
//
// RustDesk on a Mac clicks where the pointer is at that moment, and a move takes
// a moment to land there. With the click right behind it, the click went to the
// place before: the button was hit, but not the one under the finger (the owner,
// build 118). A drag that began too early was a plain move, without the button.
// The Mac's side is RustDesk's own, so the phone leaves a short gap.
//
// The network can still bring both at once. DuoDisplay puts those right
// (BarGuard.swift).

import 'dart:async';

import 'package:flutter_hbb/duo/duo_actions.dart' show duoIsMac;
import 'package:flutter_hbb/models/model.dart';

class DuoLanding {
  /// Two pictures at 60 a second, too short to be felt.
  static const gap = Duration(milliseconds: 34);

  static final _clock = Stopwatch()..start();
  static Duration _moved = -gap, _pressed = -gap;

  /// A move was just sent.
  static void moved() => _moved = _clock.elapsed;

  /// A button was just pressed, and stays down.
  static void pressed() => _pressed = _clock.elapsed;

  /// Wait here before a button goes down or up.
  static Future<void> beforeButton(FFI ffi) => _since(_moved, ffi);

  /// Wait here before a move with the button down.
  static Future<void> beforeDrag(FFI ffi) => _since(_pressed, ffi);

  static Future<void> _since(Duration then, FFI ffi) async {
    final left = gap - (_clock.elapsed - then);
    if (left > Duration.zero && duoIsMac(ffi)) await Future.delayed(left);
  }
}
