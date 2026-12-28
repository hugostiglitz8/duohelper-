// The whole desktop on a regular iPhone: zooming, moving and pushing the picture,
// and what the computer and the Duo get to know of it.
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/duo/duo_desktop.dart';
import 'package:flutter_hbb/duo/duo_gestures.dart';
import 'package:flutter_hbb/duo/duo_library.dart';
import 'package:flutter_hbb/duo/duo_lights.dart';
import 'package:flutter_hbb/duo/duo_scroll_button.dart';
import 'package:flutter_hbb/duo/duo_stretch.dart';
import 'package:flutter_hbb/generated_bridge.dart' show RustdeskImpl;
import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_test/flutter_test.dart';

final _mouse = <String>[];

class _NoRust implements RustdeskImpl {
  @override
  dynamic noSuchMethod(Invocation i) {
    final name = '${i.memberName}';
    if (name.contains('SendMouse')) {
      _mouse.add('${i.namedArguments[#msg]}');
      return Future<void>.value();
    }
    if (name.contains('Set')) return Future<void>.value();
    if (name.contains('ViewStyle')) return Future<String?>.value('adaptive');
    if (name.contains('sessionGet') && !name.contains('Sync')) {
      return Future<Null>.value();
    }
    if (name.contains('translate')) return '${i.namedArguments[#name]}';
    if (name.contains('"is')) return false;
    return name.contains('Sync') || name.contains('et') ? '' : null;
  }
}

/// 1440 x 900 points at 2x on an upright iPhone 12 Pro Max.
class _Canvas extends Fake implements CanvasModel {
  double _x = 0, _y = 0, _scale = 1;
  @override
  double get x => _x;
  @override
  double get y => _y;
  @override
  double get scale => _scale;
  @override
  int getDisplayWidth() => 2880;
  @override
  int getDisplayHeight() => 1800;
  @override
  double getAdjustY() => 0;
  @override
  Size getSize() => const Size(428, 879);
  @override
  update(double x, double y, double scale) {
    _x = x;
    _y = y;
    _scale = scale;
  }

  /// What of the computer's screen is at [p].
  Offset under(Offset p) => (p - Offset(x, y)) / scale;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  platformFFI.setBindingForTesting(_NoRust());
  const whole = 428 / 2880;
  const middle = Offset(214, 440);
  late _Canvas c;
  setUp(() {
    c = _Canvas();
    DuoDesktop.zoom(c, 0, middle);
  });
  tearDown(() => DuoStretch.instance.above = null);

  test('no smaller than the whole desktop, which is in the middle', () {
    expect(c.scale, closeTo(whole, 1e-9));
    expect(c.x, closeTo(0, 1e-9));
    expect(c.y, closeTo((879 - 1800 * whole) / 2, 1e-9));
    expect(DuoDesktop.isZoomed(c), false);
    expect(DuoDesktop.canSlide(c), false);
  });

  test('a pinch keeps what is under the fingers there', () {
    DuoDesktop.zoom(c, 4, middle);
    const at = Offset(150, 500);
    final was = c.under(at);
    DuoDesktop.zoom(c, 1.2, at);
    expect(c.under(at), within(distance: 0.01, from: was));
    DuoDesktop.zoom(c, 100, at);
    expect(c.scale, closeTo(2 * 1440 / 2880, 1e-9));
  });

  test('three fingers: close, then all of it again', () {
    DuoDesktop.toggle(c, const Offset(300, 440));
    expect(DuoDesktop.isZoomed(c), true);
    expect(c.scale * 2, closeTo(0.8, 1e-6));
    DuoDesktop.toggle(c, middle);
    expect(c.scale, closeTo(whole, 1e-9));
  });

  test('it stops at its edges, with the keyboard up right above that', () {
    c.update(0, 0, 0.5);
    DuoDesktop.slide(c, const Offset(9999, 9999));
    expect((c.x, c.y), (0, 0));
    DuoDesktop.slide(c, const Offset(-9999, -9999));
    expect((c.x, c.y), (428 - 1440, 879 - 900));
    DuoStretch.instance.above = 500;
    DuoDesktop.slide(c, const Offset(0, -9999));
    expect(c.y, 500 - 900);
  });

