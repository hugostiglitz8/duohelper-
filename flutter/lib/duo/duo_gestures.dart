// DuoDesk: Yosei's gestures over the remote desktop (iPhone).
//
// duo_gesture_engine.dart recognises them; this file does them on the
// computer, keeps their settings, and shows the settings + list sheet.
// Replaces RustDesk's RawTouchGestureDetectorRegion, whose two-finger pinch
// zoomed the whole desktop. Here a pinch goes to the app on the computer.
//
// Pinch per computer: Windows takes RustDesk's own touch-scale message. A Mac
// or Linux host ignores that, so it gets Cmd/Ctrl plus and minus, in steps.
// On the phone's trackpads (laptop mode, the keypad) DuoDisplay makes a Mac
// trackpad's own gestures of them (feature "gesture"): pinch, turn, smart zoom,
// scrolling that Safari goes back a page with.
// "Real Touches" (the owner's yes on 2026-12-28, off at first): in touch mode a
// Windows computer gets the fingers of a swipe or pinch themselves (feature
// "touch" of DuoHelper), so it scrolls, glides and zooms as a tablet does.

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/duo/duo_actions.dart';
import 'package:flutter_hbb/duo/duo_apps.dart';
import 'package:flutter_hbb/duo/duo_context.dart';
import 'package:flutter_hbb/duo/duo_desktop.dart';
import 'package:flutter_hbb/duo/duo_dock.dart';
import 'package:flutter_hbb/duo/duo_frame.dart';
import 'package:flutter_hbb/duo/duo_gesture_engine.dart';
import 'package:flutter_hbb/duo/duo_landing.dart';
import 'package:flutter_hbb/duo/duo_laptop.dart';
import 'package:flutter_hbb/duo/duo_library.dart';
import 'package:flutter_hbb/duo/duo_lights.dart';
import 'package:flutter_hbb/duo/duo_mode_hint.dart';
import 'package:flutter_hbb/duo/duo_monitor.dart';
import 'package:flutter_hbb/duo/duo_freeze.dart';
import 'package:flutter_hbb/duo/duo_pan.dart';
import 'package:flutter_hbb/duo/duo_screen_fit.dart';
import 'package:flutter_hbb/duo/duo_stretch.dart';
import 'package:flutter_hbb/duo/duo_pill.dart';
import 'package:flutter_hbb/duo/duo_pointer_away.dart';
import 'package:flutter_hbb/duo/duo_pointer_show.dart';
import 'package:flutter_hbb/duo/duo_rail.dart';
import 'package:flutter_hbb/duo/duo_rail_hide.dart';
import 'package:flutter_hbb/duo/duo_remote_link.dart' show duoRemoteGain;
import 'package:flutter_hbb/duo/duo_scroll_button.dart' show DuoScrollHold;
import 'package:flutter_hbb/duo/duo_sidebar.dart';
import 'package:flutter_hbb/duo/duo_status.dart';
import 'package:flutter_hbb/duo/duo_window.dart';
import 'package:flutter_hbb/models/input_model.dart';
import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_hbb/models/platform_model.dart';

/// The app in front has no Zoom In or Zoom Out.
void Function(bool closer)? duoNoZoom;

/// Four-finger tap; the rail listens.
final duoControlsTap = ValueNotifier<int>(0);

// ---------------------------------------------------------------- settings

class DuoGestureSettings {
  static String _get(String k) => bind.mainGetLocalOption(key: 'duo-g-$k');
  static Future<void> _set(String k, String v) =>
      bind.mainSetLocalOption(key: 'duo-g-$k', value: v);

  static bool swipeToScroll = _get('swipe-scroll') != 'N';
  static bool holdRightClick = _get('hold-right') != 'N';
  static bool natural = _get('natural') != 'N';
  static bool pinchPicture = _get('pinch-picture') == 'Y';
  static bool realTouches = _get('real-touches') == 'Y';

  /// Our own menu for a right click also where a finger moves the pointer.
  /// Else the Mac's comes up there (the owner).
  static bool menuWithMouse = _get('menu-mouse') == 'Y';
  static double tracking = double.tryParse(_get('tracking')) ?? 1;
  static double scrolling = double.tryParse(_get('scrolling')) ?? 1;

  static bool _loaded = false;
  static void loadTunings() {
    if (_loaded) return;
    _loaded = true;
    for (final t in DuoTuning.all) {
      final v = double.tryParse(_get('t-${t.key}'));
      if (v != null) t.value = v.clamp(t.min, t.max);
    }
  }

  /// For pasting into a message: what to make the fixed values.
  static String get summary => [
        for (final t in DuoTuning.all)
          '${t.title}: ${t.text}'
              '${t.value == t.normal ? '' : ' (was ${t.normal.round()})'}',
        'Tracking: ${tracking.toStringAsFixed(2)}',
        'Scrolling: ${scrolling.toStringAsFixed(2)}',
        'Status area: $duoStatusInfo',
      ].join('\n');

  static void save() {
    // Only what was changed, so a new default reaches everything else.
    for (final t in DuoTuning.all) {
      _set('t-${t.key}', t.value == t.normal ? '' : '${t.value.round()}');
    }
    _set('swipe-scroll', swipeToScroll ? '' : 'N');
    _set('hold-right', holdRightClick ? '' : 'N');
    _set('natural', natural ? '' : 'N');
    _set('menu-mouse', menuWithMouse ? 'Y' : '');
    _set('pinch-picture', pinchPicture ? 'Y' : '');
    _set('real-touches', realTouches ? 'Y' : '');
    _set('tracking', tracking.toStringAsFixed(2));
    _set('scrolling', scrolling.toStringAsFixed(2));
  }
}

// ---------------------------------------------------------------- touch area

class DuoGestureRegion extends StatefulWidget {
  final FFI ffi;
  final Widget child;

  /// UI preview: report gestures here instead of sending them.
  final DuoGestureSink? sink;

  /// Laptop mode's trackpad: always moves the pointer, never touches directly.
  final bool trackpad;
  const DuoGestureRegion(
      {super.key,
      required this.ffi,
      required this.child,
      this.sink,
      this.trackpad = false});

