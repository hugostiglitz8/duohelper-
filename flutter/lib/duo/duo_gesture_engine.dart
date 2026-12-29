// DuoDesk: turns raw touches into Yosei's gestures. No RustDesk code in here,
// so it can be unit tested (test/duo_gesture_engine_test.dart); what each
// gesture does on the computer is in duo_gestures.dart.
//
// From yosei.app/help ("Touch and gestures") and yosei.app ("All the
// gestures"), read 2026-12-21:
//
//   One finger    Trackpad: slide moves the pointer, tap clicks where it is.
//                 Direct: tap clicks what you touch; a quick swipe scrolls,
//                 pause first to drag or select.
//   Hold          Trackpad: you feel a tap; let go = right-click, move = drag. Keep
//                 holding: the menu opens, slide to an item, let go. A second
//                 finger can carry the drag on; lift all fingers to drop.
//   Two fingers   tap = right-click, slide = scroll, pinch and turn go to the
//                 app. Tapping a second finger while one rests = click.
//   Three         tap = middle click, double tap = zoom the picture, swipes =
//                 Spaces, Mission Control, App Expose.
//   Four          left/right = switch apps, tap = session controls.
//
// Ours, not Yosei's: in Direct a hold has one moment, the right-click menu
// opening (the owner). Until then a finger that moves drags, and one that lets go
// has tapped. In Trackpad the first tap you feel stays: there a finger that
// just moves takes the pointer along.
// On a surface that is only a trackpad (laptop mode, the keypad), with a Mac
// ([DuoGestureOptions.mac]), all of a Mac trackpad's own: double tap with two
// fingers = smart zoom, two fingers in from the right edge = Notification
// Center, three-finger tap = Look Up, four fingers up/down = Mission Control and
// App Expose, together/apart = the apps and the desktop.
// Also ours: tap, then touch again and slide = drag (like a MacBook).
// With a Windows computer Direct can hand the fingers over as they are, once
// they swipe, pinch or turn ([DuoGestureSink.touchBegins]): Windows scrolls,
// glides and zooms by itself then. A tap, a hold and a drag stay the mouse's.
// Where the help gives no number (how long is a hold?) the values are guesses.

import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';

enum DuoSwipe { left, right, up, down }

enum DuoPadGesture { smartZoom, lookUp, apps, desktop, notifications }

class DuoGestureOptions {
  bool direct = false;
  bool swipeToScroll = true; // Direct: one finger scrolls
  bool holdRightClick = true; // off: touch and hold only drags
  bool scrolls =
      false; // Trackpad: the scroll button is held, one finger scrolls
  bool mac = false; // a Mac's trackpad
  double width = 0; // of that trackpad
}

/// What the gestures ask for. Positions are in the touch area's coordinates.
abstract class DuoGestureSink {
  void touched() {} // any new touch: stop gliding
  void moveBy(Offset delta);
  void moveTo(Offset position);
  void click();
  @mustCallSuper
  void rightClick() => onRightClick?.call();
  VoidCallback? onRightClick;
  VoidCallback? onSwitcher;

  /// The menu that a hold opened, if the phone shows it: the finger slides to
  /// [position], or lets go. True: that is not for the computer.
  bool Function(Offset position)? menuSlide;
  bool Function()? menuDrop;
  void middleClick();
  void press(); // left button down, for a drag
  void release();
  void lifted() {} // the hold was recognised
  void scrollBegins(int fingers) {}
  void scroll(Offset delta);
  void scrollEnd(Offset velocity); // points per second
  void pinch(double factor, Offset focal); // since the last call
  void pinchEnd();
  void rotate(double radians); // since the last call, clockwise
  void rotateEnd();
  void swipe(int fingers, DuoSwipe direction);

  /// Direct: these fingers begin to move, by [slide] so far. True: the computer
  /// gets them as real ones, with [touches], instead of a scroll or a pinch.
  bool touchBegins(int fingers, Offset slide) => false;

  /// The ones that are down now, by their numbers; none: all lifted, and
  /// [glides] if that was a flick.
  void touches(Map<int, Offset> at, Duration time, {bool glides = false}) {}

  /// They are for something else after all: nothing is tapped.
  void touchOff() {}

  /// Three fingers dragging in Direct; true = used (moves a zoomed picture).
  bool threeFingerPan(Offset delta) => false;
  void zoomPicture(Offset focal);
  void sessionControls();
  void padGesture(DuoPadGesture g) {}
}

