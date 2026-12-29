// DuoDesk: the window button (rail, laptop mode). the owner's design: tapped, the
// window's three buttons come up beside it, big enough for a finger:
//   red      close
//   yellow   minimize (level with the button)
//   green    fill the screen, or back to its own size
//   blue     move it. Folded, only for a window that doesn't fill the screen;
//            unfolded, one that does gets smaller first (the owner, 2026-12-24)
// They stay until one is tapped. Or slide from the button to one and let go.
// Held without sliding, it brings up New Window, Hide and Quit for the app instead,
// without the big toolbar (the owner, 2026-12-27). Red held brings up "Quit", too.
// The button shows the app in front, with the lights over it
// ([DuoFrontAppIcon]): so it is clear which one they are for.
//
// With a Windows computer they are Windows' own (the owner, 2026-12-28): minimize,
// maximize, close, in that order, at the toolbar's right end as in every window
// there. A window's own three are not brought up big: they are wide enough.
//
// The big toolbar (duo_toolbar.dart) comes up along with them, and they are in a
// row under it, from the button too (the owner, 2026-12-25; always since 2026-12-27).
// A swipe up from that row (not from blue) puts the big toolbar away, like one
// from the toolbar. An arrow for that beside them went again: the owner hated it
// (builds 126 to 129).
//
// A small window shows its own three buttons on the picture: a tap on those
// brings up the same ones in a row over them ([duoFloatingLights]).
//
// Moving ([DuoMove]): the finger anywhere on the screen drags the window along,
// also lifted and put down again, until the check mark is tapped. DuoDisplay
// moves it (feature "move"). Its corners have a handle each: dragged, they make
// it bigger or smaller (feature "resize"). Snapped to a side it has one bar
// instead (duo_split.dart). For the desktop mode to come as well.
// Or in one go: the finger that lands on blue slides on, and the window goes
// along until it lifts ([DuoMove.carry]; the owner, 2026-12-27). Also up: a swipe up
// from blue doesn't put the big toolbar away, as one from the others does. That
// was clunky (the owner, 2026-12-28, build 126).

import 'dart:async';
import 'dart:math';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/duo/duo_actions.dart';
import 'package:flutter_hbb/duo/duo_apps.dart';
import 'package:flutter_hbb/duo/duo_dock.dart';
import 'package:flutter_hbb/duo/duo_desktop.dart';
import 'package:flutter_hbb/duo/duo_frame.dart';
import 'package:flutter_hbb/duo/duo_freeze.dart';
import 'package:flutter_hbb/duo/duo_icons.dart';
import 'package:flutter_hbb/duo/duo_island.dart';
import 'package:flutter_hbb/duo/duo_library.dart';
import 'package:flutter_hbb/duo/duo_window.dart';
import 'package:flutter_hbb/duo/duo_rail.dart';
import 'package:flutter_hbb/duo/duo_screen_fit.dart';
import 'package:flutter_hbb/duo/duo_split.dart';
import 'package:flutter_hbb/duo/duo_status.dart';
import 'package:flutter_hbb/duo/duo_toolbar.dart';
import 'package:flutter_hbb/duo/duo_windows.dart';
import 'package:flutter_hbb/models/model.dart';

enum DuoLight {
  close('Close window', Color(0xFFFF5F57)),
  minimize('Minimize window', Color(0xFFFEBC2E)),
  full('Full screen', Color(0xFF28C840)),
  move('Move window', Color(0xFF0A84FF));

  final String label;
  final Color color;
  const DuoLight(this.label, this.color);

  String name() => this == full && DuoAppsLink.instance.onWindows
      ? (DuoWindows.instance.free ? 'Maximize' : 'Restore')
      : label;
}

/// The window's own three, in the order that they have there.
List<DuoLight> get _own => DuoAppsLink.instance.onWindows
    ? const [DuoLight.minimize, DuoLight.full, DuoLight.close]
    : const [DuoLight.close, DuoLight.minimize, DuoLight.full];

/// [move] goes to the other end of the [row] from close.
List<DuoLight> _with(List<DuoLight> own, bool move, {required bool row}) =>
    row && DuoAppsLink.instance.onWindows
        ? [if (move) DuoLight.move, ...own]
        : [...own, if (move) DuoLight.move];

/// Where the circles go: in a column left of [button] (right, if there is no
/// room), yellow level with it.
class DuoLightsPlace {
  static const double size = 42, pitch = 54, gap = 16;
  final List<Offset> centers;
  const DuoLightsPlace._(this.centers);

  /// Windows: a row under the big [toolbar], or over it at the bottom of the
  /// screen, that ends where it ends.
  factory DuoLightsPlace.end(Size screen, int n, Rect toolbar) {
    final right = min(toolbar.right, screen.width - 6);
    final dots = Rect.fromLTWH(
        right - 8 - size - (n - 1) * pitch + 6, toolbar.top, 40, 14);
    return DuoLightsPlace.row(dots, screen, n, toolbar);
  }

  /// In a row, the first over the window's own at [dots]; under the big
  /// [toolbar] if that is there, or over it at the bottom of the screen.
  factory DuoLightsPlace.row(Rect dots, Size screen, int n, [Rect? toolbar]) {
    const edge = size / 2 + 14;
    final x = (dots.left + size / 2 - 6)
        .clamp(edge, max(edge, screen.width - edge - (n - 1) * pitch))
        .toDouble();
    var y =
        dots.center.dy.clamp(edge, max(edge, screen.height - edge)).toDouble();
    if (toolbar != null) {
      const half = size / 2 + 8 + 10; // the bar they are on, and a gap
      final under = toolbar.bottom + half;
      y = under + half < screen.height ? under : toolbar.top - half;
    }
    return DuoLightsPlace._(
        [for (var i = 0; i < n; i++) Offset(x + i * pitch, y)]);
  }

  factory DuoLightsPlace(Rect button, Size screen, int n, [Rect? toolbar]) {
    var x = button.left - gap - size / 2;
    if (x < size / 2 + 8) x = button.right + gap + size / 2;
    const edge = size / 2 + 10;
    // Under the big toolbar, unless that is below the button.
    final high = toolbar == null || toolbar.top > button.center.dy
        ? edge
        : max(edge, toolbar.bottom + edge);
    final first = (button.center.dy - pitch)
        .clamp(high, max(high, screen.height - edge - (n - 1) * pitch))
        .toDouble();
    return DuoLightsPlace._(
        [for (var i = 0; i < n; i++) Offset(x, first + i * pitch)]);
  }

  bool get _row => centers.length > 1 && centers[1].dy == centers[0].dy;

  /// The one at the finger, or none.
  int? at(Offset p) {
    for (final (i, c) in centers.indexed) {
      final along = _row ? p.dx - c.dx : p.dy - c.dy;
      final beside = _row ? p.dy - c.dy : p.dx - c.dx;
      if (along.abs() < pitch / 2 && beside.abs() < size * 0.9) {
        return i;
      }
    }
    return null;
  }

  /// The one a tap at [p] is for: a finger that lands beside them still means
  /// the nearest. Null: clearly somewhere else.
  int? near(Offset p) {
    final bar = Rect.fromPoints(centers.first, centers.last);
    if (!bar.inflate(size / 2 + 24).contains(p)) return null;
    var best = 0;
    for (var i = 1; i < centers.length; i++) {
      if ((centers[i] - p).distance < (centers[best] - p).distance) best = i;
    }
    return best;
  }