  @override
  State<DuoGestureRegion> createState() => _DuoGestureRegionState();
}

class _DuoGestureRegionState extends State<DuoGestureRegion> {
  final _options = DuoGestureOptions();
  late final DuoGestureSink _sink =
      widget.sink ?? _RemoteSink(widget.ffi, pad: widget.trackpad);
  late final _engine = DuoGestureEngine(_options, _sink);
  final Set<int> _ours = {};
  DuoEdgeFinger? _edge; // may be pulling the buttons back in
  int? _up; // may be pulling in the dock or the menu bar's icons
  DuoEdgePull? _pull;
  Offset _touched = Offset.zero; // the last finger, on the screen

  @override
  void initState() {
    super.initState();
    DuoGestureSettings.loadTunings();
    _sink
      ..onRightClick = _menu
      ..onSwitcher = (() => DuoPhoneDock.instance.cards(context, widget.ffi))
      ..menuSlide = ((p) => DuoContext.instance.slide(_global(p)))
      ..menuDrop = DuoContext.instance.drop;
    final s = _sink;
    if (s is _RemoteSink && !widget.trackpad) s.onTap = _tappedAt;
  }

  /// A click in mouse mode, wherever the finger is.
  void _tappedAt() {
    if (!mounted) return;
    final at = DuoPointerShow.at(widget.ffi);
    if (DuoModeHint.instance
        .tapped(_touched, at, MediaQuery.of(context).size)) {
      DuoPointerShow.visit(context, widget.ffi, _touched);
    }
  }

  Offset _global(Offset p) =>
      (context.findRenderObject() as RenderBox?)?.localToGlobal(p) ?? p;

  /// A right click is about to be sent: its menu comes up on the phone, at the
  /// finger. Where a finger moves the pointer (mouse mode, laptop mode's
  /// trackpad): at the pointer, that is what clicks.
  void _menu() {
    if (!_options.direct && !DuoGestureSettings.menuWithMouse) return;
    var at = _touched;
    if (!_options.direct && widget.sink == null) {
      final c = widget.ffi.canvasModel, p = widget.ffi.cursorModel;
      final to =
          Offset(c.x + p.x * c.scale, c.y + c.getAdjustY() + p.y * c.scale);
      if (widget.trackpad ||
          (Offset.zero & MediaQuery.of(context).size).contains(to)) {
        at = to;
      }
    }
    DuoContext.instance.open(context, widget.ffi, at, finger: _touched);
  }

  @override
  void dispose() {
    _engine.dispose();
    final s = _sink;
    if (s is _RemoteSink) s.touched();
    super.dispose();
  }

  // On a small window's own three buttons: a tap there is for us.
  PointerDownEvent? _onLights;
  Rect _lights = Rect.zero;

  void _down(PointerDownEvent e) {
    if (e.kind != PointerDeviceKind.touch || duoStatusTap(e)) return;
    // A mouse click on iPhone also arrives as a touch.
    if (widget.ffi.inputModel.shouldIgnoreTouchTap(e.position)) return;
    if (_onLights != null) {
      _notLights(); // two fingers
    } else if (_ours.isEmpty &&
        !widget.trackpad &&
        (widget.sink != null || widget.ffi.ffiModel.touchMode)) {
      final r = DuoFrame.instance.lightsAt(e.position, widget.ffi);
      if (r != null) {
        _onLights = e;
        _lights = r;
        return;
      }
    }
    _start(e);
  }

  /// It was the computer's after all.
  void _notLights() {
    final e = _onLights;
    _onLights = null;
    if (e != null) _start(e);
  }

  void _start(PointerDownEvent e) {
    if (!widget.trackpad &&
        widget.ffi.cursorModel
            .shouldBlock(e.localPosition.dx, e.localPosition.dy)) return;
    _options
      ..direct = widget.ffi.ffiModel.touchMode && !widget.trackpad
      // Desktop mode: one finger scrolls or moves the picture, or nothing would.
      // The pill holds a mouse button: the finger drags with that one.
      ..swipeToScroll = (DuoGestureSettings.swipeToScroll || DuoDesktop.on) &&
          !DuoPill.instance.holdsMouse
      ..holdRightClick = DuoGestureSettings.holdRightClick
      ..scrolls = !widget.trackpad && DuoScrollHold.other()
      ..mac = widget.trackpad &&
          (widget.sink != null && widget.sink is! _RemoteSink ||
              duoIsMac(widget.ffi))
      ..width = context.size?.width ?? 0;
    if (_up != null) return; // one finger's job
    final edge = _edge;
    if (edge != null && edge.state == DuoEdge.pull) return;
    _touched = e.position;
    _edge = null; // two fingers are for the computer
    _pull = _ours.isEmpty
        ? DuoEdgePull.all.where((p) => p.down(e)).firstOrNull
        : null;
    if (_pull != null) {
      _up = e.pointer;
    } else if (_ours.isEmpty && !widget.trackpad) {
      if (duoFullScreen &&
          duoRailHide.hidden &&
          DuoEdgeFinger.inZone(e.localPosition, context.size?.width ?? 0)) {
        _edge = DuoEdgeFinger(e, DuoTuning.hold.time);
      } else if (duoFullScreen &&
          !duoRailHide.hidden &&
          (context.size?.width ?? 0) - e.localPosition.dx <
              duoRailColumnWidth(MediaQuery.of(context)) + kDuoRailReach) {
        _edge = DuoEdgeFinger(e, DuoTuning.hold.time, away: true);
      } else if (DuoEdgeFinger.inLeftZone(e.localPosition) &&
          DuoSidebar.instance.usable) {
        _edge = DuoEdgeFinger(e, DuoTuning.hold.time, left: true);
      } else if (duoSidebarBack(e.localPosition.dx, context.size?.width ?? 0) &&
          DuoSidebar.instance.hides) {
        _edge = DuoEdgeFinger(e, DuoTuning.hold.time, left: true, back: true);
      }
    }
    // Beside a small window nothing is for the computer, else the window behind
    // would come forward.
    if (_ours.isEmpty &&
        _options.direct &&
        DuoFrame.instance.blurredAt(e.position, widget.ffi)) return;
    _ours.add(e.pointer);
    _engine.down(e);
  }