const _kTogether = Duration(milliseconds: 250); // fingers landing as one tap

/// One timing or distance. For now they can be changed in Settings > Gestures, so
/// the owner can find the right values; then they become constants again.
class DuoTuning {
  final String key, title, unit;
  final double normal, min, max, step;
  double value;
  DuoTuning(this.key, this.title, this.normal, this.min, this.max, this.step,
      [this.unit = 'ms'])
      : value = normal;

  Duration get time => Duration(milliseconds: value.round());
  String get text => '${value.round()} $unit';

  static final hold =
      DuoTuning('hold', 'Hold until ready to drag', 420, 150, 1000, 10);

  /// After [hold]. At 500 the owner kept getting the menu instead of a drag; 1200
  /// was long for holding on and sliding down the list, and 800 a little.
  static final menu =
      DuoTuning('menu', 'Then, until right-click menu', 650, 300, 3000, 50);

  /// Direct has only this one, instead of [hold] and [menu].
  static final directMenu = DuoTuning(
      'direct-menu', 'Hold until right-click menu', 700, 300, 3000, 50);
  static final pause =
      DuoTuning('pause', 'Direct: pause before drag', 180, 50, 600, 10);
  static final slop =
      DuoTuning('slop', 'Movement that counts as a drag', 6, 2, 20, 1, 'pt');
  static final tap =
      DuoTuning('tap', 'Longest multi-finger tap', 400, 150, 800, 10);
  static final doubleTap =
      DuoTuning('double', 'Double-tap gap', 320, 150, 700, 10);
  static final swipe =
      DuoTuning('swipe', '3 and 4 finger swipe length', 36, 15, 120, 1, 'pt');

  static final all = [
    hold,
    menu,
    directMenu,
    pause,
    slop,
    tap,
    doubleTap,
    swipe
  ];

  /// The ones that do something in this mode.
  static Iterable<DuoTuning> used(bool direct) => all.where(
      (t) => direct ? t != hold && t != menu : t != directMenu && t != pause);
}

enum _Mode {
  idle,
  pending,
  move,
  held,
  menu,
  drag,
  two,
  scroll,
  pinch,
  rotate,
  touch,
  multi,
  done
}

class _Finger {
  final Offset start;
  final Duration downAt;
  Offset pos;
  bool moved = false;
  _Finger(this.start, this.downAt) : pos = start;
}

class DuoGestureEngine {
  final DuoGestureOptions options;
  final DuoGestureSink sink;
  DuoGestureEngine(this.options, this.sink);

  final Map<int, _Finger> _f = {}; // in the order they landed
  _Mode _mode = _Mode.idle;
  Duration _t0 = Duration.zero;
  Timer? _holdTimer;
  Timer? _tripleTimer;
  Timer? _pairTimer; // a two-finger tap: perhaps the first of two
  double _reach0 = 1; // four fingers: how far they are apart
  int _most = 0; // fingers in this gesture
  bool _late = false; // second finger came well after the first
  bool _tapDrag = false; // touched again right after a tap
  Duration? _lastTapAt;
  Offset _lastTapPos = Offset.zero;
  Offset _dragPos = Offset.zero;
  int? _dragFinger;
  bool _slid = false; // in the open menu
  Offset _c0 = Offset.zero; // two fingers: centre, spread and angle at first
  double _span0 = 1, _span = 1, _angle0 = 0, _angle = 0;
  Offset _swiped = Offset.zero;
  final List<(Duration, Offset)> _recent = [];

  void dispose() {
    _holdTimer?.cancel();
    _tripleTimer?.cancel();
    _pairTimer?.cancel();
    if (_mode == _Mode.drag) sink.release();
    if (_mode == _Mode.touch) sink.touchOff();
    _mode = _Mode.idle;
    _f.clear();
  }

  // ---------------------------------------------------------------- events