  /// The dark bar a row is on.
  Rect get bar =>
      Rect.fromPoints(centers.first, centers.last).inflate(size / 2 + 8);

  /// "Quit Safari" for the first one, or [of] them: under a row, beside a column.
  Rect quit(Size screen, double width, [int of = 0]) {
    const h = 46.0;
    final c = centers[max(0, of)];
    if (_row) {
      final below = c.dy + size / 2 + 16;
      final top =
          below + h < screen.height - 8 ? below : c.dy - size / 2 - 16 - h;
      return Rect.fromLTWH(
          (c.dx - size / 2 - 8).clamp(8, max(8, screen.width - width - 8)),
          top,
          width,
          h);
    }
    final left = c.dx - size / 2 - 12 - width;
    return Rect.fromLTWH(
        left >= 8 ? left : c.dx + size / 2 + 12, c.dy - h / 2, width, h);
  }
}

/// What red offers when it is held. Null: nothing to quit.
DuoApp? duoFrontApp() {
  final link = DuoAppsLink.instance;
  return link.apps.where((a) => a.id == link.front).firstOrNull;
}

void _do(DuoLight light, OverlayState overlay, FFI ffi) {
  switch (light) {
    case DuoLight.close:
      duoCloseWindow(ffi);
      break;
    case DuoLight.minimize:
      duoMinimizeWindow(ffi);
      break;
    case DuoLight.full:
      duoFillWindow(ffi);
      break;
    case DuoLight.move:
      DuoToolbar.instance.close('move');
      DuoMove.instance.start(overlay, ffi);
  }
}

/// Which buttons a window has that says it [can] do these.
List<DuoLight> duoLightsFor(List<String> can, {required bool move}) {
  const names = {
    DuoLight.close: 'close',
    DuoLight.minimize: 'min',
    DuoLight.full: 'full'
  };
  return _with([
    for (final l in _own)
      if (can.contains(names[l])) l
  ], move, row: true);
}

/// The big ones over a small window's own, which are at [dots].
void duoFloatingLights(BuildContext context, FFI ffi, Rect dots) {
  final w = DuoWindows.instance;
  final all = !w.free && w.fullLights != null
      ? duoLightsFor(w.fullCan, move: DuoMove.instance.offered)
      : duoLightsFor(DuoFrame.instance.can, move: DuoMove.instance.offered);
  if (all.isEmpty) return;
  final overlay = Overlay.of(context, rootOverlay: true);
  final screen = MediaQuery.of(context).size, bar = DuoToolbar.instance;
  final toolbar = bar.placeWithLights(screen, ffi);
  final place = DuoLightsPlace.row(dots, screen, all.length, toolbar);
  HapticFeedback.mediumImpact();
  late final OverlayEntry entry;
  final loose = ValueNotifier(false);
  var open = true;
  void close() {
    if (!open) return;
    open = false;
    entry.remove();
    bar.lightsClosed();
  }

  entry = OverlayEntry(
      builder: (_) => _Lights(
          all: all,
          place: place,
          row: true,
          toolbar: toolbar,
          from: dots.center,
          hot: ValueNotifier(null),
          stays: ValueNotifier(true),
          quit: ValueNotifier(false),
          loose: loose,
          pick: (i) {
            if (!open) return;
            close();
            _do(all[i], overlay, ffi);
          },
          close: close));
  overlay.insert(entry, below: bar.entry);
  if (toolbar != null) bar.showWithLights(context, ffi, overlay, close, loose);
}

class DuoWindowButton extends StatefulWidget {
  final FFI ffi;
  final Widget child;
  const DuoWindowButton({super.key, required this.ffi, required this.child});

  @override
  State<DuoWindowButton> createState() => _DuoWindowButtonState();
}

class _DuoWindowButtonState extends State<DuoWindowButton> {
  OverlayEntry? _entry;
  late DuoLightsPlace _place;
  late List<DuoLight> _all;
  Rect _button = Rect.zero;
  final _hot = ValueNotifier<int?>(null);
  final _stays = ValueNotifier<bool>(false);
  final _quit = ValueNotifier<bool>(false);
  final _loose = ValueNotifier<bool>(false);
  Offset _from = Offset.zero;
  bool _slid = false;

  /// While the finger is down and it isn't clear yet what it wants.
  Timer? _hold;
  static const _holdFor = Duration(milliseconds: 400);

  void _down(Offset p) {
    _from = p;
    _hold?.cancel();
    _hold = Timer(_holdFor, _held);
  }

  void _held() {
    _hold = null;
    final a = duoFrontApp(), box = context.findRenderObject() as RenderBox?;
    if (box == null) return;
    if (a == null ||
        !duoCanQuit(a.id) &&
            !DuoAppsLink.instance.canHide &&
            !(DuoWindows.instance.canOpenNew && DuoWindows.instance.frontNew)) {
      _open(stays: false); // nothing to offer
      return;
    }
    if (_entry != null) _close();
    DuoToolbar.instance.close('button');
    duoAppBubble(context, a, box.localToGlobal(Offset.zero) & box.size,
        beside: true, short: true, leave: () {});
  }

  /// In laptop mode the button isn't in the rail, and the circles can be to the
  /// right of it.
  bool get _onLeft {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null) return false;
    return box.localToGlobal(Offset.zero).dx - DuoLightsPlace.gap <
        DuoLightsPlace.size + 8;
  }

  bool get _waiting => _hold?.isActive ?? false;
  void _stopWaiting() {
    _hold?.cancel();
    _hold = null;
  }

  bool _open({required bool stays}) {
    if (_entry != null) {
      if (_loose.value) _close(); // that was all it was for
      return false;
    }
    // It came up from the window's own lights: the button puts it away too.
    if (DuoToolbar.instance.active) {
      DuoToolbar.instance.close('button');
      return false;
    }
    return _show(stays: stays);
  }

  bool _show({required bool stays}) {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || _entry != null) return false;
    _button = Rect.fromPoints(box.localToGlobal(Offset.zero),
        box.localToGlobal(box.size.bottomRight(Offset.zero)));
    final screen = MediaQuery.of(context).size, bar = DuoToolbar.instance;
    final toolbar = bar.placeWithLights(screen, widget.ffi);
    final row = toolbar != null;
    _all = _with(_own, DuoMove.instance.offered, row: row);
    final own = row ? DuoFrame.instance.ownLights : null;
    final all = own == null ? null : duoPictureRect(widget.ffi);
    _place = row && DuoAppsLink.instance.onWindows
        ? DuoLightsPlace.end(screen, _all.length, toolbar)
        : row
            ? DuoLightsPlace.row(
                own != null && all != null
                    ? DuoFrame.on(own, all)
                    : toolbar.topLeft & const Size(40, 14),
                screen,
                _all.length,
                toolbar)
            : DuoLightsPlace(_button, screen, _all.length, toolbar);
    _loose.value = false;
    _hot.value = null;
    _stays.value = stays;
    _quit.value = false;
    _slid = false;
    HapticFeedback.mediumImpact();
    _entry = OverlayEntry(
        builder: (_) => _Lights(
            all: _all,
            place: _place,
            row: row,
            toolbar: toolbar,
            loose: _loose,
            from: _button.center,
            hot: _hot,
            stays: _stays,
            quit: _quit,
            pick: _pick,
            close: _close));
    final overlay = Overlay.of(context, rootOverlay: true)
      ..insert(_entry!, below: bar.entry);
    if (toolbar != null) {
      bar.showWithLights(context, widget.ffi, overlay, _close, _loose);
    }
    return true;
  }

  void _close() {
    final e = _entry;
    if (e == null) return;
    _entry = null;
    e.remove();
    DuoToolbar.instance.lightsClosed();
  }

  void _pick(int i) {
    final light = _all[i], ffi = widget.ffi;
    final overlay = Overlay.of(context, rootOverlay: true);
    _close();
    _do(light, overlay, ffi);
  }

  void _slide(Offset p) {
    if (_waiting) {
      if ((p - _from).distance < 10) return;
      _stopWaiting();
      _open(stays: false);
    }
    if (_entry == null) return;
    if (!_slid && (p - _from).distance < 10) return;
    _slid = true;
    final now = _place.at(p);
    if (now == _hot.value) return;
    if (now != null) HapticFeedback.selectionClick();
    _hot.value = now;
  }

  void _letGo() {
    if (_waiting) {
      _stopWaiting();
      _open(stays: true);
      return;
    }
    if (_entry == null) return;
    final i = _hot.value;
    _hot.value = null;
    if (_quit.value) {
      _stays.value = true; // to be answered
    } else if (i != null) {
      _pick(i);
    } else if (_slid) {
      _close();
    } else {
      _stays.value = true;
    }
  }

  @override
  void dispose() {
    _stopWaiting();
    final e = _entry;
    _entry = null;
    if (e != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        e.remove();
        DuoToolbar.instance.lightsClosed();
      });
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Semantics(
        label: 'Window',
        button: true,
        onTap: () => _open(stays: true),
        child: RawGestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          gestures: {
            _Press: GestureRecognizerFactoryWithHandlers<_Press>(
                _Press.new,
                (r) => r
                  ..onDown = _down
                  ..onMove = _slide
                  ..onUp = _letGo
                  // Swiping the rail away, which can begin on this button.
                  ..isMine = ((d) => _onLeft || d.dx < d.dy.abs())
                  ..onLost = () {
                    _stopWaiting();
                    if (!_stays.value) _close();
                  })
          },
          child: widget.child,
        ),
      );
}

