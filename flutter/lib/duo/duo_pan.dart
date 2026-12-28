// DuoDesk: a window that is bigger than the screen can be pulled along with
// the fingers that scroll: one on the glass, two in mouse mode (the owner,
// 2026-12-25: Safari's Privacy Report was cut off once the phone was turned).
//
// A swipe either moves the window or scrolls in it, whole: the window as long
// as there is more of it that way, then what is in it with the next swipe.
// DuoDisplay moves it (feature "pan") and says where it is (duo_frame.dart).

import 'package:flutter/widgets.dart';
import 'package:flutter_hbb/duo/duo_frame.dart';
import 'package:flutter_hbb/duo/duo_library.dart';

/// Where a window of [size] at [at] goes when pulled [by], along one axis, all
/// in parts of the screen. It never leaves a gap at an edge.
double duoPanned(double at, double size, double by) {
  if (size <= 1.004) return at;
  final least = 1 - size;
  // Partly off the screen the other way: that is where it starts from.
  return (at + by).clamp(at < least ? at : least, at > 0 ? at : 0).toDouble();
}

class DuoPan {
  static final DuoPan instance = DuoPan._();
  DuoPan._();

  Rect? _at; // the window on its way
  bool _asked = false;

  /// A finger came down, or the glide is over.
  void touched() {
    _at = null;
    _asked = false;
  }

  /// The fingers went [d], over a picture as big as [picture]. True: that was
  /// for the window.
  bool take(Offset d, Size picture) {
    if (picture.isEmpty) return false;
    final by = Offset(d.dx / picture.width, d.dy / picture.height);
    if (!_asked) {
      _asked = true;
      final f = DuoFrame.instance;
      final w =
          f.known && DuoLibrary.instance.features.contains('pan') ? f.at : null;
      if (w == null) return false;
      final to = _moved(w, by);
      if ((to.topLeft - w.topLeft).distance < 1e-5) return false;
      _at = w;
    }
    final w = _at;
    if (w == null) return false;
    final to = _at = _moved(w, by);
    if (to != w) {
      DuoLibrary.instance.send?.call({'cmd': 'pan', 'x': to.left, 'y': to.top});
    }
    return true;
  }

  static Rect _moved(Rect w, Offset by) =>
      Offset(duoPanned(w.left, w.width, by.dx),
          duoPanned(w.top, w.height, by.dy)) &
      w.size;
}