  void down(PointerDownEvent e) {
    final first = _f.isEmpty;
    final f = _f[e.pointer] = _Finger(e.localPosition, e.timeStamp);
    if (first) {
      sink.touched();
      _mode = _Mode.pending;
      _t0 = e.timeStamp;
      _most = 1;
      _late = false;
      final last = _lastTapAt;
      _tapDrag = !options.direct &&
          last != null &&
          e.timeStamp - last < DuoTuning.doubleTap.time &&
          (f.start - _lastTapPos).distance < 44;
      _holdTimer?.cancel();
      if (_scrolls) return; // resting there is no right click
      _holdTimer = Timer(
          _menuOnly ? DuoTuning.directMenu.time : DuoTuning.hold.time, _held);
      return;
    }
    _most = max(_most, _f.length);
    final age = e.timeStamp - _t0;
    switch (_mode) {
      case _Mode.held: // hold, then another finger: it does the dragging
        _startDrag();
        _dragFinger = e.pointer;
        break;
      case _Mode.drag:
        _dragFinger = e.pointer;
        break;
      case _Mode.pending:
      case _Mode.move:
        _holdTimer?.cancel();
        if (_f.length == 2) {
          _late = _mode == _Mode.move || age >= _kTogether;
          _mode = _Mode.two;
          _measure(start: true);
        }
        break;
      case _Mode.two:
        _startMulti();
        break;
      case _Mode.scroll:
      case _Mode.pinch:
      case _Mode.rotate:
        // Fingers of one swipe rarely land together: allow a late third.
        if (age < _kTogether) {
          _endTwo(glide: false);
          _startMulti();
        }
        break;
      case _Mode.touch:
        if (_f.length > 2 && age < _kTogether) {
          sink.touchOff();
          _startMulti();
        } else {
          _touch(e.timeStamp);
        }
        break;
      case _Mode.multi:
        _reach0 = _reach();
        break;
      default:
        break;
    }
  }

  void move(PointerMoveEvent e) {
    final f = _f[e.pointer];
    if (f == null) return;
    final delta = e.localPosition - f.pos;
    f.pos = e.localPosition;
    if (delta == Offset.zero) return;
    if ((f.pos - f.start).distance > DuoTuning.slop.value) f.moved = true;
    switch (_mode) {
      case _Mode.pending:
        if (!f.moved) return;
        _holdTimer?.cancel();
        if (options.direct) {
          if (options.swipeToScroll &&
              e.timeStamp - _t0 < DuoTuning.pause.time) {
            if (_startTouch(f.pos - f.start, e.timeStamp)) return;
            sink.moveTo(f.start);
            _mode = _Mode.scroll;
            sink.scrollBegins(1);
            _recent.clear();
            _scroll(f.pos - f.start, e.timeStamp);
          } else {
            sink.moveTo(f.start);
            _startDrag();
            _drag(f.pos - f.start);
          }
        } else if (_scrolls) {
          _mode = _Mode.scroll;
          sink.scrollBegins(1);
          _recent.clear();
          _scroll(f.pos - f.start, e.timeStamp);
        } else if (_tapDrag) {
          _startDrag();
          _drag(f.pos - f.start);
        } else {
          _mode = _Mode.move;
          sink.moveBy(f.pos - f.start);
        }
        break;
      case _Mode.held:
        if (!f.moved) return;
        _startDrag();
        _drag(f.pos - f.start);
        break;
      case _Mode.move:
        sink.moveBy(delta);
        break;
      case _Mode.menu:
        if (!f.moved || e.pointer != _dragFinger) return;
        if (sink.menuSlide?.call(f.pos) ?? false) return;
        _drag(_slid ? delta : f.pos - f.start);
        _slid = true;
        break;
      case _Mode.drag:
        if (e.pointer == _dragFinger) _drag(delta);
        break;
      case _Mode.two:
        if (_f.length == 2) _decideTwo(e.timeStamp);
        break;
      case _Mode.scroll:
        _scroll(delta / _f.length.toDouble(), e.timeStamp);
        break;
      case _Mode.pinch:
        final was = _span;
        _measure();
        sink.pinch(_span / was, _centre());
        break;
      case _Mode.rotate:
        final was = _angle;
        _measure();
        sink.rotate(_turn(_angle - was));
        break;
      case _Mode.touch:
        _recent.add((e.timeStamp, delta / _f.length.toDouble()));
        _touch(e.timeStamp);
        break;
      case _Mode.multi:
        _multi(delta / _f.length.toDouble());
        break;
      default:
        break;
    }
  }

  void up(PointerUpEvent e) => _lift(e.pointer, e.timeStamp, false);
  void cancel(PointerCancelEvent e) => _lift(e.pointer, e.timeStamp, true);

