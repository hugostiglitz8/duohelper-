import 'package:flutter/widgets.dart';
import 'package:flutter_hbb/duo/duo_stretch.dart';
import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_test/flutter_test.dart';

class _Canvas extends Fake implements CanvasModel {
  double _x = 0, _y = 0, _scale = 0.3, bar = 0;
  int high = 2040;
  @override
  double get x => _x;
  @override
  double get y => _y;
  @override
  double get scale => _scale;
  @override
  int getDisplayWidth() => 1280;
  @override
  int getDisplayHeight() => high;
  @override
  double getAdjustY() => bar;
  @override
  Size getSize() => const Size(640, 900);
  @override
  update(double x, double y, double scale) {
    _x = x;
    _y = y;
    _scale = scale;
  }
}

void main() {
  group('scrolling', () {
    final s = DuoStretch.instance, big = Resolution(640, 1020);
    late _Canvas c;
    setUp(() {
      c = _Canvas();
      s.base = Resolution(640, 900);
      s.fitted(c, big);
      s.touched();
    });
    tearDown(() {
      s.reset();
      s.above = null;
    });

    test('everything is as big as before', () {
      expect(c.scale, 0.5); // 1280 pixels on 640 points
      expect((c.x, c.y), (0, 0));
    });

    test('a swipe moves the screen to its end, the next one scrolls', () {
      expect(s.take(const Offset(0, -100), c, big), true);
      expect(s.take(const Offset(0, -100), c, big), true);
      expect(c.y, -120);
      expect(s.take(const Offset(0, -100), c, big), true); // the same swipe
      s.touched();
      expect(s.take(const Offset(0, -100), c, big), false);
      s.touched();
      expect(s.take(const Offset(0, 50), c, big), true);
      expect(c.y, -70);
    });

    test('with the keyboard up it goes further, to the keyboard', () {
      s.above = 500;
      c.bar = 40;
      s.take(const Offset(0, -2000), c, big);
      expect(c.y, -560);
    });

    test('nothing to do with the usual screen', () {
      expect(s.take(const Offset(0, -9), c, Resolution(640, 900)), false);
      s.base = null;
      expect(s.take(const Offset(0, -9), c, big), false);
    });
  });

  test('the screen gets as high as the window, and no wider than needed', () {
    final z = duoStretched(Resolution(640, 900), const Size(500, 988));
    expect((z.width, z.height), (640, 988 + kDuoStretchRoom));
    final both = duoStretched(Resolution(640, 900), const Size(700, 988));
    expect((both.width, both.height), (732, 1020));
    final fits = duoStretched(Resolution(640, 900), const Size(500, 600));
    expect((fits.width, fits.height), (640, 900));
  });

  test('the picture stays on the phone, without a gap', () {
    const picture = Size(400, 1200), room = Size(400, 800);
    expect(duoHeld(const Offset(0, 50), picture, room), Offset.zero);
    expect(duoHeld(const Offset(0, -200), picture, room), const Offset(0, -200));
    expect(duoHeld(const Offset(0, -900), picture, room), const Offset(0, -400));
    // Smaller than the phone: in the middle.
    expect(duoHeld(const Offset(9, 9), const Size(300, 600), room),
        const Offset(50, 100));
  });

  test('the window comes into view, from its top if it is too high', () {
    const picture = Size(400, 1200), room = Size(400, 800);
    expect(
        duoShowing(const Rect.fromLTWH(20, 100, 300, 1000), picture, room),
        const Offset(0, -100));
    expect(duoShowing(const Rect.fromLTWH(20, 600, 300, 400), picture, room),
        const Offset(0, -400));
  });
}