  void _move(PointerMoveEvent e) {
    final on = _onLights;
    if (on != null && on.pointer == e.pointer) {
      if ((e.position - on.position).distance < 10) return;
      _notLights();
    }
    if (_up == e.pointer) {
      switch (_pull!.move(e)) {
        case DuoPull.waiting:
          return;
        case DuoPull.pull:
          // Not for the computer after all: forget it there, without a click.
          if (_ours.remove(e.pointer)) {
            _engine.cancel(
                PointerCancelEvent(pointer: e.pointer, timeStamp: e.timeStamp));
          }
          return;
        case DuoPull.leave:
          _up = null;
      }
    }
    final edge = _edge;
    if (edge != null && edge.pointer == e.pointer) {
      final dx = edge.move(e);
      if (edge.state == DuoEdge.waiting) return;
      if (edge.state == DuoEdge.pull) {
        // Not for the computer after all: forget it there, without a click.
        if (_ours.remove(e.pointer)) {
          _engine.cancel(
              PointerCancelEvent(pointer: e.pointer, timeStamp: e.timeStamp));
        }
        edge.left
            ? DuoSidebar.instance.drag(edge.back ? -dx : dx)
            : duoRailHide.drag(dx, duoRailColumnWidth(MediaQuery.of(context)));
        return;
      }
      _edge = null;
    }
    if (_ours.contains(e.pointer)) _engine.move(e);
  }

