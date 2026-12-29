import 'package:fake_async/fake_async.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_hbb/duo/duo_gesture_engine.dart';
import 'package:flutter_test/flutter_test.dart';

class Log extends DuoGestureSink {
  final out = <String>[];

  /// The computer takes real fingers.
  bool real = false;
  final frames = <Map<int, Offset>>[];
  bool? glides;
  @override
  bool touchBegins(int fingers, Offset slide) => real;
  @override
  void touches(Map<int, Offset> at, Duration time, {bool glides = false}) {
    frames.add(at);
    if (at.isEmpty) this.glides = glides;
  }

  @override
  void touchOff() => out.add('off');

  Offset moved = Offset.zero, scrolled = Offset.zero, velocity = Offset.zero;
  double zoom = 1, turned = 0;
  bool zoomed = false;
  void add(String s) {
    if (out.isEmpty || out.last != s) out.add(s);
  }

  @override
  void moveBy(Offset d) {
    moved += d;
    add('moveBy');
  }

  @override
  void moveTo(Offset p) {
    moved = p;
    add('moveTo');
  }

  @override
  void click() => out.add('click');
  @override
  void rightClick() {
    super.rightClick();
    out.add('right');
  }

  @override
  void middleClick() => out.add('middle');
  @override
  void press() => out.add('press');
  @override
  void release() => out.add('release');
  @override
  void lifted() => out.add('lifted');
  int fingers = 0;
  @override
  void scrollBegins(int n) => fingers = n;
  @override
  void scroll(Offset d) {
    scrolled += d;
    add('scroll');
  }

  @override
  void scrollEnd(Offset v) {
    velocity = v;
    out.add('scrollEnd');
  }

  @override
  void pinch(double f, Offset c) {
    zoom *= f;
    add('pinch');
  }

  @override
  void pinchEnd() => out.add('pinchEnd');
  @override
  void rotate(double r) {
    turned += r;
    add('rotate');
  }

  @override
  void rotateEnd() => out.add('rotateEnd');
  @override
  void swipe(int n, DuoSwipe d) => out.add('swipe$n ${d.name}');
  @override
  bool threeFingerPan(Offset d) {
    if (zoomed) add('pan');
    return zoomed;
  }

  @override
  void padGesture(DuoPadGesture g) => out.add('pad ${g.name}');
  @override
  void zoomPicture(Offset f) => out.add('zoomPicture');
  @override
  void sessionControls() => out.add('controls');
}

class Rig {
  final FakeAsync time;
  final log = Log();
  final opt = DuoGestureOptions();
  late final e = DuoGestureEngine(opt, log);
  final pos = <int, Offset>{};
  Rig(this.time);
  Duration get now => time.elapsed;
  void down(int p, double x, double y) => e.down(PointerDownEvent(
      pointer: p, position: pos[p] = Offset(x, y), timeStamp: now));
  void by(int p, double dx, double dy) => e.move(PointerMoveEvent(
      pointer: p, position: pos[p] = pos[p]! + Offset(dx, dy), timeStamp: now));
  void up(int p) =>
      e.up(PointerUpEvent(pointer: p, position: pos[p]!, timeStamp: now));
  void wait(int ms) => time.elapse(Duration(milliseconds: ms));

  /// All given fingers slide together in 8 steps.
  void slide(List<int> ps, double dx, double dy, {int ms = 80}) {
    for (var i = 0; i < 8; i++) {
      wait(ms ~/ 8);
      for (final p in ps) {
        by(p, dx / 8, dy / 8);
      }
    }
  }

  void fingers(int n) {
    for (var i = 0; i < n; i++) {
      down(i, 100.0 + 60 * i, 300);
      wait(10);
    }
  }

  void lift(int n) {
    for (var i = 0; i < n; i++) {
      up(i);
      wait(8);
    }
  }
}

void go(String name, List<String> want, void Function(Rig) body,
    {bool direct = false, void Function(Rig)? check}) {
  test(name, () {
    fakeAsync((t) {
      final r = Rig(t)..opt.direct = direct;
      body(r);
      r.wait(1000);
      expect(r.log.out, want);
      check?.call(r);
    });
  });
}