/// A finger from the moment it lands, not once it is clear what it does. It is
/// only given up for a swipe that isn't ours.
class _Press extends OneSequenceGestureRecognizer {
  late void Function(Offset) onDown, onMove;
  late VoidCallback onUp, onLost;
  late bool Function(Offset moved) isMine;
  Offset _start = Offset.zero;
  bool _on = false, _sure = false;

  @override
  void addAllowedPointer(PointerDownEvent event) {
    if (_on) return; // one finger at a time
    super.addAllowedPointer(event);
    _on = true;
    _sure = false;
    _start = event.position;
    onDown(event.position);
  }

  @override
  void handleEvent(PointerEvent event) {
    if (!_on) return stopTrackingIfPointerNoLongerDown(event);
    if (event is PointerMoveEvent) {
      final d = event.position - _start;
      if (!_sure && d.distance > 8) {
        if (!isMine(d)) return _lose();
        _sure = true;
        resolve(GestureDisposition.accepted);
      }
      onMove(event.position);
    } else if (event is PointerUpEvent) {
      _on = false;
      resolve(GestureDisposition.accepted);
      stopTrackingPointer(event.pointer);
      onUp();
    } else if (event is PointerCancelEvent) {
      _lose();
    }
  }

  void _lose() {
    if (!_on) return;
    _on = false;
    resolve(GestureDisposition.rejected);
    onLost();
  }

  @override
  void rejectGesture(int pointer) {
    super.rejectGesture(pointer);
    _lose();
    stopTrackingPointer(pointer);
  }

  @override
  void didStopTrackingLastPointer(int pointer) {}

  @override
  String get debugDescription => 'window button';
}

class _Lights extends StatefulWidget {
  final List<DuoLight> all;
  final DuoLightsPlace place;
  final Offset from; // the button
  final ValueNotifier<int?> hot; // a finger is on this one
  final ValueNotifier<bool> stays;
  final ValueNotifier<bool> quit; // red was held
  final void Function(int) pick;
  final VoidCallback close;

  /// Over a window: on a dark bar, so they stand out from it.
  final bool row;

  /// The big toolbar that came up with them.
  final Rect? toolbar;

  /// Only they take the finger, what is beside them is the computer's.
  final ValueNotifier<bool> loose;
  const _Lights(
      {this.row = false,
      this.toolbar,
      required this.loose,
      required this.all,
      required this.place,
      required this.from,
      required this.hot,
      required this.stays,
      required this.quit,
      required this.pick,
      required this.close});

  @override
  State<_Lights> createState() => _LightsState();
}

class _LightsState extends State<_Lights> {
  static const _hold = Duration(milliseconds: 550);
  static const _quitWidth = 200.0;

  final _app = duoFrontApp();
  Timer? _held;
  int? _finger;
  Offset _start = Offset.zero;

  @override
  void initState() {
    super.initState();
    widget.hot.addListener(_hotChanged);
    _hotChanged(); // slid onto one in a single go
  }

  @override
  void dispose() {
    widget.hot.removeListener(_hotChanged);
    _held?.cancel();
    super.dispose();
  }

  void _hotChanged() {
    _held?.cancel();
    final i = widget.hot.value, a = _app;
    if (i == null || widget.all[i] != DuoLight.close || widget.quit.value) {
      return;
    }
    if (a == null || !duoCanQuit(a.id)) return;
    // Windows: the same as close, for an app's only window.
    if (DuoAppsLink.instance.onWindows &&
        DuoWindows.instance.frontAll.length < 2) return;
    _held = Timer(_hold, () {
      HapticFeedback.mediumImpact();
      widget.quit.value = true;
    });
  }

  // The finger from the moment it lands, and wherever it ends up on them: a tap
  // that slid a little was none, one just beside them closed them, and the next
  // one was the window's behind (the owner, 2026-12-24).
  void _down(PointerDownEvent e) {
    if (_finger != null || duoStatusTap(e)) return;
    _finger = e.pointer;
    _start = e.position;
    widget.hot.value = widget.place.near(e.position);
  }

  void _move(PointerMoveEvent e) {
    if (e.pointer != _finger) return;
    final d = e.position - _start, began = widget.place.near(_start);
    if (began != null && !widget.quit.value) {
      final up = widget.row && DuoToolbar.instance.active && d.dx.abs() < -d.dy;
      final blue = widget.all[began] == DuoLight.move;
      if (blue && d.distance > 14) {
        _leave();
        widget.pick(began);
        DuoMove.instance.carry(e.pointer, d, e.position);
        return;
      }
      if (up && !blue && d.dy < -22) {
        _leave();
        DuoToolbar.instance.swipedAway();
        return;
      }
    }
    widget.hot.value = widget.place.near(e.position);
  }

  /// This finger is for something else now.
  void _leave() {
    _finger = null;
    widget.hot.value = null;
  }

  void _up(PointerUpEvent e) {
    if (e.pointer != _finger) return;
    _finger = null;
    final i = widget.hot.value, began = widget.place.near(_start);
    final held = _held != null && !_held!.isActive && widget.quit.value;
    _held = null;
    widget.hot.value = null;
    if (held) return; // "Quit" just came up: it waits for an answer
    if (i != null) {
      widget.pick(i);
    } else if (began == null) {
      widget.close();
    }
  }

  void _cancel(PointerCancelEvent e) {
    if (e.pointer != _finger) return;
    _finger = null;
    widget.hot.value = null;
  }