  void _lift(PointerEvent e) {
    if (_up == e.pointer) {
      _up = null;
      // A flick so quick that the lift is its first move.
      if (e is PointerUpEvent &&
          _pull?.move(e) == DuoPull.pull &&
          _ours.remove(e.pointer)) {
        _engine.cancel(
            PointerCancelEvent(pointer: e.pointer, timeStamp: e.timeStamp));
      }
      _pull?.lift(e, context, widget.ffi);
    }
    final edge = _edge;
    if (edge != null && edge.pointer == e.pointer) {
      _edge = null;
      if (edge.state == DuoEdge.pull) {
        if (!edge.left) {
          duoRailHide.drop(edge.speed);
        } else if (e is PointerCancelEvent) {
          DuoSidebar.instance.cancel(); // iOS took the finger
        } else {
          DuoSidebar.instance.drop(edge.back ? -edge.speed : edge.speed);
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) => Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: _down,
        onPointerMove: _move,
        onPointerUp: (e) {
          if (_onLights?.pointer == e.pointer) {
            _onLights = null;
            duoFloatingLights(context, widget.ffi, _lights);
            return;
          }
          _lift(e);
          if (_ours.remove(e.pointer)) _engine.up(e);
        },
        onPointerCancel: (e) {
          if (_onLights?.pointer == e.pointer) _onLights = null;
          _lift(e);
          if (_ours.remove(e.pointer)) _engine.cancel(e);
        },
        child: widget.child,
      );
}

// ---------------------------------------------------------------- on the computer

class _RemoteSink extends DuoGestureSink {
  final FFI ffi;
  final bool pad; // the phone's trackpad, not the desktop itself

  /// The desktop is on a monitor (duo_monitor.dart): nothing of it is on the
  /// phone, so where the phone's picture is doesn't count.
  final bool monitor;
  _RemoteSink(this.ffi, {this.pad = false, this.monitor = false});

  bool get _helper =>
      duoIsMac(ffi) && DuoLibrary.instance.features.contains('gesture');

  /// In line with the clicks and moves, though on a way of its own.
  void _tell(Map<String, dynamic> m) =>
      _do(() => DuoLibrary.instance.send?.call({'cmd': 'gesture', ...m}));

  InputModel get input => ffi.inputModel;
  bool get _allowed => input.keyboardPerm && !input.isViewCamera;
  String? get _platform => ffi.ffiModel.pi.platform;

  // Everything goes out one after the other: a click must not overtake the
  // move before it. Moves waiting in line are merged.
  Future<void> _line = Future.value();
  Offset _by = Offset.zero;
  Offset? _to;
  bool _moveQueued = false;

  void _do(FutureOr<void> Function() job) {
    // A later move must not be merged into one queued before this job.
    _moveQueued = false;
    _fingers = null;
    _line = _line.then((_) => job()).catchError((e) {
      debugPrint('Duo gesture: $e');
    });
  }

  void _queueMove() {
    if (_moveQueued) return;
    final by = _by, to = _to;
    _by = Offset.zero;
    _to = null;
    final box = _Move(by, to);
    _move = box;
    _do(() async {
      if (_down) await DuoLanding.beforeDrag(ffi);
      if (identical(_move, box)) {
        _move = null;
        _moveQueued = false;
      }
      final t = box.to;
      if (t != null) {
        _missed = !await ffi.cursorModel.move(t.dx, t.dy);
        if (!_missed) DuoLanding.moved();
      }
      if (box.by == Offset.zero) return;
      _missed = false;
      DuoLanding.moved();
      if (monitor) return duoMovePointer(ffi, box.by);
      if (input.relativeMouseMode.value) {
        await input.sendMobileRelativeMouseMove(box.by.dx, box.by.dy);
      } else {
        final c = ffi.cursorModel;
        if (!c.getVisibleRect().inflate(1).contains(c.offset)) {
          final s = ffi.canvasModel.getSize();
          await c.move(s.width / 2, s.height / 2);
        }
        if (DuoDesktop.on) {
          // RustDesk keeps the pointer in the middle; here it pushes at the
          // edge. Its touch way moves the pointer alone.
          final by = DuoDesktop.push(ffi.canvasModel, Offset(c.x, c.y), box.by);
          if (by != Offset.zero) await c.updatePan(by, Offset.zero, true);
        } else {
          await c.updatePan(box.by, Offset.zero, false);
        }
        _atBottom(box.by);
      }
    });
    _moveQueued = true;
  }

  _Move? _move;

  /// The last place wasn't on the computer's picture, so the pointer is still
  /// where it was: nothing is clicked there.
  bool _missed = false;
  bool _down = false; // the computer has the button down

  /// [job] presses a button where the pointer was sent.
  void _atPointer(FutureOr<void> Function() job) => _do(() async {
        final missed = _missed;
        _missed = false;
        if (missed) return;
        DuoPointerAway.used();
        await DuoLanding.beforeButton(ffi);
        await job();
      });

  /// Mouse mode: a tap clicks at the pointer.
  VoidCallback? onTap;

  @override
  void moveBy(Offset d) {
    DuoPointerAway.moved();
    DuoModeHint.instance.moved();
    // A little acceleration, so a flick crosses the screen.
    d *= DuoGestureSettings.tracking *
        (monitor ? _fast(d) : 1 + min(0.8, d.distance / 25));
    final m = _move;
    if (_moveQueued && m != null) {
      m.by += d;
      return;
    }
    _by = d;
    _queueMove();
  }

  final _clock = Stopwatch()..start();
  int _movedAt = 0;

  /// As on the remote: a monitor is a lot bigger than the phone.
  double _fast(Offset d) {
    final now = _clock.elapsedMicroseconds;
    final dt = ((now - _movedAt) / 1e6).clamp(0.004, 0.05);
    _movedAt = now;
    return duoRemoteGain(d.distance / dt) * duoPixelsPerPoint(ffi);
  }

  @override
  void moveTo(Offset p) {
    if (monitor) return; // there is no picture under the finger
    final m = _move;
    if (_moveQueued && m != null) {
      m
        ..to = p
        ..by = Offset.zero;
      return;
    }
    _to = p;
    _queueMove();
  }

  Future<void> _tap(MouseButtons b) async {
    await input.tap(b);
    if (duoLaptopOn) duoLaptopKeys.clicked(ffi); // ⌘-click uses up the ⌘
  }

  @override
  void click() {
    if (_onOurs()) return;
    if (_busy) return;
    HapticFeedback.lightImpact();
    _atPointer(() => _tap(MouseButtons.left));
    if (!ffi.ffiModel.touchMode) onTap?.call();
  }

  @override
  void rightClick() {
    if (_busy) return;
    if (!monitor) super.rightClick(); // else the computer shows its own
    // Our menu is felt when it is there.
    if (monitor || !DuoContext.instance.active) HapticFeedback.lightImpact();
    _atPointer(() => _tap(MouseButtons.right));
  }

  @override
  void middleClick() {
    if (_busy) return;
    HapticFeedback.lightImpact();
    _atPointer(() => input.tap(MouseButtons.wheel));
  }

  /// The pointer, on the phone's screen.
  Offset get _pointer {
    final c = ffi.canvasModel, p = ffi.cursorModel;
    return Offset(c.x + p.x * c.scale, c.y + c.getAdjustY() + p.y * c.scale);
  }

  /// A click with the pointer on something that we draw over the computer: its
  /// dock's place (the owner).
  bool _onOurs() {
    if (monitor) return false;
    if (ffi.ffiModel.touchMode && !pad) return false;
    final p = _pointer;
    return DuoPhoneDock.instance.click(p);
  }

  /// Pushed on at the bottom edge the pointer brings up our dock, as it does
  /// the Mac's own.
  double _pushed = 0;
  void _atBottom(Offset by) {
    final dock = DuoPhoneDock.instance;
    if (dock.isOpen) return dock.pointerAt(_pointer);
    final d = ffi.ffiModel.rect;
    if (d == null || ffi.cursorModel.y < d.bottom - 10 || by.dy < 0) {
      _pushed = 0;
    } else if (by.dy > by.dx.abs()) {
      _pushed += by.dy;
      if (_pushed > 50) {
        _pushed = 0;
        dock.pushed();
      }
    }
  }

  bool _pressed = false;

  /// The pill holds a mouse button: only the pointer moves.
  bool get _busy => !monitor && (DuoPill.instance.holdsMouse || _onBlur);

  /// The pointer is beside a small window, on what is blurred.
  bool get _onBlur {
    if (ffi.ffiModel.touchMode && !duoLaptopOn) return false; // see _start
    final c = ffi.canvasModel, p = ffi.cursorModel;
    return DuoFrame.instance.blurredAt(
        Offset(c.x + p.x * c.scale, c.y + c.getAdjustY() + p.y * c.scale), ffi);
  }

  @override
  void press() {
    if (_busy) return;
    _pressed = true;
    HapticFeedback.selectionClick();
    _atPointer(() async {
      _down = true;
      await input.sendMouse('down', MouseButtons.left);
      DuoLanding.pressed();
    });
  }

  @override
  void release() {
    if (!_pressed) return;
    _pressed = false;
    _do(() async {
      _missed = false;
      if (!_down) return;
      await DuoLanding.beforeButton(ffi);
      _down = false;
      await input.sendMouse('up', MouseButtons.left);
    });
  }

  @override
  void lifted() => HapticFeedback.mediumImpact();

  // -------------------------------------------------------------- scroll

  Offset _unsent = Offset.zero;
  Ticker? _glide;

  // The Mac was told that a scroll, or its glide, has begun.
  bool _scrolling = false, _gliding = false;

  @override
  void touched() {
    final lifted = _glides;
    _glides = null;
    if (lifted != null &&
        _clock.elapsed - lifted < const Duration(seconds: 4)) {
      _do(() => DuoLibrary.instance.send?.call({'cmd': 'touch', 'stop': true}));
    }
    if (_gliding) {
      _gliding = false;
      _tell({'k': 'scroll', 'glide': true, 'done': true});
    }
    _glide?.dispose();
    _glide = null;
    _unsent = Offset.zero;
    DuoPan.instance.touched();
    DuoStretch.instance.touched();
  }

  /// The desktop on a regular iPhone: these fingers move the picture.
  bool _slides = false;

  @override
  void scrollBegins(int fingers) => _slides = !monitor &&
      !pad &&
      DuoDesktop.on &&
      (ffi.ffiModel.touchMode
          ? (fingers == 1) == DuoDesktop.oneFinger
          : fingers == 2) && // the rail has a button to scroll with
      // With all of it in sight there is only scrolling.
      DuoDesktop.canSlide(ffi.canvasModel);

  @override
  void scroll(Offset d) {
    if (_slides) return DuoDesktop.slide(ffi.canvasModel, d);
    if (!_allowed) return;
    // Mostly up-down or mostly sideways: keep to that axis, like a trackpad.
    if (d.dy.abs() >= d.dx.abs() * 1.6) {
      d = Offset(0, d.dy);
    } else if (d.dx.abs() >= d.dy.abs() * 1.6) {
      d = Offset(d.dx, 0);
    }
    if (!monitor &&
        (DuoStretch.instance
                .take(d, ffi.canvasModel, DuoScreenFit.current?.points) ||
            DuoPan.instance.take(d, duoPictureRect(ffi)?.size ?? Size.zero))) {
      return;
    }
    // Phone points to the computer's points (a HiDPI Mac sends the picture in
    // pixels), so the page keeps up with the fingers.
    final hiDpi = max(1.0, ffi.ffiModel.pi.tryGetDisplay()?.scale ?? 1.0);
    var k = DuoGestureSettings.scrolling *
        (monitor ? 1.8 : 1 / ffi.canvasModel.scale / hiDpi);
    if (!DuoGestureSettings.natural) k = -k;
    if (_platform == kPeerPlatformWindows) k *= 2.5; // wheel units
    if (_platform == kPeerPlatformLinux) k *= 0.06; // wheel notches
    _unsent += d * k;
    final x = _unsent.dx.truncate(), y = _unsent.dy.truncate();
    if (x == 0 && y == 0) return;
    _unsent -= Offset(x.toDouble(), y.toDouble());
    if (pad && _helper) {
      final glide = _glide != null;
      glide ? _gliding = true : _scrolling = true;
      return _tell({
        'k': 'scroll',
        'x': x,
        'y': y,
        if (glide) 'glide': true,
      });
    }
    _do(() => bind.sessionSendMouse(
        sessionId: ffi.sessionId,
        msg: '{"type": "trackpad", "x": "$x", "y": "$y"}'));
  }

  @override
  void scrollEnd(Offset v) {
    if (_scrolling) {
      _scrolling = false;
      _tell({'k': 'scroll', 'done': true});
    }
    if (v.distance < 120) return;
    var last = Duration.zero;
    var speed = v;
    // iOS's own slow-down: the speed drops to 1/e in about a third of a second.
    _glide = Ticker((t) {
      final dt = (t - last).inMicroseconds / 1e6;
      last = t;
      if (dt <= 0) return;
      scroll(speed * dt);
      speed *= exp(-dt / 0.325);
      if (speed.distance < 15) touched();
    })
      ..start();
  }

  // -------------------------------------------------------------- real touches

  Duration? _glides; // since then the computer may be gliding by itself
  _Fingers? _fingers; // waiting in line
  _Fingers? _last;

  @override
  bool touchBegins(int fingers, Offset slide) =>
      DuoGestureSettings.realTouches &&
      duoCanTouch(ffi) &&
      DuoGestureSettings.natural &&
      !pad &&
      !monitor &&
      _allowed &&
      !_busy &&
      !DuoDesktop.on &&
      (fingers == 1 || !DuoGestureSettings.pinchPicture && !_isZoomed) &&
      !DuoStretch.instance
          .takes(slide, ffi.canvasModel, DuoScreenFit.current?.points);

  @override
  void touches(Map<int, Offset> at, Duration time, {bool glides = false}) {
    if (glides) _glides = _clock.elapsed;
    final c = ffi.canvasModel;
    final screen = ffi.ffiModel.rect?.topLeft ?? Offset.zero;
    final corner = Offset(c.x, c.y + c.getAdjustY());
    double short(double v) => (v * 10).roundToDouble() / 10;
    final to = [
      for (final f in at.entries)
        () {
          final p = screen + (f.value - corner) / c.scale;
          return [f.key, short(p.dx), short(p.dy)];
        }()
    ];
    final waits = _fingers;
    final now = _Fingers(to, short(time.inMicroseconds / 1000));
    now.moves = _last?.same(now) ?? false;
    _last = now;
    if (waits != null && waits.moves && now.moves) {
      waits
        ..at = now.at
        ..time = now.time;
      return;
    }
    _do(() {
      if (identical(_fingers, now)) _fingers = null;
      DuoLibrary.instance.send
          ?.call({'cmd': 'touch', 't': now.time, 'at': now.at});
    });
    _fingers = now;
  }

  @override
  void touchOff() {
    _last = null;
    _do(() => DuoLibrary.instance.send?.call({'cmd': 'touch', 'off': true}));
  }

  // -------------------------------------------------------------- pinch, turn

  double _zoom = 1; // since the last key step
  bool _pinchedPicture = false;

  @override
  void pinch(double factor, Offset focal) {
    if (!monitor && DuoDesktop.on) {
      _pinchedPicture = true;
      return DuoDesktop.zoom(ffi.canvasModel, factor, focal, points: _points);
    }
    // Yosei: once the picture is zoomed, a pinch zooms it further or back.
    if (!monitor && (DuoGestureSettings.pinchPicture || _isZoomed)) {
      _pinchedPicture = true;
      final was = _isZoomed;
      ffi.canvasModel.updateScale(factor, focal);
      if (was) _zoomedTo = ffi.canvasModel.scale;
      return;
    }
    if (!_allowed) return;
    if (_platform == kPeerPlatformWindows) {
      _zoom *= factor;
      final step = ((_zoom - 1) * 1000).toInt();
      if (step == 0) return;
      _zoom = 1;
      _touchScale(step);
      return;
    }
    if (pad && _helper) return _tell({'k': 'pinch', 'v': factor - 1});
    _zoom *= factor;
    while (_zoom > 1.22) {
      _zoom /= 1.22;
      _zoomStep(true);
    }
    while (_zoom < 1 / 1.22) {
      _zoom *= 1.22;
      _zoomStep(false);
    }
  }

  /// With the app's own Zoom In if it has one: ⌘+ makes the text bigger in some
  /// (TextEdit, Mail; the owner). DuoDisplay says if there is none.
  void _zoomStep(bool closer) {
    if (duoIsMac(ffi) && DuoLibrary.instance.features.contains('zoom')) {
      duoNoZoom = (closer) => _zoomKey(closer ? 'VK_PLUS' : 'VK_MINUS');
      _do(() => DuoLibrary.instance.send?.call({'cmd': 'zoom', 'in': closer}));
    } else {
      _zoomKey(closer ? 'VK_PLUS' : 'VK_MINUS');
    }
  }

  void _zoomKey(String key) => _do(() => duoIsMac(ffi)
      ? duoSend(ffi, key, cmd: true)
      : duoSend(ffi, key, ctrl: true));

  void _touchScale(int v) => _do(() => bind.sessionSendPointer(
      sessionId: ffi.sessionId,
      msg: json.encode(
          PointerEventToRust(kPointerEventKindTouch, 'scale', v).toJson())));

  @override
  void pinchEnd() {
    _zoom = 1;
    final picture = _pinchedPicture;
    _pinchedPicture = false;
    if (picture || !_allowed) return;
    if (_platform == kPeerPlatformWindows) {
      _touchScale(0);
    } else if (pad && _helper) {
      _tell({'k': 'pinch', 'done': true});
    }
  }

  @override
  void rotate(double r) {
    // A Mac counts degrees, the other way round.
    if (_allowed && _helper) _tell({'k': 'rotate', 'v': -r * 180 / pi});
  }

  @override
  void rotateEnd() {
    if (_allowed && _helper) _tell({'k': 'rotate', 'done': true});
  }

  @override
  void padGesture(DuoPadGesture g) {
    if (!_allowed) return;
    HapticFeedback.selectionClick();
    switch (g) {
      case DuoPadGesture.smartZoom:
        if (_helper) _tell({'k': 'smart'});
        break;
      case DuoPadGesture.notifications:
        if (_helper) _tell({'k': 'notifications'});
        break;
      case DuoPadGesture.lookUp:
        _do(() => duoSend(ffi, 'VK_D', ctrl: true, cmd: true));
        break;
      case DuoPadGesture.apps:
        DuoLibrary.instance.send?.call({'cmd': 'launcher'});
        break;
      case DuoPadGesture.desktop:
        duoShowDesktop(ffi);
    }
  }

  // -------------------------------------------------------------- swipes

  @override
  void swipe(int fingers, DuoSwipe d) {
    if (!_allowed) return;
    if (fingers >= 4 && (d == DuoSwipe.left || d == DuoSwipe.right)) {
      _switchApp(d == DuoSwipe.left ? 1 : -1);
      return;
    }
    switch (d) {
      case DuoSwipe.up:
        // Folded, it is one app at a time: the app switcher (the owner).
        if (!monitor &&
            !duoPhoneOpen &&
            !DuoDesktop.on &&
            DuoAppsLink.instance.ready) {
          onSwitcher?.call();
        } else {
          _do(() => duoMissionControl(ffi));
        }
        break;
      case DuoSwipe.down:
        _do(() => duoAppWindows(ffi));
        break;
      default:
        // Swiping left brings in the desktop on the right.
        final key = d == DuoSwipe.left ? 'VK_RIGHT' : 'VK_LEFT';
        _do(() => duoSend(ffi, key,
            ctrl: true,
            cmd: _platform == kPeerPlatformWindows,
            alt: _platform == kPeerPlatformLinux));
    }
  }

  // Swiping on goes further down the list, as long as it is done in one go.
  List<DuoApp> _order = [];
  int _at = 0;
  DateTime _switched = DateTime(0);

  void _switchApp(int step) {
    final link = DuoAppsLink.instance;
    if (monitor || !link.ready) {
      _do(() => duoIsMac(ffi)
          ? duoSend(ffi, 'VK_TAB', cmd: true)
          : duoSend(ffi, 'VK_TAB', alt: true));
      return;
    }
    final now = DateTime.now();
    if (now.difference(_switched) > const Duration(seconds: 3) ||
        _order.isEmpty) {
      _order = List.of(link.apps);
      _at = max(0, _order.indexWhere((a) => a.id == link.front));
    }
    _switched = now;
    _at = (_at + step) % _order.length;
    HapticFeedback.selectionClick();
    link.activate(_order[_at]);
  }

  // -------------------------------------------------------------- the picture

  double get _points =>
      (DuoScreenFit.current?.points?.width ?? DuoDesktop.size.width).toDouble();

  double? _zoomedTo; // no longer true once the screen was resized or refitted
  bool get _isZoomed => _zoomedTo == ffi.canvasModel.scale;

  @override
  void zoomPicture(Offset focal) {
    if (monitor) return;
    HapticFeedback.selectionClick();
    final c = ffi.canvasModel;
    if (DuoDesktop.on) return DuoDesktop.toggle(c, focal, points: _points);
    if (_isZoomed) {
      _zoomedTo = null;
      c.reset();
      final now = DuoScreenFit.current?.points;
      if (now != null) DuoStretch.instance.fitted(c, now);
    } else {
      final was = c.scale;
      c.updateScale(2, focal);
      _zoomedTo = c.scale > was * 1.05 ? c.scale : null;
    }
  }

  @override
  bool threeFingerPan(Offset d) {
    if (monitor) return false;
    if (DuoDesktop.on) {
      if (!DuoDesktop.isZoomed(ffi.canvasModel)) return false;
      DuoDesktop.slide(ffi.canvasModel, d);
      return true;
    }
    if (!_isZoomed && !DuoGestureSettings.pinchPicture) return false;
    ffi.canvasModel
      ..panX(d.dx)
      ..panY(d.dy);
    return true;
  }

  @override
  void sessionControls() {
    if (monitor) return;
    HapticFeedback.selectionClick();
    duoControlsTap.value++;
  }
}

/// The phone's trackpad for a desktop that is on a monitor.
DuoGestureSink duoMonitorSink(FFI ffi) =>
    _RemoteSink(ffi, pad: true, monitor: true);

/// Only scrolls, for the button in the rail (duo_scroll_button.dart).
DuoGestureSink duoPageSink(FFI ffi) => _RemoteSink(ffi);

/// What "Real Touches" needs: a Windows computer whose helper can do it.
bool duoCanTouch(FFI ffi) =>
    ffi.ffiModel.pi.platform == kPeerPlatformWindows &&
    DuoLibrary.instance.features.contains('touch');

/// Fingers on their way to the computer.
class _Fingers {
  List<List<num>> at;
  double time;

  /// The same ones as before, they only moved: a later place can take its place.
  /// Where one came down has to arrive.
  bool moves = false;
  _Fingers(this.at, this.time);

  bool same(_Fingers o) =>
      at.isNotEmpty &&
      at.length == o.at.length &&
      [for (var i = 0; i < at.length; i++) i]
          .every((i) => at[i][0] == o.at[i][0]);
}

class _Move {
  Offset by;
  Offset? to;
  _Move(this.by, this.to);
}

// ---------------------------------------------------------------- settings sheet

void showDuoGestureSheet(BuildContext context, FFI ffi) {
  duoCover(true); // our buttons would show through the sheet
  showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    backgroundColor: const Color(0xFF1C1C1E),
    shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
    builder: (_) => ConstrainedBox(
      constraints:
          BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.9),
      child: _GestureSheet(ffi),
    ),
  ).whenComplete(() {
    duoCover(false);
    DuoGestureSettings.save();
  });
}

