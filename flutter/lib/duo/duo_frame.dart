// DuoDesk: a window in front that doesn't fill the screen (Safari's Privacy
// Report, a small dialog). DuoDisplay says where it is, ten times a second while
// there is one (feature "frame"):
//  - what is behind it is blurred, but not the menus and alerts in front of it
//  - a tap on its red, yellow and green buttons brings up bigger ones
//    (duoFloatingLights in duo_lights.dart)
//  - the app switcher knows what a tap beside it is on (duo_cards.dart)

import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_hbb/duo/duo_apps.dart';
import 'package:flutter_hbb/duo/duo_desktop.dart';
import 'package:flutter_hbb/duo/duo_freeze.dart';
import 'package:flutter_hbb/duo/duo_lights.dart';
import 'package:flutter_hbb/duo/duo_pointer_away.dart';
import 'package:flutter_hbb/duo/duo_rail.dart';
import 'package:flutter_hbb/duo/duo_screen_fit.dart';
import 'package:flutter_hbb/duo/duo_split.dart';
import 'package:flutter_hbb/duo/duo_toolbar.dart';
import 'package:flutter_hbb/duo/duo_windows.dart';
import 'package:flutter_hbb/mobile/pages/remote_page.dart' show CursorPaint;
import 'package:flutter_hbb/models/model.dart';

class DuoFrame extends ChangeNotifier {
  static final DuoFrame instance = DuoFrame._();
  DuoFrame._();

  /// All in parts of the computer's screen.
  Rect? at, lights;

  /// Which window, and its size in the computer's points.
  int n = 0;
  Size? size;
  List<Rect> clear = const [];
  bool behind = false;
  List<String> can = const [];

  /// Snapped to this side (duo_split.dart); [pair]: right beside another one.
  DuoSide? dock;
  bool pair = false;

  /// Not while another app is on its way to the front.
  bool get known =>
      at != null && DuoWindows.instance.frontApp == DuoAppsLink.instance.front;

  /// Not on the unfolded phone: there the windows are side by side (the owner).
  bool get blurs =>
      known &&
      behind &&
      !duoPhoneOpen &&
      !DuoDesktop.on &&
      !DuoMove.instance.snapped.value &&
      !duoResizing.value &&
      !DuoMove.instance.moving;

  /// On what is blurred: that is not to be touched (the owner).
  bool blurredAt(Offset p, FFI ffi) {
    final all = duoPictureRect(ffi);
    return blurs &&
        all != null &&
        !clear.any((r) => on(r, all).inflate(6).contains(p));
  }

  static Rect on(Rect part, Rect picture) => Rect.fromLTWH(
      picture.left + part.left * picture.width,
      picture.top + part.top * picture.height,
      part.width * picture.width,
      part.height * picture.height);

  /// The three buttons of the window in front, also of a full one.
  Rect? get ownLights => DuoWindows.instance.free
      ? (known ? lights : null)
      : DuoWindows.instance.fullLights;

  /// Its three buttons on the phone, if [p] is on them. They are small: a bit
  /// beside them counts, but not on the toolbar beside or below them: a tap on
  /// that is the computer's, in every app (the owner).
  Rect? lightsAt(Offset p, FFI ffi) {
    final all = duoPictureRect(ffi);
    final r = _lightsAt(p, all);
    final bar = DuoToolbar.instance.area;
    if (r == null || all == null || bar == null) return r;
    final b = on(bar, all);
    if (!b.contains(p)) return r;
    return b.top > r.center.dy || p.dx > r.right + 5 || p.dy > r.bottom + 8
        ? null
        : r;
  }

  Rect? _lightsAt(Offset p, Rect? all) {
    final big = DuoWindows.instance.fullLights;
    if (big != null && all != null && !DuoWindows.instance.free) {
      final r = on(big, all);
      return r.inflate(10).contains(p) ? r : null;
    }
    final part = lights;
    if (!known || part == null || all == null || can.isEmpty) return null;
    final r = on(part, all);
    final zone = Rect.fromCenter(
        center: r.center,
        width: max(r.width + 16, 64),
        height: max(r.height + 16, 40));
    return zone.contains(p) ? r : null;
  }