  void _lift(int pointer, Duration now, bool cancelled) {
    final f = _f.remove(pointer);
    if (f == null) return;
    _holdTimer?.cancel();
    if (cancelled) {
      // iOS took the touch (home swipe, a call): finish without clicking.
      if (_mode == _Mode.drag) {
        sink.release();
      } else if (_mode == _Mode.touch) {
        sink.touchOff();
      } else {
        _endTwo(glide: false);
      }
      _mode = _f.isEmpty ? _Mode.idle : _Mode.done;
      return;
    }
    if (_f.isNotEmpty) {
      switch (_mode) {
        case _Mode.touch:
          _touch(now);
          break;
        case _Mode.drag:
          if (pointer == _dragFinger) _dragFinger = _f.keys.last;
          break;
        case _Mode.two:
          // One finger rests or moves the pointer, the other tapped.
          if (_late && !f.moved && now - f.downAt < _kTogether) {
            sink.click();
            _mode = options.direct ? _Mode.done : _Mode.move;
          }
          break;
        case _Mode.scroll:
        case _Mode.pinch:
        case _Mode.rotate:
          _endTwo(glide: true, now: now);
          _mode = _Mode.done;
          break;
        default:
          break;
      }
      return;
    }
    final quick = now - _t0 < DuoTuning.tap.time;
    switch (_mode) {
      case _Mode.pending:
        _firstOfTwo();
        if (options.direct) sink.moveTo(f.start);
        sink.click();
        _lastTapAt = now;
        _lastTapPos = f.start;
        break;
      case _Mode.held:
        if (options.holdRightClick) sink.rightClick();
        break;
      case _Mode.menu:
        if (sink.menuDrop?.call() ?? false) break;
        if (_slid) sink.click(); // on the item; otherwise the menu stays open
        break;
      case _Mode.drag:
        sink.release();
        break;
      case _Mode.two:
        if (quick && !_late && !f.moved) _pairTap();
        break;
      case _Mode.scroll:
      case _Mode.pinch:
      case _Mode.rotate:
        _endTwo(glide: true, now: now);
        break;
      case _Mode.touch:
        sink.touches(const {}, now, glides: _speed(now).distance >= 120);
        break;
      case _Mode.multi:
        if (quick && _swiped.distance < DuoTuning.slop.value * 2)
          _multiTap(f.start);
        break;
      default:
        break;
    }
    _mode = _Mode.idle;
  }

  // ---------------------------------------------------------------- parts

  bool get _scrolls => options.scrolls && !options.direct;

  bool get _menuOnly => options.direct && options.holdRightClick;

  void _held() {
    if (_mode != _Mode.pending) return;
    _mode = _Mode.held;
    if (options.direct) sink.moveTo(_f.values.first.start);
    if (_menuOnly) return _openMenu();
    sink.lifted();
    if (options.holdRightClick)
      _holdTimer = Timer(DuoTuning.menu.time, _openMenu);
  }

  void _openMenu() {
    if (_mode != _Mode.held) return;
    _mode = _Mode.menu;
    _slid = false;
    _dragFinger = _f.keys.first;
    _dragPos = _f.values.first.start;
    sink.rightClick();
  }

  void _startDrag() {
    _holdTimer?.cancel();
    _mode = _Mode.drag;
    _dragFinger = _f.keys.first;
    _dragPos = _f.values.first.start;
    sink.press();
  }

  /// The computer gets the fingers themselves from now on.
  bool _startTouch(Offset slide, Duration now) {
    if (!options.direct || !sink.touchBegins(_f.length, slide)) return false;
    _mode = _Mode.touch;
    _recent.clear();
    sink.touches({for (final f in _f.entries) f.key: f.value.start}, now);
    _touch(now);
    return true;
  }

  void _touch(Duration now) =>
      sink.touches({for (final f in _f.entries) f.key: f.value.pos}, now);

  /// Points per second, over the last moment.
  Offset _speed(Duration now) =>
      _recent
          .where((r) => now - r.$1 <= const Duration(milliseconds: 80))
          .fold(Offset.zero, (Offset a, r) => a + r.$2) /
      0.08;

  void _drag(Offset delta) {
    if (options.direct) {
      sink.moveTo(_dragPos += delta);
    } else {
      sink.moveBy(delta);
    }
  }

  Offset _centre() =>
      _f.values.fold(Offset.zero, (Offset a, f) => a + f.pos) /
      _f.length.toDouble();

  double _reach() {
    final c = _centre();
    return _f.values.fold(0.0, (double a, f) => a + (f.pos - c).distance) /
        _f.length;
  }

  void _pairTap() {
    if (!options.mac) return sink.rightClick();
    if (_pairTimer?.isActive ?? false) {
      _pairTimer!.cancel();
      return sink.padGesture(DuoPadGesture.smartZoom);
    }
    _pairTimer = Timer(_kTogether, sink.rightClick);
  }