class _GestureSheet extends StatefulWidget {
  final FFI ffi;
  const _GestureSheet(this.ffi);

  @override
  State<_GestureSheet> createState() => _GestureSheetState();
}

class _GestureSheetState extends State<_GestureSheet> {
  bool _copied = false;

  Widget _title(String t) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 6),
        child: Text(t,
            style: const TextStyle(
                color: Colors.white,
                fontSize: 20,
                fontWeight: FontWeight.w600)),
      );

  Widget _switch(String t, String sub, bool v, void Function(bool) set) =>
      SwitchListTile.adaptive(
        contentPadding: const EdgeInsets.symmetric(horizontal: 20),
        title:
            Text(t, style: const TextStyle(color: Colors.white, fontSize: 17)),
        subtitle: Text(sub,
            style: const TextStyle(color: Colors.white54, fontSize: 13)),
        value: v,
        onChanged: (x) => setState(() => set(x)),
      );

  Widget _choice(String t, String sub, List<String> names, int at,
          void Function(int) set) =>
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 10, 20, 6),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(t, style: const TextStyle(color: Colors.white, fontSize: 17)),
          Text(sub,
              style: const TextStyle(color: Colors.white54, fontSize: 13)),
          const SizedBox(height: 10),
          DuoSegmented(
              labels: names,
              selected: at,
              onChanged: (i) => setState(() => set(i))),
        ]),
      );

  Widget _speed(String t, double v, void Function(double) set) => DuoStepper(
        title: t,
        value: v.toStringAsFixed(2),
        onStep: (n) => setState(
            () => set(((v * 20).round() + n).clamp(4, 80) / 20)), // 0.05 each
      );

  Widget _tuning(DuoTuning t) => DuoStepper(
        title: t.title,
        value: t.text,
        changed: t.value != t.normal,
        onStep: (n) => setState(() =>
            t.value = (t.value + n * t.step).clamp(t.min, t.max).toDouble()),
      );

  Widget _textButton(String t, VoidCallback onTap) => Expanded(
        child: TextButton(
          onPressed: onTap,
          style: TextButton.styleFrom(
              backgroundColor: Colors.white12,
              shape: const StadiumBorder(),
              padding: const EdgeInsets.symmetric(vertical: 12)),
          child: Text(t,
              style: const TextStyle(color: Colors.white, fontSize: 16)),
        ),
      );

  Widget _row(String what, String how) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 7, 20, 7),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
              child: Text(what,
                  style: const TextStyle(color: Colors.white, fontSize: 16))),
          const SizedBox(width: 12),
          Expanded(
              child: Text(how,
                  textAlign: TextAlign.right,
                  style: const TextStyle(color: Colors.white60, fontSize: 15))),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final direct = widget.ffi.ffiModel.touchMode;
    final mac = duoIsMac(widget.ffi);
    return SafeArea(
      child: Material(
        type: MaterialType.transparency,
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.only(top: 8, bottom: 20),
          children: [
            _title('Gestures: ${direct ? 'Direct' : 'Trackpad'}'),
            if (direct)
              _switch(
                  'Swipe to Scroll',
                  'One finger scrolls; pause first to drag',
                  DuoGestureSettings.swipeToScroll,
                  (v) => DuoGestureSettings.swipeToScroll = v)
            else
              _speed('Tracking', DuoGestureSettings.tracking,
                  (v) => DuoGestureSettings.tracking = v),
            if (direct && duoCanTouch(widget.ffi))
              _switch(
                  'Real Touches',
                  'Windows scrolls, glides and zooms as on a tablet. '
                      'Some older apps and games ignore that.',
                  DuoGestureSettings.realTouches,
                  (v) => DuoGestureSettings.realTouches = v),
            _speed('Scrolling', DuoGestureSettings.scrolling,
                (v) => DuoGestureSettings.scrolling = v),
            _switch(
                'Natural Scrolling',
                'The page follows your fingers',
                DuoGestureSettings.natural,
                (v) => DuoGestureSettings.natural = v),
            _switch(
                'Hold for Right-Click',
                'Off: touch and hold only drags',
                DuoGestureSettings.holdRightClick,
                (v) => DuoGestureSettings.holdRightClick = v),
            _switch(
                'Pinch Zooms the Picture',
                'Off: a pinch zooms inside the app',
                DuoGestureSettings.pinchPicture,
                (v) => DuoGestureSettings.pinchPicture = v),
            if (mac)
              _choice(
                  'Optimized Right-Click',
                  "DuoDesk's own menu, made for fingers. Else the Mac's.",
                  const ['Touch Mode', 'Touch and Mouse'],
                  DuoGestureSettings.menuWithMouse ? 1 : 0,
                  (i) => DuoGestureSettings.menuWithMouse = i == 1),
            _title('Timing (for testing)'),
            for (final t in DuoTuning.used(direct)) _tuning(t),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
              child: Row(children: [
                _textButton(
                    'Reset',
                    () => setState(() {
                          for (final t in DuoTuning.all) {
                            t.value = t.normal;
                          }
                        })),
                const SizedBox(width: 12),
                _textButton(_copied ? 'Copied' : 'Copy Values', () {
                  Clipboard.setData(
                      ClipboardData(text: DuoGestureSettings.summary));
                  setState(() => _copied = true);
                }),
              ]),
            ),
            _title('Click and Drag'),
            _row('Click', direct ? 'Tap it' : 'Tap anywhere'),
            _row(
                'Right-click',
                direct
                    ? 'Two-finger tap, or hold until the menu opens'
                    : 'Two-finger tap, or hold and let go'),
            _row(
                'Pick from the menu',
                direct
                    ? 'Slide on to an item, or let go and tap it'
                    : 'Keep holding, slide to an item'),
            _row('Middle click', 'Three-finger tap'),
            _row('Drag',
                direct ? 'Pause, then drag' : 'Hold, or tap first, then slide'),
            _row('Drag farther', 'Add a finger and carry on'),
            _row('Click while moving', 'Tap a second finger'),
            _title('Scroll and Zoom'),
            _row(
                'Scroll',
                !direct && DuoDesktop.on
                    ? 'Hold the button at the side and slide'
                    : direct && DuoDesktop.on
                        ? (DuoDesktop.oneFinger
                            ? 'Slide two fingers'
                            : 'Swipe with one finger')
                        : direct && DuoGestureSettings.swipeToScroll
                            ? 'Swipe with one or two fingers'
                            : 'Slide two fingers'),
            _row(
                DuoGestureSettings.pinchPicture || DuoDesktop.on
                    ? 'Zoom the picture'
                    : 'Zoom in the app',
                'Two-finger pinch'),
            if (DuoDesktop.on)
              _row('The whole desktop, or closer', 'Three-finger double tap')
            else
              _row('Zoom the picture', 'Three-finger double tap, then pinch'),
            if (DuoDesktop.on)
              _row(
                  'Move the picture',
                  !direct
                      ? 'Slide two fingers, or push it with the pointer'
                      : DuoDesktop.oneFinger
                          ? 'Slide one finger'
                          : 'Slide two fingers')
            else if (direct)
              _row('Move the zoomed picture', 'Slide three fingers'),
            _title('More'),
            _row(mac ? 'Switch Spaces' : 'Switch desktops',
                'Three fingers left or right'),
            _row(
                !duoPhoneOpen && !DuoDesktop.on && mac
                    ? 'App switcher (Mission Control unfolded)'
                    : mac
                        ? 'Mission Control'
                        : 'Task View',
                'Three fingers up'),
            _row(mac ? 'App Exposé' : 'Show desktop', 'Three fingers down'),
            _row('Switch apps', 'Four fingers left or right'),
            _row('Session controls', 'Four-finger tap'),
            if (mac) ...[
              _title('Trackpad in Laptop Mode and Keypad'),
              _row('Zoom and turn', 'Pinch or turn two fingers'),
              _row('Smart zoom', 'Double tap with two fingers'),
              _row('Back or forward a page', 'Two fingers left or right'),
              _row('Notification Center', 'Two fingers in from the right edge'),
              _row('Look Up', 'Three-finger tap'),
              _row(duoPhoneOpen ? 'Mission Control' : 'App switcher',
                  'Three or four fingers up'),
              _row('App Exposé', 'Three or four fingers down'),
              _row('Apps', 'Pinch four fingers together'),
              _row('Show the desktop', 'Spread four fingers'),
            ],
          ],
        ),
      ),
    );
  }
}