void main() {
  group('real fingers', () {
    void real(String name, List<String> want, void Function(Rig) body,
            void Function(Rig) check) =>
        go(name, want, (r) {
          r.log.real = true;
          body(r);
        }, direct: true, check: check);
    real(
        'a swipe goes as it is, from where it began',
        [],
        (r) => r
          ..fingers(1)
          ..slide([0], 0, -200)
          ..lift(1), (r) {
      expect(r.log.frames.first, {0: const Offset(100, 300)});
      expect(
          r.log.frames[r.log.frames.length - 2], {0: const Offset(100, 100)});
      expect(r.log.frames.last, isEmpty);
      expect(r.log.glides, true);
    });
    real(
        'after a rest it does not glide',
        [],
        (r) => r
          ..fingers(1)
          ..slide([0], 0, -200)
          ..wait(300)
          ..lift(1),
        (r) => expect(r.log.glides, false));
    real('a pinch is two of them, and one can stay', [], (r) {
      r
        ..fingers(2)
        ..slide([1], 80, 0)
        ..up(0)
        ..slide([1], 0, 50)
        ..up(1);
    }, (r) {
      expect(r.log.frames.first.length, 2);
      expect(r.log.frames.last, isEmpty);
      expect(r.log.frames[r.log.frames.length - 2].keys, [1]);
    });
    real('three fingers are for us', ['off', 'swipe3 up'], (r) {
      r
        ..fingers(1)
        ..slide([0], 0, -16, ms: 16)
        ..down(1, 160, 290)
        ..down(2, 220, 290)
        ..slide([0, 1, 2], 0, -80)
        ..lift(3);
    }, (r) {});
    real(
        'a tap, a hold and a drag stay the mouse',
        [
          'moveTo',
          'click',
          'moveTo',
          'press',
          'moveTo',
          'release',
          'moveTo',
          'right'
        ],
        (r) => r
          ..fingers(1)
          ..lift(1)
          ..wait(500)
          ..fingers(1)
          ..wait(250)
          ..slide([0], 50, 0)
          ..lift(1)
          ..wait(500)
          ..fingers(1)
          ..wait(900)
          ..lift(1),
        (r) => expect(r.log.frames, isEmpty));
  });
  group('trackpad', () {
    go(
        'tap clicks',
        ['click'],
        (r) => r
          ..fingers(1)
          ..wait(50)
          ..lift(1));
    go('double tap is two clicks', ['click', 'click'], (r) {
      r
        ..fingers(1)
        ..wait(40)
        ..lift(1)
        ..wait(80)
        ..fingers(1)
        ..wait(40)
        ..lift(1);
    });
    go(
        'slide moves the pointer',
        ['moveBy'],
        (r) => r
          ..fingers(1)
          ..slide([0], 80, 20)
          ..lift(1),
        check: (r) => expect(r.log.moved.dx, closeTo(80, .01)));
    go(
        'hold and let go right-clicks',
        ['lifted', 'right'],
        (r) => r
          ..fingers(1)
          ..wait(600)
          ..lift(1));
    go(
        '0.6 s after the tap it is still a drag, not the menu',
        ['lifted', 'press', 'moveBy', 'release'],
        (r) => r
          ..fingers(1)
          ..wait(1020)
          ..slide([0], 30, 60)
          ..lift(1));
    go('timings can be changed', ['lifted', 'right'], (r) {
      DuoTuning.hold.value = 200;
      DuoTuning.menu.value = 300;
      r
        ..fingers(1)
        ..wait(550)
        ..lift(1);
      DuoTuning.hold.value = DuoTuning.hold.normal;
      DuoTuning.menu.value = DuoTuning.menu.normal;
    });
    go(
        'keep holding opens the menu, slide picks',
        ['lifted', 'right', 'moveBy', 'click'],
        (r) => r
          ..fingers(1)
          ..wait(1800)
          ..slide([0], 30, 60)
          ..lift(1),
        check: (r) => expect(r.log.moved.dy, closeTo(60, .01)));
    go(
        'keep holding, let go: the menu stays',
        ['lifted', 'right'],
        (r) => r
          ..fingers(1)
          ..wait(1800)
          ..lift(1));
    go(
        'direct: keep holding, slide picks',
        ['moveTo', 'right', 'moveTo', 'click'],
        (r) => r
          ..fingers(1)
          ..wait(1800)
          ..slide([0], 30, 60)
          ..lift(1),
        direct: true);
    go('hold only drags when set', ['lifted'], (r) {
      r.opt.holdRightClick = false;
      r
        ..fingers(1)
        ..wait(600)
        ..lift(1);
    });
    go(
        'hold and move drags',
        ['lifted', 'press', 'moveBy', 'release'],
        (r) => r
          ..fingers(1)
          ..wait(600)
          ..slide([0], 90, 0)
          ..lift(1),
        check: (r) => expect(r.log.moved.dx, closeTo(90, .01)));
    go('second finger carries the drag on',
        ['lifted', 'press', 'moveBy', 'release'], (r) {
      r
        ..fingers(1)
        ..wait(600)
        ..slide([0], 90, 0);
      r
        ..down(1, 50, 300)
        ..up(0)
        ..slide([1], 90, 0)
        ..up(1);
    }, check: (r) => expect(r.log.moved.dx, closeTo(180, .01)));
    // the owner: keep the first finger down and stroke with a second, repeatedly.
    void strokes(Rig r) {
      r
        ..fingers(1)
        ..wait(600)
        ..slide([0], 90, 0);
      for (var i = 0; i < 3; i++) {
        r
          ..down(1, 50, 300)
          ..slide([1], 90, 0)
          ..up(1)
          ..wait(100);
      }
      r.up(0);
    }

    go('first finger stays, second keeps dragging',
        ['lifted', 'press', 'moveBy', 'release'], strokes,
        check: (r) => expect(r.log.moved.dx, closeTo(360, .01)));
    go('the same in Direct', ['moveTo', 'press', 'moveTo', 'release'], strokes,
        direct: true, check: (r) => expect(r.log.moved.dx, closeTo(460, .01)));
    go('tap then slide drags', ['click', 'press', 'moveBy', 'release'], (r) {
      r
        ..fingers(1)
        ..wait(40)
        ..lift(1)
        ..wait(80)
        ..fingers(1);
      r
        ..slide([0], 60, 0)
        ..lift(1);
    });
    go(
        'two-finger tap right-clicks',
        ['right'],
        (r) => r
          ..fingers(2)
          ..wait(60)
          ..lift(2));
    go(
        'two fingers scroll and glide',
        ['scroll', 'scrollEnd'],
        (r) => r
          ..fingers(2)
          ..slide([0, 1], 0, -120)
          ..lift(2), check: (r) {
      expect(r.log.scrolled.dy, closeTo(-120, .01));
      expect(r.log.fingers, 2);
      expect(r.log.velocity.dy, lessThan(-900));
    });
    go(
        'no glide after a stop',
        ['scroll', 'scrollEnd'],
        (r) => r
          ..fingers(2)
          ..slide([0, 1], 0, -120)
          ..wait(200)
          ..lift(2),
        check: (r) => expect(r.log.velocity, Offset.zero));
    go('pinch', ['pinch', 'pinchEnd'], (r) {
      r.fingers(2);
      for (var i = 0; i < 10; i++) {
        r
          ..wait(8)
          ..by(0, -4, 0)
          ..by(1, 4, 0);
      }
      r.lift(2);
    }, check: (r) => expect(r.log.zoom, closeTo(140 / 60, .01)));
    go('turn', ['rotate', 'rotateEnd'], (r) {
      r
        ..down(0, 100, 300)
        ..wait(10)
        ..down(1, 220, 300);
      for (var i = 0; i < 12; i++) {
        r
          ..wait(8)
          ..by(0, 0, -4)
          ..by(1, 0, 4);
      }
      r.lift(2);
    }, check: (r) => expect(r.log.turned, greaterThan(0.5)));
    go('second finger taps while one moves', ['moveBy', 'click', 'moveBy'],
        (r) {
      r
        ..fingers(1)
        ..slide([0], 40, 0, ms: 300)
        ..down(1, 200, 300)
        ..wait(60);
      r
        ..up(1)
        ..slide([0], 40, 0)
        ..up(0);
    });
    go(
        'three-finger tap',
        ['middle'],
        (r) => r
          ..fingers(3)
          ..wait(50)
          ..lift(3));
    go('three-finger double tap', ['zoomPicture'], (r) {
      r
        ..fingers(3)
        ..wait(50)
        ..lift(3)
        ..wait(80)
        ..fingers(3)
        ..wait(50)
        ..lift(3);
    });
    for (final (d, x, y) in [
      ('left', -90.0, 0.0),
      ('right', 90.0, 0.0),
      ('up', 0.0, -90.0),
      ('down', 0.0, 90.0)
    ]) {
      go(
          'three fingers $d',
          ['swipe3 $d'],
          (r) => r
            ..fingers(3)
            ..slide([0, 1, 2], x, y)
            ..lift(3));
    }
    go(
        'four fingers left',
        ['swipe4 left'],
        (r) => r
          ..fingers(4)
          ..slide([0, 1, 2, 3], -90, 0)
          ..lift(4));
    go(
        'four-finger tap',
        ['controls'],
        (r) => r
          ..fingers(4)
          ..wait(50)
          ..lift(4));
    go('late third finger still swipes', ['scroll', 'scrollEnd', 'swipe3 left'],
        (r) {
      r
        ..fingers(2)
        ..slide([0, 1], -20, 0)
        ..down(2, 220, 300);
      r
        ..slide([0, 1, 2], -90, 0)
        ..lift(3);
    });
    test('iOS taking the touch drops a drag without clicking', () {
      fakeAsync((t) {
        final r = Rig(t)
          ..fingers(1)
          ..wait(600)
          ..slide([0], 50, 0);
        r.e.cancel(PointerCancelEvent(pointer: 0, timeStamp: r.now));
        r.wait(1000);
        expect(r.log.out, ['lifted', 'press', 'moveBy', 'release']);
      });
    });
  });

  group("a Mac's trackpad", () {
    void mac(String name, List<String> want, void Function(Rig) body) => go(
        name,
        want,
        (r) => body(r
          ..opt.mac = true
          ..opt.width = 400));
    mac(
        'two-finger tap is a right-click',
        ['right'],
        (r) => r
          ..fingers(2)
          ..lift(2));
    mac(
        'twice is smart zoom',
        ['pad smartZoom'],
        (r) => r
          ..fingers(2)
          ..lift(2)
          ..wait(60)
          ..fingers(2)
          ..lift(2));
    mac(
        'right-click, then a click, in that order',
        ['right', 'click'],
        (r) => r
          ..fingers(2)
          ..lift(2)
          ..wait(60)
          ..fingers(1)
          ..lift(1));
    mac(
        'three-finger tap looks up',
        ['pad lookUp'],
        (r) => r
          ..fingers(3)
          ..lift(3));
    mac(
        'four fingers up',
        ['swipe4 up'],
        (r) => r
          ..fingers(4)
          ..slide([0, 1, 2, 3], 0, -80)
          ..lift(4));
    mac('four fingers together', ['pad apps'], (r) {
      r.fingers(4);
      for (var i = 0; i < 12; i++) {
        r.wait(10);
        for (final (p, d) in const [(0, 6.0), (1, 2.0), (2, -2.0), (3, -6.0)]) {
          r.by(p, d, 0);
        }
      }
      r.lift(4);
    });
    mac('two fingers in from the right edge', ['pad notifications'], (r) {
      r
        ..down(0, 390, 200)
        ..wait(10)
        ..down(1, 340, 210)
        ..slide([0, 1], -90, 4)
        ..lift(2);
    });
    mac('further in they scroll', ['scroll', 'scrollEnd'], (r) {
      r
        ..down(0, 300, 200)
        ..wait(10)
        ..down(1, 250, 210)
        ..slide([0, 1], -90, 4)
        ..lift(2);
    });
  });

  group('direct', () {
    go(
        'tap clicks there',
        ['moveTo', 'click'],
        (r) => r
          ..fingers(1)
          ..wait(50)
          ..lift(1),
        direct: true,
        check: (r) => expect(r.log.moved, const Offset(100, 300)));
    go(
        'quick swipe scrolls',
        ['moveTo', 'scroll', 'scrollEnd'],
        (r) => r
          ..fingers(1)
          ..slide([0], 0, -100)
          ..lift(1),
        direct: true,
        check: (r) => expect(r.log.fingers, 1));
    go(
        'pause then drag',
        ['moveTo', 'press', 'moveTo', 'release'],
        (r) => r
          ..fingers(1)
          ..wait(220)
          ..slide([0], 80, 0)
          ..lift(1),
        direct: true,
        check: (r) => expect(r.log.moved.dx, closeTo(180, .01)));
    go('swipe to scroll off: drags', ['moveTo', 'press', 'moveTo', 'release'],
        (r) {
      r.opt.swipeToScroll = false;
      r
        ..fingers(1)
        ..slide([0], 80, 0)
        ..lift(1);
    }, direct: true);
    go(
        'hold, let go: one right-click, the menu stays',
        ['moveTo', 'right'],
        (r) => r
          ..fingers(1)
          ..wait(750)
          ..lift(1),
        direct: true);
    go(
        'let go before the menu: a tap',
        ['moveTo', 'click'],
        (r) => r
          ..fingers(1)
          ..wait(600)
          ..lift(1),
        direct: true);
    go(
        'moved before the menu: a drag',
        ['moveTo', 'press', 'moveTo', 'release'],
        (r) => r
          ..fingers(1)
          ..wait(600)
          ..slide([0], 80, 0)
          ..lift(1),
        direct: true);
    go('hold for right-click off: no menu', ['moveTo', 'lifted'], (r) {
      r.opt.holdRightClick = false;
      r
        ..fingers(1)
        ..wait(1800)
        ..lift(1);
    }, direct: true);
    go('three fingers move a zoomed picture', ['pan'], (r) {
      r.log.zoomed = true;
      r
        ..fingers(3)
        ..slide([0, 1, 2], -90, 0)
        ..lift(3);
    }, direct: true);
  });
}