  Widget _quitButton() {
    final a = _app!;
    final name =
        DuoAppsLink.instance.onWindows ? 'Close all windows' : 'Quit ${a.name}';
    return Semantics(
      label: name,
      button: true,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          widget.close();
          HapticFeedback.mediumImpact();
          DuoAppsLink.instance.quit(a);
        },
        child: DecoratedBox(
          decoration: BoxDecoration(
              color: const Color(0xF02A2C30),
              borderRadius: BorderRadius.circular(23),
              border: Border.all(color: Colors.white12, width: 0.7),
              boxShadow: const [
                BoxShadow(color: Colors.black38, blurRadius: 12)
              ]),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(children: [
              DuoAppIcon(id: a.id, name: a.name, size: 26),
              const SizedBox(width: 10),
              Expanded(
                child: Text(name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textScaler: TextScaler.noScaling,
                    style: const TextStyle(
                        color: Color(0xFFFF6961),
                        fontSize: 17,
                        fontWeight: FontWeight.w600)),
              ),
            ]),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final place = widget.place, all = widget.all, row = widget.row;
    return ValueListenableBuilder<bool>(
      valueListenable: widget.stays,
      builder: (_, stays, child) =>
          IgnorePointer(ignoring: !stays, child: child),
      child: Material(
        type: MaterialType.transparency,
        child: Stack(children: [
          TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: 1),
            duration: const Duration(milliseconds: 130),
            curve: Curves.easeOutBack,
            builder: (_, t, __) => Stack(children: [
              ValueListenableBuilder<bool>(
                valueListenable: widget.loose,
                builder: (_, loose, child) => loose
                    ? Positioned.fromRect(rect: place.bar, child: child!)
                    : Positioned.fill(
                        child: ColoredBox(
                            color: Colors.black.withOpacity(
                                (row ? 0.18 : 0.35) * t.clamp(0.0, 1.0)),
                            child: child)),
                child: Semantics(
                  label: 'Close',
                  button: true,
                  onTap: widget.close,
                  child: Listener(
                      behavior: HitTestBehavior.opaque,
                      onPointerDown: _down,
                      onPointerMove: _move,
                      onPointerUp: _up,
                      onPointerCancel: _cancel),
                ),
              ),
              if (row)
                Positioned.fromRect(
                  rect: Rect.lerp(
                      Rect.fromCenter(
                          center: widget.from, width: 20, height: 12),
                      place.bar,
                      t)!,
                  child: IgnorePointer(
                    child: Opacity(
                      opacity: t.clamp(0, 1),
                      child: DecoratedBox(
                          decoration: BoxDecoration(
                              color: const Color(0xF02A2C30),
                              borderRadius: BorderRadius.circular(
                                  DuoAppsLink.instance.onWindows ? 14 : 40),
                              border: Border.all(
                                  color: Colors.white12, width: 0.7))),
                    ),
                  ),
                ),
              for (final (i, l) in all.indexed)
                Positioned.fromRect(
                  rect: Rect.fromCenter(
                      center: Offset.lerp(widget.from, place.centers[i], t)!,
                      width: DuoLightsPlace.pitch,
                      height: DuoLightsPlace.pitch),
                  child: IgnorePointer(
                    child: Opacity(
                      opacity: t.clamp(0, 1),
                      child: Semantics(
                        label: l.name(),
                        button: true,
                        onTap: () => widget.pick(i),
                        child: ValueListenableBuilder<int?>(
                          valueListenable: widget.hot,
                          builder: (_, hot, child) => AnimatedScale(
                              scale: hot == i ? 1.2 : 1,
                              duration: const Duration(milliseconds: 110),
                              child: child),
                          child: Center(child: DuoLightCircle(l)),
                        ),
                      ),
                    ),
                  ),
                ),
            ]),
          ),
          ValueListenableBuilder<bool>(
            valueListenable: widget.quit,
            builder: (context, quit, _) => !quit || _app == null
                ? const SizedBox.shrink()
                : Positioned.fromRect(
                    rect: place.quit(MediaQuery.of(context).size, _quitWidth,
                        all.indexOf(DuoLight.close)),
                    child: _quitButton()),
          ),
        ]),
      ),
    );
  }
}

/// The app in front with the window's three buttons over its top, for the
/// button they come out of: nothing else says which app is in front once the
/// menu pill is hidden (the owner). the owner's design, Figma "Window Button", with a
/// version for the [glass] rail and one for the black column. [plain]: the
/// size of the drawn window shown without an app.
class DuoFrontAppIcon extends StatelessWidget {
  final double size, plain;
  final bool glass;
  const DuoFrontAppIcon(
      {super.key, required this.size, required this.plain, this.glass = false});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: Listenable.merge([DuoAppsLink.instance, DuoWindows.instance]),
      builder: (_, __) {
        final a = duoFrontApp();
        if (a == null) return DuoSvgIcon(DuoSvg.window, width: plain);
        final k = size / 36; // drawn at 36
        final r = Radius.circular(9 * k);
        final below = BorderRadius.vertical(bottom: r);
        return SizedBox.square(
          dimension: size,
          child: Stack(children: [
            // Behind the icon, which lets it through.
            Positioned.fill(
              top: glass ? 10 * k : 0,
              child: DecoratedBox(
                  decoration: BoxDecoration(
                      color: kDuoGlassInk,
                      borderRadius: glass ? below : BorderRadius.all(r),
                      border: glass
                          ? null
                          : Border.all(
                              color: Colors.white.withOpacity(0.38),
                              width: 0.5 * k))),
            ),
            Opacity(
              opacity: 0.7,
              child: ClipRRect(
                  borderRadius: BorderRadius.all(r),
                  // A Mac's tile up to the edge: DuoAppIcon leaves a sliver.
                  child: Transform.scale(
                      scale: DuoAppsLink.instance.iconsHaveMargin ? 1.036 : 1,
                      child: DuoAppIcon(id: a.id, name: a.name, size: size))),
            ),
            Positioned(
              left: 0,
              right: 0,
              top: 0,
              height: 10 * k,
              child: DecoratedBox(
                  decoration: BoxDecoration(
                      color:
                          glass ? kDuoGlassInk.withOpacity(0.9) : kDuoRailGlass,
                      borderRadius: BorderRadius.vertical(top: r))),
            ),
            if (DuoAppsLink.instance.onWindows)
              // Over the whole width, the last one on red as in a window there.
              Positioned(
                left: 0,
                right: 0,
                top: 0,
                height: 10 * k,
                child: ClipRRect(
                  borderRadius: BorderRadius.vertical(top: r),
                  child: Row(children: [
                    for (final l in _own)
                      Expanded(
                        child: ColoredBox(
                          color: l == DuoLight.close
                              ? _closeRed
                              : Colors.transparent,
                          child: SizedBox.expand(
                              child: Center(
                                  child: CustomPaint(
                                      size: Size.square(6 * k),
                                      painter: DuoCaptionSign(l,
                                          line: 1.1 * k,
                                          back: !DuoWindows.instance.free)))),
                        ),
                      ),
                  ]),
                ),
              )
            else
              for (final (i, l) in DuoLight.values.take(3).indexed)
                Positioned(
                  left: (5 + 9.5 * i) * k,
                  top: 1.5 * k,
                  width: 7 * k,
                  height: 7 * k,
                  child: DecoratedBox(
                      decoration: BoxDecoration(
                          color: l.color, shape: BoxShape.circle)),
                ),
            if (glass)
              Positioned.fill(
                top: 10 * k,
                child: DecoratedBox(
                    decoration: BoxDecoration(
                        borderRadius: below,
                        border:
                            Border.all(color: kDuoGlassInk, width: 0.2 * k))),
              ),
          ]),
        );
      });
}