  group('the pointer', () {
    setUp(() {
      c.update(0, 0, 0.5);
    });

    test('moves by itself, past the middle too', () {
      final by =
          DuoDesktop.push(c, const Offset(300, 400), const Offset(150, 30));
      expect(by, const Offset(150, 30));
      expect((c.x, c.y), (0, 0));
    });

    test('pushes the picture at the edge, and back', () {
      // At 400 of 428, and 40 on.
      expect(DuoDesktop.push(c, const Offset(800, 400), const Offset(40, 0)),
          const Offset(40, 0));
      expect(c.x, 428 - DuoDesktop.edge - 440);
      final was = c.x;
      DuoDesktop.push(c, const Offset(880, 400), const Offset(-100, 0));
      expect(c.x, was, reason: 'on the way back it moves alone at first');
      DuoDesktop.push(c, const Offset(680, 400), const Offset(-330, 0));
      expect(c.x, 0);
    });

    test('ends at the end of the desktop', () {
      final by =
          DuoDesktop.push(c, const Offset(2870, 1790), const Offset(99, 99));
      expect(by, const Offset(4.5, 4.5));
      expect((c.x, c.y), (428 - 1440, 879 - 900));
    });
  });

  testWidgets('only on a regular iPhone; the Mac gets all its windows',
      (t) async {
    addTearDown(t.view.reset);
    addTearDown(DuoDesktop.reset);
    final lib = DuoLibrary.instance, move = DuoMove.instance;
    final sent = <Map<String, dynamic>>[];
    lib
      ..features = {'unfolded', 'snap-front'}
      ..send = sent.add;
    t.view.devicePixelRatio = 3;
    for (final duo in const [Size(466, 678), Size(669, 951)]) {
      t.view.physicalSize = duo * 3;
      DuoDesktop.set(true);
      expect(DuoDesktop.on, false);
    }
    expect(sent, isEmpty);
    t.view.physicalSize = const Size(428, 926) * 3;
    move.snapped.value = true;
    DuoDesktop.set(true);
    expect(DuoDesktop.on, true);
    // Not one that is only snapped any more: its menu bar is there.
    expect(sent.last, {'cmd': 'posture', 'open': true});
    expect(move.snapped.value, false);
    expect(move.hasButton, false);
    DuoDesktop.set(false);
    expect(sent.last, {'cmd': 'posture', 'open': false});
    expect(move.hasButton, true);
    await t.pump(const Duration(seconds: 1));
  });

