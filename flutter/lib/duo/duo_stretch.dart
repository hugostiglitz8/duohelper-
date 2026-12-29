// DuoDesk: a window that is higher than the phone's screen (Safari's Privacy
// Report, folded). "I should just be able to scroll the screen (like the whole
// screen) when a window doesn't fit" (the owner, build 118).
//
// macOS doesn't let a window go above the top of the screen, so moving the
// window can't show all of it. The computer's screen gets as high as the window
// (and as wide) while that is in front, everything stays as big as it was, and
// the phone shows a part of it: the fingers that scroll move the picture.
//
// A swipe does one thing, whole: it moves the screen as long as there is more
// of it that way, then the next one scrolls in the window.
//
// DuoScreenFit asks for the size. A window that is only too wide is moved by
// DuoPan, that needs no other size.

import 'dart:async';
import 'dart:math';

import 'package:flutter/widgets.dart';
import 'package:flutter_hbb/duo/duo_frame.dart';
import 'package:flutter_hbb/models/model.dart';

/// Around the window: DuoDisplay would take one that fills the screen for a
/// full one.
const kDuoStretchRoom = 32;

/// The screen for a [window] that doesn't fit [base], in the computer's points.
Resolution duoStretched(Resolution base, Size window) {
  int side(int have, double need) =>
      need > have ? need.ceil() + kDuoStretchRoom : have;
  return Resolution(
      side(base.width, window.width), side(base.height, window.height));
}

/// Where a [picture] put at [at] stays in [room]: no gap at an edge, and in the
/// middle if it is smaller.
Offset duoHeld(Offset at, Size picture, Size room) {
  double side(double at, double size, double room) =>
      size <= room ? (room - size) / 2 : at.clamp(room - size, 0.0).toDouble();
  return Offset(side(at.dx, picture.width, room.width),
      side(at.dy, picture.height, room.height));
}

/// Where the picture goes so that [window] (in it) shows: its middle in the
/// middle, or its start if it is bigger than [room].
Offset duoShowing(Rect window, Size picture, Size room) {
  double side(double from, double size, double room) =>
      size > room ? -from : (room - size) / 2 - from;
  return duoHeld(
      Offset(side(window.left, window.width, room.width),
          side(window.top, window.height, room.height)),
      picture,
      room);
}

/// Which window the computer's screen gets bigger for. Safari's Privacy Report
/// has a size of its own. A usual window doesn't: DuoDisplay fits it to a new
/// screen, but some time after that is there, and until then it still has the
/// size of the last one. That counted as too high, and so the screen went back
/// and forth (the owner, build 120). Unfolded its size is the user's, who drags it
/// about or snaps it.
class DuoTooHigh {
  /// So many looks, 0.9 seconds apart: DuoDisplay is done after 3 seconds.
  static const looks = 5;

  (int, Size)? _seen;
  int _times = 0;

  void reset() {
    _seen = null;
    _times = 0;
  }

  /// Window [n] is higher than the screen. [fits]: it can fill the screen, so
  /// it is only too high if it stays so. Null: look again.
  bool? look(int n, Size size, {required bool fits, required bool open}) {
    if (!fits) return true;
    if (open) return false;
    if (_seen != (n, size)) {
      _seen = (n, size);
      _times = 0;
    }
    return ++_times >= looks ? true : null;
  }
}

class DuoStretch {
  static final DuoStretch instance = DuoStretch._();
  DuoStretch._();

  /// The phone's own size, while the computer's screen is bigger than that.
  Resolution? base;

  /// What can be seen of the desktop's height above the keyboard, if that is
  /// up. Set by DuoScrollPreview.
  double? above;

  bool _moving = false, _asked = false;
  Timer? _placing;

  void reset() {
    base = null;
    above = null;
    _moving = _asked = false;
    _placing?.cancel();
    _placing = null;
  }

  static Size _picture(CanvasModel c) =>
      Size(c.getDisplayWidth() * c.scale, c.getDisplayHeight() * c.scale);

  /// Where the picture can be seen. RustDesk draws it below its key bar.
  Size _room(CanvasModel c) => room(c);
  static Size room(CanvasModel c) {
    final z = c.getSize(), above = instance.above;
    return Size(
        z.width, max(0, min(z.height, above ?? z.height) - c.getAdjustY()));
  }

  /// The computer has the bigger screen: [points] is its size.
  bool _there(Resolution points) {
    final b = base;
    return b != null &&
        points.width >= b.width - 1 &&
        points.height >= b.height - 1 &&
        (points.width > b.width + 8 || points.height > b.height + 8);
  }

  /// RustDesk has just fitted the whole picture on the phone: as big as before
  /// instead. [points]: the computer's size now.
  void fitted(CanvasModel c, Resolution points) {
    final b = base;
    if (b == null || !_there(points)) return;
    final room = c.getSize(), px = c.getDisplayWidth() / points.width;
    if (room.isEmpty || px <= 0) return;
    final scale =
        min(room.width / (b.width * px), room.height / (b.height * px));
    c.update(c.x, c.y, scale);
    // The window goes to its place on the new screen a moment later.
    _placing?.cancel();
    _placing = Timer(const Duration(seconds: 3), () => _placing = null);
    place(c);
  }

  /// Brings the window into view, until a finger takes over.
  void place(CanvasModel c) {
    if (base == null || _placing == null) return;
    final picture = _picture(c), at = DuoFrame.instance.at;
    final to = at == null
        ? duoHeld(Offset.zero, picture, _room(c))
        : duoShowing(DuoFrame.on(at, Offset.zero & picture), picture, _room(c));
    if ((to - Offset(c.x, c.y)).distance > 0.5) c.update(to.dx, to.dy, c.scale);
  }

  /// A finger came down, or the glide is over.
  void touched() {
    _placing?.cancel();
    _placing = null;
    _moving = _asked = false;
  }

  /// Would [take] move the screen?
  bool takes(Offset d, CanvasModel c, Resolution? points) {
    if (points == null || !_there(points)) return false;
    final was = Offset(c.x, c.y);
    return (duoHeld(was + d, _picture(c), _room(c)) - was).distance > 0.01;
  }

  /// The fingers went [d]. True: that was for the screen.
  bool take(Offset d, CanvasModel c, Resolution? points) {
    if (points == null || !_there(points)) return false;
    final was = Offset(c.x, c.y);
    final to = duoHeld(was + d, _picture(c), _room(c));
    if (!_asked) {
      _asked = true;
      _moving = (to - was).distance > 0.01;
    }
    if (_moving && to != was) c.update(to.dx, to.dy, c.scale);
    return _moving;
  }
}