/// One of the Mac's window buttons, with its sign in it.
class DuoLightCircle extends StatelessWidget {
  final DuoLight light;
  final double size;
  const DuoLightCircle(this.light,
      {super.key, this.size = DuoLightsPlace.size});

  /// One of Windows', as big as the circles.
  Widget _windows() => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: switch (light) {
            DuoLight.close => _closeRed,
            DuoLight.move => const Color(0xFF0067C0),
            _ => const Color(0xFF45484F),
          },
          borderRadius: BorderRadius.circular(8),
          boxShadow: const [
            BoxShadow(
                color: Colors.black38, blurRadius: 12, offset: Offset(0, 3))
          ],
        ),
        child: light == DuoLight.move
            ? Icon(Icons.open_with, color: Colors.white, size: size * 0.52)
            : Center(
                child: CustomPaint(
                    size: Size.square(size * 0.36),
                    painter: DuoCaptionSign(light,
                        line: 1.7, back: !DuoWindows.instance.free))),
      );

  @override
  Widget build(BuildContext context) => DuoAppsLink.instance.onWindows
      ? _windows()
      : Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            color: light.color,
            shape: BoxShape.circle,
            border: Border.all(color: Colors.black12, width: 0.7),
            boxShadow: const [
              BoxShadow(
                  color: Colors.black38, blurRadius: 12, offset: Offset(0, 3))
            ],
          ),
          child: light == DuoLight.move
              ? Icon(Icons.open_with, color: Colors.white, size: size * 0.52)
              : CustomPaint(painter: _LightSign(light)),
        );
}

/// The red of Windows' close button.
const _closeRed = Color(0xFFC42B1C);

/// The signs on Windows' buttons, with thin lines. [back]: the window fills the
/// screen, so the middle one makes it smaller.
class DuoCaptionSign extends CustomPainter {
  final DuoLight light;
  final double line;
  final bool back;
  const DuoCaptionSign(this.light, {required this.line, this.back = false});

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = line
      ..strokeCap = StrokeCap.round;
    final w = size.width, h = size.height;
    RRect box(double x, double y, double side) => RRect.fromRectAndRadius(
        Rect.fromLTWH(x, y, side, side), Radius.circular(side * 0.16));
    switch (light) {
      case DuoLight.minimize:
        canvas.drawLine(Offset(0, h / 2), Offset(w, h / 2), p);
      case DuoLight.close:
        canvas.drawLine(Offset.zero, Offset(w, h), p);
        canvas.drawLine(Offset(w, 0), Offset(0, h), p);
      default:
        if (!back) {
          canvas.drawRRect(box(0, 0, w), p);
          return;
        }
        // The one behind shows only its upper right.
        canvas.drawRRect(box(0, h * 0.24, w * 0.76), p);
        canvas.drawPath(
            Path()
              ..moveTo(w * 0.26, 0)
              ..lineTo(w * 0.84, 0)
              ..quadraticBezierTo(w, 0, w, h * 0.16)
              ..lineTo(w, h * 0.74),
            p);
    }
  }

  @override
  bool shouldRepaint(DuoCaptionSign old) =>
      old.light != light || old.back != back || old.line != line;
}

/// As the Mac draws them when the pointer is near.
class _LightSign extends CustomPainter {
  final DuoLight light;
  const _LightSign(this.light);

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero), r = size.width * 0.18;
    final line = Paint()
      ..color = Color.lerp(light.color, Colors.black, 0.62)!
      ..strokeWidth = size.width * 0.085
      ..strokeCap = StrokeCap.round;
    switch (light) {
      case DuoLight.close:
        canvas.drawLine(c + Offset(-r, -r), c + Offset(r, r), line);
        canvas.drawLine(c + Offset(r, -r), c + Offset(-r, r), line);
        break;
      case DuoLight.minimize:
        canvas.drawLine(
            c + Offset(-r * 1.25, 0), c + Offset(r * 1.25, 0), line);
        break;
      default:
        // Two corners, pointing outwards.
        final a = r * 1.15, k = r * 1.45;
        for (final s in const [1.0, -1.0]) {
          canvas.drawPath(
              Path()
                ..moveTo(c.dx - a * s, c.dy - a * s)
                ..lineTo(c.dx - a * s + k * s, c.dy - a * s)
                ..lineTo(c.dx - a * s, c.dy - a * s + k * s)
                ..close(),
              line);
        }
    }
  }

  @override
  bool shouldRepaint(_LightSign old) => old.light != light;
}

// ---------------------------------------------------------------- moving

class DuoMove {
  static final DuoMove instance = DuoMove._();
  DuoMove._();

  OverlayEntry? _entry;
  FFI? _ffi;
  double? _scale; // the computer's points per point here
  Offset _by = Offset.zero;
  Timer? _next;
  String? _corner;

  bool get moving => _entry != null;

  /// There is a window in front that doesn't fill the screen.
  bool get usable {
    final w = DuoWindows.instance;
    return w.free &&
        (w.sample || DuoLibrary.instance.features.contains('move'));
  }

  /// The blue button is there: also for a full window on the unfolded phone,
  /// which gets its smaller size first (the owner).
  bool get offered => usable || _shrinks;

  bool get _shrinks {
    final w = DuoWindows.instance;
    return !w.free &&
        (duoPhoneOpen || DuoDesktop.on) &&
        w.fullCan.contains('resize') &&
        DuoLibrary.instance.features.contains('move-full');
  }

  void _send(Map<String, dynamic> m) =>
      DuoLibrary.instance.send?.call({'cmd': 'move', ...m});

  /// The window can have another size, and so can the computer give it.
  bool get resizes =>
      DuoWindows.instance.sample ||
      DuoLibrary.instance.features.contains('resize') &&
          (!_open || DuoFrame.instance.can.contains('resize'));

  /// DuoDisplay knows about the unfolded phone: other windows, snapping.
  bool get _open => DuoLibrary.instance.features.contains('unfolded');

  Rect? get picture => _ffi == null ? null : duoPictureRect(_ffi!);

  /// The window on the phone.
  Rect? get window {
    final at = DuoFrame.instance.known ? DuoFrame.instance.at : null;
    final all = _ffi == null ? null : duoPictureRect(_ffi!);
    return at == null || all == null ? null : DuoFrame.on(at, all);
  }

  /// The side it is snapped to, if that is something here.
  DuoSide? get dock => DuoLibrary.instance.features.contains('split')
      ? DuoFrame.instance.dock
      : null;

  /// The other windows, in the free half.
  final beside = ValueNotifier<DuoBeside?>(null);
  int _asked = 0;

  /// One is on its way to the free half, or the choice is: no + meanwhile.
  final filling = ValueNotifier<bool>(false);
  Timer? _filled;

  void _fills(Duration most) {
    filling.value = true;
    _filled?.cancel();
    _filled = Timer(most, () => filling.value = false);
  }

  /// None any more, until the next snap or the +.
  void skip() {
    _asked++;
    beside.value = null;
    _filled?.cancel();
    filling.value = false;
  }

  /// The free half beside a window that is snapped alone, in parts of the
  /// computer's screen: there is a + in it (the owner, build 118).
  Rect? get empty {
    final f = DuoFrame.instance, side = dock, at = f.at;
    if (!moving ||
        !_several ||
        !f.known ||
        f.pair ||
        side == null ||
        at == null ||
        beside.value != null ||
        filling.value) return null;
    return side.rest(const Rect.fromLTWH(0, 0, 1, 1), side.edge(at));
  }