  void moved() => notifyListeners();

  void reset() {
    at = lights = size = null;
    n = 0;
    clear = const [];
    behind = false;
    can = const [];
    dock = null;
    pair = false;
    notifyListeners();
  }

  bool handle(Map<String, dynamic> m) {
    if (m['type'] != 'front-frame') return false;
    if (m['n'] == 0) {
      reset();
      return true;
    }
    Rect? rect(dynamic v) {
      if (v == null) return null;
      final n = [for (final d in v as List) (d as num).toDouble()];
      return Rect.fromLTWH(n[0], n[1], n[2], n[3]);
    }

    at = rect(m['at']);
    lights = rect(m['lights']);
    n = m['n'] as int? ?? 0;
    final z = m['size'] as List?;
    size = z == null
        ? null
        : Size((z[0] as num).toDouble(), (z[1] as num).toDouble());
    clear = [for (final r in m['clear'] as List) rect(r)!];
    behind = m['behind'] == true;
    can = (m['can'] as List).cast<String>();
    dock = DuoSide.of(m['dock']);
    pair = m['pair'] == true;
    notifyListeners();
    return true;
  }
}

/// Lies right over the desktop.
class DuoBlurLayer extends StatefulWidget {
  final FFI ffi;
  const DuoBlurLayer({super.key, required this.ffi});

  @override
  State<DuoBlurLayer> createState() => _DuoBlurLayerState();
}

class _DuoBlurLayerState extends State<DuoBlurLayer> {
  List<Rect> _clear = const []; // the last ones, while it fades away

  // Where the picture is. The new size of the screen and the first picture in
  // it don't come together when the phone is turned or opened: look at both.
  Rect? _picture;
  late final _place =
      Listenable.merge([widget.ffi.canvasModel, widget.ffi.imageModel]);

  @override
  void initState() {
    super.initState();
    _picture = duoPictureRect(widget.ffi);
    _place.addListener(_moved);
  }

  @override
  void dispose() {
    _place.removeListener(_moved);
    super.dispose();
  }

  void _moved() {
    final now = duoPictureRect(widget.ffi);
    if (now != _picture && mounted) setState(() => _picture = now);
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(
        child: ListenableBuilder(
          listenable: Listenable.merge([
            DuoFrame.instance,
            DuoAppsLink.instance,
            duoResizing,
            DuoWindows.instance,
          ]),
          builder: (_, __) {
            final f = DuoFrame.instance, on = f.blurs;
            if (on) _clear = f.clear;
            return TweenAnimationBuilder<double>(
              tween: Tween(end: on ? 1 : 0),
              duration: Duration(milliseconds: on ? 220 : 120),
              builder: (_, t, __) {
                if (t == 0) return const SizedBox.expand();
                return Stack(fit: StackFit.expand, children: [
                  if (_picture case final all? when t > 0)
                    ClipPath(
                      clipper: _Around(
                          [for (final r in _clear) DuoFrame.on(r, all)]),
                      child: BackdropFilter(
                        filter: ui.ImageFilter.blur(
                            sigmaX: 11 * t + 0.01, sigmaY: 11 * t + 0.01),
                        child: ColoredBox(
                            color: Colors.black.withOpacity(0.12 * t)),
                      ),
                    ),
                  // The pointer is under the blur: once more on top.
                  if (t > 0)
                    DuoPointerWhileTyping(child: CursorPaint(widget.ffi.id)),
                ]);
              },
            );
          },
        ),
      );
}

/// Everything but these windows, which have round corners.
class _Around extends CustomClipper<Path> {
  final List<Rect> windows;
  const _Around(this.windows);

  @override
  Path getClip(Size size) {
    var out = Path()..addRect(Offset.zero & size);
    for (final w in windows) {
      final r = Radius.circular(min(14, w.shortestSide / 4));
      out = Path.combine(PathOperation.difference, out,
          Path()..addRRect(RRect.fromRectAndRadius(w, r)));
    }
    return out;
  }

  @override
  bool shouldReclip(_Around old) => true;
}
