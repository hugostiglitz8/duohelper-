// DuoDesk on a regular iPhone: the whole desktop, as a last resort (the owner,
// 2026-12-27). One app at a time, or two snapped, is what fits that phone; where
// that isn't enough, the computer gets a wide screen with all its windows, as for
// the unfolded Duo, and the phone looks at a part of it:
//  - a pinch zooms the picture, not the app
//  - in touch mode one finger moves the picture and two scroll in a window, or
//    the other way round (settings, "Move the Picture"; the owner wants both)
//  - in mouse mode the pointer pushes the picture along at the edge, like the
//    Mac's own Zoom when it follows the pointer only there (the owner). Two fingers
//    move it too, and a button in the rail scrolls (duo_scroll_button.dart).
//  - three fingers, two taps: the whole desktop, or close to the fingers
//
// Switched on in the settings, for this session only.

import 'dart:math';

import 'package:flutter/widgets.dart';
import 'package:flutter_hbb/duo/duo_display_size.dart';
import 'package:flutter_hbb/duo/duo_frame.dart';
import 'package:flutter_hbb/duo/duo_island.dart';
import 'package:flutter_hbb/duo/duo_lights.dart' show DuoMove;
import 'package:flutter_hbb/duo/duo_rail.dart' show duoViewChanged;
import 'package:flutter_hbb/duo/duo_screen_fit.dart';
import 'package:flutter_hbb/duo/duo_stretch.dart';
import 'package:flutter_hbb/duo/duo_window.dart';
import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_hbb/models/platform_model.dart';

const kDuoOptionDesktopFingers = 'duo-desktop-fingers'; // 'two', else one

/// The computer's screen, in its points, for each Display Size.
const duoDesktopSizes = [(1280, 800), (1440, 900), (1680, 1050)];

class DuoDesktop {
  static bool _on = false;

  /// Never on the Duo.
  static bool get on => _on && duoOnRegularPhone;

  static Resolution get size {
    final (w, h) = duoDesktopSizes[duoDisplaySize.index];
    return Resolution(w, h);
  }

  static void set(bool v) {
    if (v == _on || v && !duoOnRegularPhone) return;
    DuoMove.instance.unsnap();
    final c = DuoScreenFit.current?.ffi.canvasModel;
    if (!v && c != null) zoom(c, 0, Offset.zero);
    _on = v;
    duoTellPosture();
    DuoFrame.instance.moved(); // no blur in it
    duoViewChanged.value++;
    duoRefitDesktop();
  }

  /// The session is over.
  static void reset() => _on = false;

  static bool? _oneFinger;
  static bool get oneFinger => _oneFinger ??=
      bind.mainGetLocalOption(key: kDuoOptionDesktopFingers) != 'two';

  static Future<void> setOneFinger(bool v) async {
    _oneFinger = v;
    await bind.mainSetLocalOption(
        key: kDuoOptionDesktopFingers, value: v ? '' : 'two');
  }

  // ------------------------------------------------------- the picture

  static Size _picture(CanvasModel c, double scale) =>
      Size(c.getDisplayWidth() * scale, c.getDisplayHeight() * scale);

  static double _whole(CanvasModel c) {
    final z = c.getSize();
    return min(z.width / max(1, c.getDisplayWidth()),
        z.height / max(1, c.getDisplayHeight()));
  }

  static void _put(CanvasModel c, Offset at, double scale) {
    final to = duoHeld(at, _picture(c, scale), DuoStretch.room(c));
    if (to != Offset(c.x, c.y) || scale != c.scale) {
      c.update(to.dx, to.dy, scale);
    }
  }

  /// There is more of it than the phone shows.
  static bool canSlide(CanvasModel c) {
    final p = _picture(c, c.scale), room = DuoStretch.room(c);
    return p.width > room.width + 1 || p.height > room.height + 1;
  }

  static bool isZoomed(CanvasModel c) => c.scale > _whole(c) * 1.02;

  static void slide(CanvasModel c, Offset by) =>
      _put(c, Offset(c.x, c.y) + by, c.scale);

  /// What is under [focal] stays there. Not smaller than the whole desktop, nor
  /// bigger than two of the phone's points for one of the computer's.
  static void zoom(CanvasModel c, double factor, Offset focal,
      {double points = 1440}) {
    final whole = _whole(c);
    final most = max(whole, 2 * points / max(1, c.getDisplayWidth()));
    final scale = (c.scale * factor).clamp(whole, most).toDouble();
    final f = focal - Offset(0, c.getAdjustY());
    _put(c, f - (f - Offset(c.x, c.y)) * (scale / c.scale), scale);
  }

  /// Three fingers, twice: big enough to read and hit, or all of it.
  static void toggle(CanvasModel c, Offset focal, {double points = 1440}) {
    if (isZoomed(c)) return zoom(c, 0, focal, points: points);
    final readable = 0.8 * points / max(1, c.getDisplayWidth());
    zoom(c, max(2, readable / c.scale), focal, points: points);
  }

  /// How near the edge the pointer gets before it pushes.
  static const double edge = 16;

  /// The pointer is at [from] on the computer's screen and goes [by] on the
  /// phone. Brings the place it gets to into view; the answer is how far it can
  /// go, on the phone.
  static Offset push(CanvasModel c, Offset from, Offset by) {
    final s = c.scale;
    if (s <= 0) return by;
    final to = Offset(
        (from.dx + by.dx / s).clamp(0, max(0, c.getDisplayWidth() - 1)),
        (from.dy + by.dy / s).clamp(0, max(0, c.getDisplayHeight() - 1)));
    final room = DuoStretch.room(c), at = Offset(c.x, c.y);
    double side(double p, double size) =>
        size < 3 * edge ? 0 : p.clamp(edge, size - edge) - p;
    final p = at + to * s;
    slide(c, Offset(side(p.dx, room.width), side(p.dy, room.height)));
    return (to - from) * s;
  }
}