  /// The +: the same choice as right after the snap.
  void offer() {
    final r = empty;
    if (r == null) return;
    HapticFeedback.selectionClick();
    _offer({
      'n': DuoFrame.instance.n,
      'to': dock!.name,
      'rest': [r.left, r.top, r.width, r.height],
    });
  }

  /// Snapped, with nothing else snapped across from it.
  Future<void> _offer(Map<String, dynamic> m) async {
    skip();
    final me = _asked, side = DuoSide.of(m['to']);
    if (side == null || m['taken'] == true || !_several) return;
    _fills(const Duration(seconds: 3));
    await DuoWindows.instance.refresh();
    if (me != _asked || !moving) return;
    final r = [for (final d in m['rest'] as List) (d as num).toDouble()];
    final all = [
      for (final c in DuoWindows.instance.cards(DuoAppsLink.instance.apps))
        if (c.n != 0 && c.n != m['n']) c
    ];
    if (all.isEmpty && !opensApps) return;
    _filled?.cancel();
    filling.value = false;
    beside.value = DuoBeside(side, Rect.fromLTWH(r[0], r[1], r[2], r[3]), all);
  }

  /// Also an app that isn't open can go there.
  bool get opensApps =>
      DuoLibrary.instance.features.contains('split-apps') ||
      DuoWindows.instance.sample;

  void putApp(String id) {
    skip();
    _fills(const Duration(seconds: 6)); // it may have to open first
    _send({'fillApp': id});
  }

  /// This one there, please.
  void put(DuoCard c) {
    skip();
    _fills(const Duration(seconds: 3));
    _send({'fill': c.n});
  }

  static const edge = 'edge';

  /// A finger is on a corner (tl, tr, bl, br), on the bar ([edge]), or on the
  /// rest. Each time from where the window is now.
  void grab(String? corner) {
    _corner = corner;
    _by = Offset.zero;
    _next?.cancel();
    _next = null;
    _send({
      'begin': true,
      if (corner == edge) 'edge': true else if (corner != null) 'corner': corner
    });
  }

  // ------------------------------------------------------- moved in one go

  int? _carrier; // the finger that came from the blue button
  Timer? _rest;
  bool _dropped = false; // lifted before the computer had the window

  /// A finger that is still down since the blue button has the window. True a
  /// little longer, until it is clear that it stays where it is.
  final carried = ValueNotifier<bool>(false);
  bool get carrying => _carrier != null;

  /// Right after [start]: [pointer] has already gone [by].
  void carry(int pointer, Offset by, Offset at) {
    if (!moving) return;
    _carrier = pointer;
    carried.value = true;
    _counted = at;
    GestureBinding.instance.pointerRouter.addRoute(pointer, _carry);
    drag(by, at);
  }

  Offset? _counted;

  void _carry(PointerEvent e) {
    // The move that began it comes by here as well.
    final counted = _counted;
    _counted = null;
    if (e is PointerMoveEvent) {
      if (e.position != counted) drag(e.delta, e.position);
      return;
    }
    if (e is! PointerUpEvent && e is! PointerCancelEvent) return;
    _endCarry();
    if (_scale == null) {
      _dropped = true; // see handle
    } else {
      letGo(lifted: true);
    }
    // Done, unless it was snapped: then there is more to choose.
    _rest = Timer(const Duration(milliseconds: 900), () {
      final more = dock != null || beside.value != null || filling.value;
      if (more || _scale == null) {
        carried.value = false;
      } else {
        done();
      }
    });
  }

  void _endCarry() {
    final p = _carrier;
    if (p == null) return;
    _carrier = null;
    GestureBinding.instance.pointerRouter.removeRoute(p, _carry);
  }

  /// Another finger goes on with it, as after a tap on blue.
  void touched() {
    _rest?.cancel();
    carried.value = false;
  }

  /// The last bit is still to be told.
  void letGo({bool lifted = false}) {
    if (_next != null) {
      _next!.cancel();
      _tell();
    }
    _finger = null;
    if (lifted && _open) _send({'drop': true});
  }

  Offset? _finger;

  /// A tap at [p] beside the window. Another one there takes its place, else
  /// that is it (the owner). Only the unfolded phone shows more than one.
  void tapped(Offset p) {
    final w = window, all = _ffi == null ? null : duoPictureRect(_ffi!);
    if (!_several || w == null || all == null) return;
    if (w.inflate(14).contains(p)) return;
    if (!_open || !all.contains(p)) return done();
    HapticFeedback.selectionClick();
    _corner = null;
    _by = Offset.zero;
    _send({
      'begin': true,
      'at': [
        (p.dx - all.left) / all.width,
        (p.dy - all.top) / all.height,
      ]
    });
  }

  /// A regular iPhone has one app at a time, until one is snapped with the button
  /// in the rail: then the computer behaves as for the unfolded Duo (the owner,
  /// 2026-12-27). Another app picked later ends it.
  final snapped = ValueNotifier<bool>(false);

  /// More than one window at a time shows.
  bool get _several => duoPhoneOpen || snapped.value || DuoDesktop.on;

  /// Regular iPhones have the button, the unfolded Duo and an iPad too since
  /// 2026-12-28. Never the folded Duo (the owner, 2026-12-27).
  bool get hasButton =>
      (duoOnRegularPhone || duoPhoneOpen) &&
      !DuoDesktop.on &&
      DuoLibrary.instance.features.contains('snap-front');

  bool _snaps = false; // began with the button

  /// It began with the button for a window that was snapped: [offer] as soon as
  /// the computer has it.
  bool _offers = false;

  void snapButton(OverlayState overlay, FFI ffi) {
    if (moving) return;
    if (snapped.value) {
      HapticFeedback.mediumImpact();
      return unsnap();
    }
    if (!hasButton) return;
    HapticFeedback.selectionClick();
    // Unfolded there are several windows anyway: nothing to come back from.
    snapped.value = !duoPhoneOpen;
    // One that is snapped already stays where it is, and the others come up in
    // the free half, if there is one (the owner, build 128).
    if (duoPhoneOpen && dock != null) {
      _offers = !DuoFrame.instance.pair;
      start(overlay, ffi);
      return;
    }
    start(overlay, ffi, snap: true);
  }

  /// One app at a time again: the one in front fills the screen.
  void unsnap() {
    if (!snapped.value) return;
    done();
    snapped.value = false;
    duoTellPosture();
    DuoFrame.instance.moved();
  }

  /// The check mark that ends it is in the middle of the right side. [snap]: the
  /// window goes to the upper half first, or the left one.
  void start(OverlayState overlay, FFI ffi, {bool snap = false}) {
    if (moving) return;
    _ffi = ffi;
    _snaps = snap;
    _by = Offset.zero;
    _corner = null;
    _scale = DuoWindows.instance.sample ? 1 : null;
    duoCover(true); // our own buttons go meanwhile
    _entry = OverlayEntry(builder: (_) => const _MoveLayer());
    overlay.insert(_entry!);
    DuoFrame.instance.moved(); // no blur meanwhile
    _send(
        snap ? {'snap': true} : {'begin': true, if (_shrinks) 'shrink': true});
  }

  void drag(Offset d, Offset finger) {
    _by += d;
    _finger = finger;
    // Not more often than the screen shows it.
    _next ??= Timer(const Duration(milliseconds: 16), _tell);
  }