  /// It was just the one, and something else comes after it.
  void _firstOfTwo() {
    if (!(_pairTimer?.isActive ?? false)) return;
    _pairTimer!.cancel();
    sink.rightClick();
  }

  void _measure({bool start = false}) {
    if (_f.length < 2) return;
    final a = _f.values.first.pos, b = _f.values.elementAt(1).pos;
    _span = max(1, (b - a).distance);
    _angle = (b - a).direction;
    if (start) {
      _c0 = _centre();
      _span0 = _span;
      _angle0 = _angle;
    }
  }

  static double _turn(double r) => atan2(sin(r), cos(r));

  void _decideTwo(Duration now) {
    _measure();
    final slide = _centre() - _c0;
    final spread = (_span - _span0).abs();
    final turn = _turn(_angle - _angle0).abs();
    final arc = turn * _span0 / 2;
    if (slide.distance >= 8 && slide.distance >= spread * 0.7) {
      if (options.mac &&
          slide.dx < -slide.dy.abs() * 2 &&
          _f.values.any((f) => f.start.dx > options.width - 26) &&
          _f.values.every((f) => f.start.dx > options.width - 130)) {
        _mode = _Mode.done;
        return sink.padGesture(DuoPadGesture.notifications);
      }
      if (_startTouch(slide, now)) return;
      if (options.direct) sink.moveTo(_c0);
      _mode = _Mode.scroll;
      sink.scrollBegins(2);
      _recent.clear();
      _scroll(slide, now);
    } else if (spread >= 14 && spread >= arc * 1.2) {
      if (_startTouch(slide, now)) return;
      if (options.direct) sink.moveTo(_c0);
      _mode = _Mode.pinch;
      sink.pinch(_span / _span0, _centre());
    } else if (turn >= 0.2 && arc >= 10) {
      if (_startTouch(slide, now)) return;
      if (options.direct) sink.moveTo(_c0);
      _mode = _Mode.rotate;
      sink.rotate(_turn(_angle - _angle0));
    }
  }

  void _scroll(Offset delta, Duration now) {
    _recent.add((now, delta));
    _recent.removeWhere((r) => now - r.$1 > const Duration(milliseconds: 80));
    sink.scroll(delta);
  }

  void _endTwo({required bool glide, Duration now = Duration.zero}) {
    switch (_mode) {
      case _Mode.scroll:
        var v = Offset.zero;
        if (glide) {
          v = _speed(now);
        }
        sink.scrollEnd(v);
        break;
      case _Mode.pinch:
        sink.pinchEnd();
        break;
      case _Mode.rotate:
        sink.rotateEnd();
        break;
      default:
        break;
    }
  }

  void _startMulti() {
    _holdTimer?.cancel();
    _mode = _Mode.multi;
    _swiped = Offset.zero;
    _reach0 = _reach();
  }

  void _multi(Offset delta) {
    _swiped += delta;
    if (_most == 3 && options.direct && sink.threeFingerPan(delta)) return;
    if (options.mac && _f.length >= 4) {
      final by = _reach() - _reach0;
      if (by.abs() > 24 && by.abs() > _swiped.distance) {
        _mode = _Mode.done;
        return sink
            .padGesture(by < 0 ? DuoPadGesture.apps : DuoPadGesture.desktop);
      }
    }
    final x = _swiped.dx, y = _swiped.dy;
    if (max(x.abs(), y.abs()) < DuoTuning.swipe.value) return;
    final sideways = x.abs() > y.abs();
    _mode = _Mode.done;
    // Nothing on four fingers up/down, but on a Mac's trackpad.
    if (_most >= 4 && !sideways && !options.mac) return;
    sink.swipe(
        min(_most, 4),
        sideways
            ? (x < 0 ? DuoSwipe.left : DuoSwipe.right)
            : (y < 0 ? DuoSwipe.up : DuoSwipe.down));
  }

  void _multiTap(Offset at) {
    if (_most >= 4) {
      sink.sessionControls();
      return;
    }
    if (_tripleTimer?.isActive ?? false) {
      _tripleTimer!.cancel();
      sink.zoomPicture(at);
      return;
    }
    _tripleTimer = Timer(
        DuoTuning.doubleTap.time,
        options.mac
            ? () => sink.padGesture(DuoPadGesture.lookUp)
            : sink.middleClick);
  }
}