  group('fingers on the glass', () {
    setUpAll(() async {
      isTest = true;
      await initGlobalFFI();
    });

    Future<void> start(WidgetTester t, {required bool touch}) async {
      addTearDown(t.view.reset);
      addTearDown(DuoDesktop.reset);
      t.view.devicePixelRatio = 3;
      t.view.physicalSize = const Size(428, 926) * 3;
      if (gFFI.ffiModel.touchMode != touch) gFFI.ffiModel.toggleTouchMode();
      gFFI.ffiModel.pi
        ..currentDisplay = 0
        ..displays.value = [
          Display()
            ..width = 2880
            ..height = 1800
        ];
      await t.runAsync(() async {
        await gFFI.ffiModel.updateCurDisplay(gFFI.sessionId);
        final r = ui.PictureRecorder();
        Canvas(r).drawColor(const Color(0xFFFFFFFF), BlendMode.src);
        await gFFI.imageModel
            .update(await r.endRecording().toImage(2880, 1800));
      });
      DuoLibrary.instance
        ..features = {'unfolded'}
        ..send = (_) {};
      DuoDesktop.set(true);
      await DuoDesktop.setOneFinger(true);
      await t.pumpWidget(MaterialApp(
          home: DuoGestureRegion(ffi: gFFI, child: const SizedBox.expand())));
      await t.pump(const Duration(milliseconds: 500));
      gFFI.canvasModel.update(-100, -50, 0.6);
      _mouse.clear();
    }

    Future<void> slide(WidgetTester t, int fingers, Offset by) async {
      final all = [
        for (var i = 0; i < fingers; i++)
          await t.startGesture(Offset(150 + i * 80, 400), pointer: 20 + i)
      ];
      var at = Duration.zero;
      for (var n = 0; n < 10; n++) {
        at += const Duration(milliseconds: 12);
        for (final g in all) {
          await g.moveBy(by / 10, timeStamp: at);
        }
        await t.pump(const Duration(milliseconds: 12));
      }
      await t.pump(const Duration(milliseconds: 300));
      for (final g in all) {
        await g.up(timeStamp: at + const Duration(milliseconds: 300));
      }
      await t.pump(const Duration(seconds: 2));
    }

    bool scrolled() => _mouse.any((m) => m.contains('trackpad'));
    Offset at() => Offset(gFFI.canvasModel.x, gFFI.canvasModel.y);

    for (final one in [true, false]) {
      testWidgets('touch mode, ${one ? 'one' : 'two'} for the picture',
          (t) async {
        await start(t, touch: true);
        await DuoDesktop.setOneFinger(one);
        await slide(t, one ? 1 : 2, const Offset(-60, -80));
        expect(scrolled(), false);
        expect(at(), within(distance: 9, from: const Offset(-160, -130)));
        final was = at();
        await slide(t, one ? 2 : 1, const Offset(0, -80));
        expect(scrolled(), true);
        expect(at(), was);
        // All of it in sight: one finger scrolls too.
        DuoDesktop.zoom(gFFI.canvasModel, 0, const Offset(200, 400));
        _mouse.clear();
        await slide(t, 1, const Offset(0, -80));
        expect(scrolled(), true);
      });
    }

    for (final touch in [true, false]) {
      testWidgets(
          'a pinch zooms the picture, ${touch ? 'touch' : 'mouse'} mode',
          (t) async {
        await start(t, touch: touch);
        final c = gFFI.canvasModel;
        for (final (from, by) in [(40.0, 6.0), (100.0, -6.0)]) {
          final was = c.scale;
          _mouse.clear();
          final a = await t.startGesture(Offset(200 - from, 400), pointer: 31);
          final b = await t.startGesture(Offset(200 + from, 400), pointer: 32);
          for (var i = 0; i < 10; i++) {
            await a.moveBy(Offset(-by, 0));
            await b.moveBy(Offset(by, 0));
            await t.pump(const Duration(milliseconds: 12));
          }
          await a.up();
          await b.up();
          await t.pump(const Duration(seconds: 1));
          expect(
              c.scale, by > 0 ? greaterThan(was * 1.2) : lessThan(was / 1.2));
          expect(scrolled(), false);
        }
      });
    }

    testWidgets('one-finger scrolling off, and two move the picture',
        (t) async {
      await start(t, touch: true);
      DuoGestureSettings.swipeToScroll = false;
      addTearDown(() => DuoGestureSettings.swipeToScroll = true);
      await DuoDesktop.setOneFinger(false);
      final was = at();
      await slide(t, 1, const Offset(0, -80));
      expect(scrolled(), true);
      expect(_mouse.join(), isNot(contains('down')));
      expect(at(), was);
    });

    testWidgets('mouse mode: the pointer pushes, two fingers move', (t) async {
      await start(t, touch: false);
      final c = gFFI.cursorModel;
      await slide(t, 1, const Offset(3, 3));
      expect(at(), const Offset(-100, -50));
      // To the right edge and on.
      for (var i = 0; i < 8; i++) {
        await slide(t, 1, const Offset(110, 0));
      }
      expect(at().dx, lessThan(-200));
      expect(at().dy, -50);
      final p = at().dx + c.x * gFFI.canvasModel.scale;
      expect(p, closeTo(gFFI.canvasModel.getSize().width - DuoDesktop.edge, 1));
      expect(scrolled(), false);
      final last = _mouse.last;
      expect(last, contains('"x":"${c.x.toInt()}"'));
      // Two fingers move it too, whatever the setting for touch mode.
      for (final one in [true, false]) {
        await DuoDesktop.setOneFinger(one);
        final was = at();
        await slide(t, 2, const Offset(60, 0));
        expect(at().dx, greaterThan(was.dx + 40));
        expect(scrolled(), false);
      }
      DuoDesktop.zoom(gFFI.canvasModel, 0, const Offset(200, 400));
      await slide(t, 2, const Offset(0, -80));
      expect(scrolled(), true, reason: 'all of it in sight');
    });

    testWidgets('the scroll button: hold and slide, the further the faster',
        (t) async {
      await start(t, touch: false);
      expect(duoShowsScrollButton(gFFI), true);
      await t.pumpWidget(
          MaterialApp(home: Center(child: DuoScrollButton(ffi: gFFI))));
      final was = at();
      List<int> sent() => [
            for (final m in _mouse)
              if (jsonDecode(m) case {'type': 'trackpad', 'y': final String y})
                int.parse(y)
          ];
      Future<int> hold(double by, {bool natural = true}) async {
        DuoGestureSettings.natural = natural;
        _mouse.clear();
        final g =
            await t.startGesture(t.getCenter(find.byType(DuoScrollButton)));
        await g.moveBy(Offset(0, by.sign * 25));
        await g.moveBy(Offset(0, by - by.sign * 25));
        for (var i = 0; i < 30; i++) {
          await t.pump(const Duration(milliseconds: 16));
        }
        final all = sent();
        await g.up();
        await t.pump(const Duration(milliseconds: 16));
        _mouse.clear();
        await t.pump(const Duration(seconds: 1));
        expect(sent(), isEmpty, reason: 'it stops with the thumb');
        return all.fold<int>(0, (a, b) => a + b);
      }

      addTearDown(() => DuoGestureSettings.natural = true);
      final down = await hold(40), far = await hold(120);
      expect(down, lessThan(0)); // as fingers that push the page up
      expect(far, lessThan(down * 3));
      expect(await hold(-40), closeTo(-down, 2));
      expect(await hold(40, natural: false), closeTo(down, 2));
      expect(at(), was);
    });

    testWidgets('the scroll button held, and another finger on the picture',
        (t) async {
      await start(t, touch: false);
      await t.pumpWidget(MaterialApp(
          home: Stack(children: [
        Positioned.fill(
            child: DuoGestureRegion(ffi: gFFI, child: const SizedBox.expand())),
        Positioned(right: 0, bottom: 200, child: DuoScrollButton(ffi: gFFI)),
      ])));
      final was = at(), pointer = gFFI.cursorModel.offset;
      final thumb = await t.startGesture(
          t.getCenter(find.byType(DuoScrollButton)),
          pointer: 41);
      await t.pump(const Duration(seconds: 1));
      _mouse.clear();
      await slide(t, 1, const Offset(0, -80));
      expect(scrolled(), true);
      expect(_mouse.join(), isNot(contains('down')));
      expect(gFFI.cursorModel.offset, pointer);
      expect(at(), was);
      // Resting there is no right click, and the thumb that slips scrolls nothing.
      _mouse.clear();
      final rest = await t.startGesture(const Offset(200, 400), pointer: 42);
      await thumb.moveBy(const Offset(0, 60));
      await t.pump(const Duration(seconds: 2));
      expect(_mouse, isEmpty);
      await rest.cancel();
      await thumb.up();
      await t.pump(const Duration(seconds: 1));
      // Let go: the finger moves the pointer again.
      _mouse.clear();
      await slide(t, 1, const Offset(0, -40));
      expect(scrolled(), false);
      expect(gFFI.cursorModel.offset, isNot(pointer));
    });

    testWidgets('where the scroll button shows', (t) async {
      await start(t, touch: false);
      expect(duoShowsScrollButton(gFFI), true);
      gFFI.ffiModel.toggleTouchMode();
      expect(duoShowsScrollButton(gFFI), false);
      gFFI.ffiModel.toggleTouchMode();
      DuoDesktop.set(false);
      expect(duoShowsScrollButton(gFFI), false);
      // On the Duo only once it is switched on.
      for (final duo in const [Size(466, 678), Size(669, 951)]) {
        t.view.physicalSize = duo * 3;
        expect(duoShowsScrollButton(gFFI), false);
        await setDuoScrollOnDuo(true);
        expect(duoShowsScrollButton(gFFI), true);
        await setDuoScrollOnDuo(false);
      }
      await t.pump(const Duration(seconds: 1));
    });
  });
}