  void _tell() {
    _next = null;
    final k = _scale;
    if (k == null || !moving) return;
    final all = _ffi == null ? null : duoPictureRect(_ffi!), f = _finger;
    _send({
      'x': (_by.dx * k) + .0,
      'y': (_by.dy * k) + .0,
      if (_open && f != null && all != null && !all.isEmpty)
        'finger': [
          (f.dx - all.left) / all.width + .0,
          (f.dy - all.top) / all.height + .0,
        ]
    });
  }

  void done() {
    if (!moving) return;
    letGo();
    _send({'end': true});
    HapticFeedback.mediumImpact();
    _close();
  }

  /// The connection ended.
  void reset() {
    _close();
    snapped.value = false;
  }

  void _close() {
    skip();
    _offers = false;
    _endCarry();
    _dropped = false;
    touched();
    _next?.cancel();
    _next = null;
    final e = _entry;
    if (e == null) return;
    _entry = null;
    e.remove();
    duoCover(false);
    DuoFrame.instance.moved();
  }

  bool handle(Map<String, dynamic> m) {
    if (m['type'] == 'snap') {
      HapticFeedback.selectionClick(); // the white outline is on the computer
      return true;
    }
    if (m['type'] == 'snapped') {
      if (moving) _offer(m);
      return true;
    }
    if (m['type'] != 'move') return false;
    if (!moving) return true;
    if (m['none'] == true) {
      done();
      return true;
    }
    if (m['ok'] != true && _corner != null) {
      showToast("That window can't be resized");
      return true;
    }
    if (m['ok'] != true) {
      _close();
      final snap = _snaps && DuoFrame.instance.dock == null;
      if (snap) unsnap();
      showToast(
          snap ? "That window can't be snapped" : "That window can't be moved");
      return true;
    }
    final at = _ffi == null ? null : duoPictureRect(_ffi!);
    _scale =
        at == null || at.isEmpty ? 1 : (m['w'] as num).toDouble() / at.width;
    if (_offers) {
      _offers = false;
      offer();
    }
    // The finger was there first.
    if (carrying || _dropped) {
      _next?.cancel();
      _tell();
    }
    if (_dropped) {
      _dropped = false;
      letGo(lifted: true);
    }
    return true;
  }
}

class _MoveLayer extends StatefulWidget {
  const _MoveLayer();

  @override
  State<_MoveLayer> createState() => _MoveLayerState();
}

class _MoveLayerState extends State<_MoveLayer> {
  static const _corners = ['tl', 'tr', 'bl', 'br'];
  int? _finger;
  bool _moved = false;

  // The corners' handles go while a finger moves things: the computer says only
  // ten times a second where the window is.
  bool _away = false;
  Timer? _back;

  // The bar goes with the finger; the windows come after it.
  double? _bar;
  Timer? _barBack;
  Size? _screen;

  DuoMove get move => DuoMove.instance;

  @override
  void initState() {
    super.initState();
    _moved = _away = move.carried.value;
    move.carried.addListener(_carried);
  }

  void _carried() {
    if (!mounted) return;
    setState(() {
      _moved = true;
      _away = move.carried.value;
    });
  }

  @override
  void dispose() {
    move.carried.removeListener(_carried);
    _back?.cancel();
    _barBack?.cancel();
    super.dispose();
  }

  void _down(PointerDownEvent e, String? corner) {
    if (_finger != null || move.carrying) return;
    move.touched();
    _finger = e.pointer;
    _onBar = corner == DuoMove.edge;
    _barBack?.cancel();
    final w = move.window, dock = move.dock;
    _bar = _onBar && w != null && dock != null ? dock.edge(w) : null;
    _start = e.position;
    _slid = false;
    if (corner == null && _beside(e.position)) return; // see _up
    move.grab(corner);
  }

  Offset _start = Offset.zero;
  bool _slid = false, _onBar = false;
  (Duration, Offset)? _tap;

  /// On the unfolded phone a tap beside the window is something else than the
  /// start of a drag.
  bool _beside(Offset p) =>
      move._several && !(move.window?.inflate(14).contains(p) ?? true);

  void _drag(PointerMoveEvent e) {
    if (e.pointer != _finger) return;
    if (!_slid) {
      if ((e.position - _start).distance < 8) return;
      _slid = true;
      if (!_onBar) move.skip(); // it is pulled out
      if (_beside(_start)) move.grab(null);
    }
    if (!_moved || !_away) {
      _back?.cancel();
      setState(() => _moved = _away = true);
    }
    final dock = move.dock, all = move.picture;
    if (_bar case final b? when dock != null && all != null) {
      final d = dock.across ? e.delta.dx : e.delta.dy;
      setState(() => _bar = b + d);
    }
    move.drag(e.delta, e.position);
  }

  void _up(PointerEvent e) {
    if (e.pointer != _finger) return;
    _finger = null;
    if (!_slid && e is PointerUpEvent) {
      final p = e.position, last = _tap;
      _tap = null;
      if (move.window?.inflate(14).contains(p) ?? false) {
        // Twice on the window: done, like the check mark (the owner).
        if (last != null &&
            e.timeStamp - last.$1 < const Duration(milliseconds: 400) &&
            (p - last.$2).distance < 40) return move.done();
        _tap = (e.timeStamp, p);
      }
      move.tapped(p);
      return;
    }
    move.letGo(lifted: true);
    _barBack = Timer(const Duration(milliseconds: 500), () {
      if (mounted) setState(() => _bar = null);
    });
    _back?.cancel();
    _back = Timer(const Duration(milliseconds: 260), () {
      if (mounted) setState(() => _away = false);
    });
  }

  /// Where the free edge is, as far as the windows go: 20 to 80 %.
  double _edge(DuoSide dock, Rect window) {
    final b = _bar, all = move.picture;
    if (b == null || all == null) return dock.edge(window);
    final (from, long) =
        dock.across ? (all.left, all.width) : (all.top, all.height);
    return b.clamp(from + long * 0.2, from + long * 0.8);
  }

  Widget _edgeBar(DuoSide dock, Rect window, Size screen) {
    const touch = 56.0;
    final at = _edge(dock, window);
    final right = screen.width - duoRailBandWidth(MediaQuery.of(context));
    final long = min(260.0, (dock.across ? window.height : window.width) * 0.7);
    final c = dock.across
        ? Offset(at.clamp(20, right - 20), window.center.dy)
        : Offset(window.center.dx, at.clamp(20, screen.height - 20));
    return Positioned.fromRect(
      rect: Rect.fromCenter(
          center: c,
          width: dock.across ? touch : long,
          height: dock.across ? long : touch),
      child: AnimatedOpacity(
        opacity: _away && !_onBar ? 0 : 1,
        duration: const Duration(milliseconds: 120),
        child: Semantics(
          label: DuoFrame.instance.pair ? 'Resize both windows' : 'Resize',
          child: Listener(
            behavior: HitTestBehavior.opaque,
            onPointerDown: (e) => _down(e, DuoMove.edge),
            onPointerMove: _drag,
            onPointerUp: _up,
            onPointerCancel: _up,
            child: CustomPaint(painter: DuoEdgePainter(dock.across)),
          ),
        ),
      ),
    );
  }