/// A name, minus, the value, plus. Hold a button to keep going.
class DuoStepper extends StatefulWidget {
  final String title, value;
  final bool changed; // differs from the built-in value
  final void Function(int steps) onStep;
  const DuoStepper(
      {super.key,
      required this.title,
      required this.value,
      required this.onStep,
      this.changed = false});

  @override
  State<DuoStepper> createState() => _DuoStepperState();
}

class _DuoStepperState extends State<DuoStepper> {
  Timer? _repeat;

  void _step(int n) {
    HapticFeedback.selectionClick();
    widget.onStep(n);
  }

  void _stop() => _repeat?.cancel();

  @override
  void dispose() {
    _stop();
    super.dispose();
  }

  Widget _button(IconData icon, String label, int n) => Semantics(
        label: '$label ${widget.title}',
        button: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => _step(n),
          onLongPressStart: (_) {
            _step(n);
            _repeat = Timer.periodic(
                const Duration(milliseconds: 90), (_) => _step(n));
          },
          onLongPressEnd: (_) => _stop(),
          onLongPressCancel: _stop,
          child: Container(
            width: 44,
            height: 44,
            decoration: const BoxDecoration(
                color: Colors.white12, shape: BoxShape.circle),
            child: Icon(icon, color: Colors.white, size: 24),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 6, 20, 6),
        child: Row(children: [
          Expanded(
              child: Text(widget.title,
                  style: const TextStyle(color: Colors.white, fontSize: 17))),
          const SizedBox(width: 8),
          _button(Icons.remove, 'Less', -1),
          SizedBox(
            width: 76,
            child: Text(widget.value,
                textAlign: TextAlign.center,
                style: TextStyle(
                    color:
                        widget.changed ? const Color(0xFF64B5FF) : Colors.white,
                    fontSize: 17,
                    fontFeatures: const [FontFeature.tabularFigures()])),
          ),
          _button(Icons.add, 'More', 1),
        ]),
      );
}