  /// The other windows, beside the snapped one and its bar.
  Widget _others(DuoBeside b, Size screen) {
    final all = move.picture, w = move.window;
    if (all == null) return const SizedBox.shrink();
    var r = DuoFrame.on(b.rest, all);
    // Turned, it is at another side.
    final side = move.dock ?? b.side;
    if (side != b.side) r = all;
    if (w != null && move.dock != null) r = side.rest(r, _edge(side, w));
    r = r.intersect(Offset.zero & screen);
    if (r.width < 90 || r.height < 90) return const SizedBox.shrink();
    return Positioned.fromRect(
      rect: r,
      child: DuoBesidePanel(
          key: ObjectKey(b),
          beside: DuoBeside(side, b.rest, b.all),
          below:
              duoFullScreen && r.overlaps(_check(screen).deflate(20)) ? 84 : 0,
          pick: move.put,
          pickApp: move.opensApps ? move.putApp : null),
    );
  }

  static const _checkSize = 56.0;

  /// In the side rail view it is beside the picture's middle, else at the bottom
  /// (the owner). Between two halves it only touches them, and the one with the other
  /// windows needs no room for it (the owner: "a bunch of blank space").
  Rect _check(Size screen) {
    const s = _checkSize;
    return duoFullScreen
        ? Rect.fromLTWH(
            (screen.width - s) / 2,
            screen.height -
                s -
                max(MediaQuery.of(context).viewPadding.bottom, 16) -
                12,
            s,
            s)
        : Rect.fromLTWH(screen.width - 14 - s, (screen.height - s) / 2, s, s);
  }

  /// In the middle of the empty half.
  Widget _plus(Rect rest, Size screen) {
    final all = move.picture;
    if (all == null) return const SizedBox.shrink();
    final r = DuoFrame.on(rest, all).intersect(Offset.zero & screen);
    if (r.width < 90 || r.height < 90) return const SizedBox.shrink();
    return Positioned.fromRect(
      rect: Rect.fromCenter(center: r.center, width: 72, height: 72),
      child: IgnorePointer(
        ignoring: _away,
        child: AnimatedOpacity(
          opacity: _away ? 0 : 1,
          duration: const Duration(milliseconds: 120),
          child: DuoSnapPlus(onTap: move.offer),
        ),
      ),
    );
  }

  Widget _handle(String corner, Rect window, Size screen) {
    const touch = 60.0;
    final left = corner.endsWith('l'), top = corner.startsWith('t');
    // Also there when the window's corner is off the screen.
    final x = (left ? window.left : window.right).clamp(
        20, screen.width - duoRailBandWidth(MediaQuery.of(context)) - 20);
    final y = (top ? window.top : window.bottom).clamp(20, screen.height - 20);
    return Positioned(
      left: x - touch / 2,
      top: y - touch / 2,
      width: touch,
      height: touch,
      child: AnimatedOpacity(
        opacity: _away ? 0 : 1,
        duration: const Duration(milliseconds: 120),
        child: Semantics(
          label: 'Resize, ${top ? 'top' : 'bottom'} ${left ? 'left' : 'right'}',
          child: Listener(
            behavior: HitTestBehavior.opaque,
            onPointerDown: (e) => _down(e, corner),
            onPointerMove: _drag,
            onPointerUp: _up,
            onPointerCancel: _up,
            child: CustomPaint(painter: DuoCornerPainter(left, top)),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    const size = _checkSize;
    final screen = MediaQuery.of(context).size;
    // Folded there is only one window.
    if (_screen != null && _screen != screen && !move._several) {
      WidgetsBinding.instance.addPostFrameCallback((_) => move.skip());
    }
    _screen = screen;
    return Material(
      type: MaterialType.transparency,
      child: Stack(children: [
        Positioned.fill(
          child: Listener(
            behavior: HitTestBehavior.opaque,
            onPointerDown: (e) => _down(e, null),
            onPointerMove: _drag,
            onPointerUp: _up,
            onPointerCancel: _up,
          ),
        ),
        Positioned.fill(
          child: ListenableBuilder(
            listenable: Listenable.merge(
                [move.beside, move.filling, DuoFrame.instance, duoResizing]),
            // Not while the phone is being turned: where the windows are isn't
            // known until the computer's screen has followed (the owner).
            builder: (_, __) =>
                switch (duoResizing.value ? null : move.beside.value) {
              final b? => Stack(children: [_others(b, screen)]),
              null => switch (duoResizing.value ? null : move.empty) {
                  final r? => Stack(children: [_plus(r, screen)]),
                  null => const SizedBox.shrink(),
                },
            },
          ),
        ),
        if (move.resizes)
          Positioned.fill(
            child: ListenableBuilder(
              listenable: Listenable.merge([DuoFrame.instance, duoResizing]),
              builder: (_, __) {
                final w = move.window;
                if (w == null || duoResizing.value)
                  return const SizedBox.shrink();
                if (move.dock case final d?) {
                  return Stack(children: [_edgeBar(d, w, screen)]);
                }
                return Stack(children: [
                  for (final c in _corners) _handle(c, w, screen)
                ]);
              },
            ),
          ),
        Positioned(
          left: 0,
          right: 0,
          top: MediaQuery.of(context).padding.top + 20,
          child: IgnorePointer(
            // Not over the other windows' names.
            child: ValueListenableBuilder(
              valueListenable: move.beside,
              builder: (_, beside, hint) => AnimatedOpacity(
                opacity: _moved || beside != null ? 0 : 1,
                duration: const Duration(milliseconds: 250),
                child: hint,
              ),
              child: Center(
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
                  decoration: BoxDecoration(
                      color: const Color(0xE62A2C30),
                      borderRadius: BorderRadius.circular(22)),
                  child: Text(
                      move.resizes && move.dock != null
                          ? 'Drag to move, the bar to resize. Double tap: done'
                          : move.resizes
                              ? 'Drag to move, a corner to resize. Double tap: done'
                              : 'Drag anywhere to move the window',
                      style:
                          const TextStyle(color: Colors.white, fontSize: 16)),
                ),
              ),
            ),
          ),
        ),
        if (!move.carried.value)
          Positioned.fromRect(
            rect: _check(screen),
            child: Semantics(
              label: 'Done moving',
              button: true,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: move.done,
                child: Container(
                  width: size,
                  height: size,
                  decoration: BoxDecoration(
                      color: DuoLight.move.color,
                      shape: BoxShape.circle,
                      boxShadow: const [
                        BoxShadow(color: Colors.black38, blurRadius: 12)
                      ]),
                  child: const Icon(Icons.check, color: Colors.white, size: 30),
                ),
              ),
            ),
          ),
      ]),
    );
  }
}

/// A corner of the window to drag: only a blue rounded corner, a little away
/// from the window's own, like that of a text field. The window's corner is in
/// the middle.
class DuoCornerPainter extends CustomPainter {
  final bool left, top;
  const DuoCornerPainter(this.left, this.top);

  static const double away = 7, radius = 20, tail = 5;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.translate(size.width / 2, size.height / 2);
    canvas.scale(left ? 1 : -1, top ? 1 : -1);
    // As the top left one.
    const e = -away, r = radius;
    final p = Path()
      ..moveTo(e, e + r + tail)
      ..lineTo(e, e + r)
      ..arcToPoint(const Offset(e + r, e), radius: const Radius.circular(r))
      ..lineTo(e + r + tail, e);
    Paint line(double w, Color c) => Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = w
      ..color = c;
    canvas.drawPath(p, line(5.5, Colors.black26)); // on a blue wallpaper
    canvas.drawPath(p, line(4, DuoLight.move.color));
  }

  @override
  bool shouldRepaint(DuoCornerPainter old) =>
      old.left != left || old.top != top;
}
