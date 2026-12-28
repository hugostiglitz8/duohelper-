// the owner's notes on build 121: the big lights, moving a window in one go, menus
// above the keyboard, and taps meant for touch mode.

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/duo/duo_context.dart';
import 'package:flutter_hbb/duo/duo_frame.dart';
import 'package:flutter_hbb/duo/duo_hidden_field.dart';
import 'package:flutter_hbb/duo/duo_icon_bar.dart';
import 'package:flutter_hbb/duo/duo_keyboard.dart';
import 'package:flutter_hbb/duo/duo_library.dart';
import 'package:flutter_hbb/duo/duo_lights.dart';
import 'package:flutter_hbb/duo/duo_mode_hint.dart';
import 'package:flutter_hbb/duo/duo_pointer_away.dart';
import 'package:flutter_hbb/duo/duo_pointer_show.dart';
import 'package:flutter_hbb/duo/duo_split.dart';
import 'package:flutter_hbb/duo/duo_toolbar.dart';
import 'package:flutter_hbb/duo/duo_windows.dart';
import 'package:flutter_hbb/generated_bridge.dart' hide Display;
import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_test/flutter_test.dart';

class _NoRust implements RustdeskImpl {
  @override
  dynamic noSuchMethod(Invocation i) {
    final name = '${i.memberName}';
    if (name.contains('sessionSendMouse') ||
        name.contains('SetLocalOption') ||
        name.contains('sessionSetSize')) return Future<void>.value();
    if (name.contains('sessionGet') && !name.contains('Sync')) {
      return Future<Null>.value();
    }
    if (name.contains('translate')) return '${i.namedArguments[#name]}';
    if (name.contains('"is')) return false;
    return name.contains('Sync') || name.contains('et') ? '' : null;
  }
}

void main() {
  setUpAll(() async {
    platformFFI.setBindingForTesting(_NoRust());
    isTest = true;
    await initGlobalFFI();
  });

  group('menus and the keyboard', () {
    const screen = Size(669, 951);
    test('a list stops short of it and scrolls', () {
      final r = duoContextPlace(const Offset(200, 120), 700, screen, 420);
      expect((r.top, r.bottom), (126, 951 - 420 - 12));
      // Too little below the button: higher up, still with some rows.
      final low = duoContextPlace(const Offset(200, 480), 700, screen, 420);
      expect(low.bottom, 951 - 420 - 12);
      expect(low.height, 180);
      // Without it: as before.
      expect(duoContextPlace(const Offset(200, 120), 700, screen).bottom, 826);
    });
  });

  group('the menus that are pulled down', () {
    test('their two signs are beside them, not over them', () {
      // Next to the side rail, 466 points wide in all.
      const room = 362.0;
      final (width, right) = duoPullPlace(room, signs: true, edge: 94);
      expect(width, 322); // and 40 for the signs
      expect(right, 94 + 40);
      // Room on both sides, or no signs: as wide and centered as before.
      expect(duoPullPlace(446, signs: true, edge: 10), (330, 10));
      expect(duoPullPlace(room, signs: false, edge: 94), (330, 94));
    });
  });

  group('taps in mouse mode that look like touch mode', () {
    const screen = Size(466, 678), pointer = Offset(233, 170);
    late DuoModeHint h;
    late DateTime now;
    bool tap(double x, double y, [int after = 1200]) {
      now = now.add(Duration(milliseconds: after));
      return h.tapped(Offset(x, y), pointer, screen, now: now);
    }

    setUp(() {
      h = DuoModeHint();
      now = DateTime(2026, 12, 27);
    });

    test('two in a row, the pointer not moved', () {
      expect(tap(60, 300), false);
      expect(tap(60, 300), true);
      // Not again right away.
      expect([tap(60, 300), tap(80, 320)], [false, false]);
      now = now.add(const Duration(seconds: 25));
      expect([tap(60, 300), tap(80, 320)], [false, true]);
    });

    test('not for ordinary mouse work', () {
      // The pointer was moved before each.
      for (var i = 0; i < 4; i++) {
        h.moved();
        expect(tap(60, 300), false);
      }
      // Clicking on and on at the same place.
      for (var i = 0; i < 4; i++) {
        expect(tap(70, 310), false);
      }
      // The thumb's place at the bottom, and right at the pointer.
      h.forget();
      for (var i = 0; i < 4; i++) {
        expect(tap(400, 600), false);
        expect(tap(240, 200), false);
      }
    });

    test('a double click is one', () {
      expect(tap(60, 300), false);
      expect(tap(62, 300, 200), false);
      expect(tap(60, 340), true);
    });
  });

  testWidgets('the pointer visits the finger and is back', (t) async {
    final at = <Offset>[];
    // As RustDesk's pointer: what draws it listens.
    final drawn = ValueNotifier(Offset.zero);
    DuoPointerShow.sampleAt = () => const Offset(200, 100);
    DuoPointerShow.sampleMove = (p) {
      at.add(p);
      drawn.value = p;
    };
    addTearDown(() {
      DuoPointerShow.sampleAt = null;
      DuoPointerShow.sampleMove = null;
    });
    await t.pumpWidget(MaterialApp(
        home: SizedBox.expand(
            child: ValueListenableBuilder(
                valueListenable: drawn, builder: (_, p, __) => Text('$p')))));
    final context = t.element(find.byType(SizedBox).last);
    DuoPointerShow.visit(context, gFFI, const Offset(500, 400));
    await t.pump(const Duration(milliseconds: 100));
    expect(at, isEmpty); // the click goes first
    for (var i = 0; i < 100; i++) {
      await t.pump(const Duration(milliseconds: 20));
    }
    expect(at.any((p) => (p - const Offset(500, 400)).distance < 1), true);
    expect(at.last, const Offset(200, 100));
    // Another finger meanwhile: back at once.
    at.clear();
    DuoPointerShow.visit(context, gFFI, const Offset(500, 400));
    for (var i = 0; i < 40; i++) {
      await t.pump(const Duration(milliseconds: 20));
    }
    expect(at.last, isNot(const Offset(200, 100)));
    await t.tapAt(const Offset(300, 300));
    await t.pump();
    expect(at.last, const Offset(200, 100));
    expect(find.text('${const Offset(200, 100)}'), findsOneWidget);
    expect(t.takeException(), isNull);
    // Right away: it doesn't even begin.
    at.clear();
    DuoPointerShow.visit(context, gFFI, const Offset(500, 400));
    await t.tapAt(const Offset(300, 300));
    await t.pump(const Duration(seconds: 1));
    expect(at, isEmpty);
  });

  testWidgets('the pointer hides while typing', (t) async {
    DuoKeyboardHooks.isOpen = () => true;
    addTearDown(() {
      DuoKeyboardHooks.isOpen = null;
      t.view.reset();
    });
    await t.pumpWidget(
        const MaterialApp(home: DuoPointerWhileTyping(child: Text('pointer'))));
    bool there() => t.widget<Visibility>(find.byType(Visibility)).visible;
    expect(there(), true);
    t.view.viewInsets = const FakeViewPadding(bottom: 900);
    await t.pump();
    expect(there(), false);
    DuoPointerAway.moved(); // a finger in mouse mode
    await t.pump();
    expect(there(), true);
    duoKeyTyped();
    await t.pump();
    expect(there(), false);
    t.view.resetViewInsets();
    await t.pump();
    expect(there(), true);
    duoKeyTyped(); // a key without the keyboard: nothing to hide for
    await t.pump();
    expect(there(), true);
  });

  testWidgets('the pointer hides when it is still, sooner in touch mode',
      (t) async {
    final f = gFFI.ffiModel, was = f.touchMode;
    addTearDown(() {
      if (f.touchMode != was) f.toggleTouchMode();
    });
    Future<void> wait(int ms) => t.pump(Duration(milliseconds: ms));
    bool there() => t.widget<Visibility>(find.byType(Visibility)).visible;
    if (f.touchMode) f.toggleTouchMode();
    await t.pumpWidget(
        const MaterialApp(home: DuoPointerWhileTyping(child: Text('pointer'))));
    await wait(2900);
    expect(there(), true);
    await wait(200);
    await t.pump();
    expect(there(), false);
    DuoPointerAway.used(); // a click
    await t.pump();
    expect(there(), true);
    f.toggleTouchMode();
    DuoPointerAway.used();
    await wait(1100);
    await t.pump();
    expect(there(), false);
    // The computer says where it is now.
    gFFI.cursorModel.updateCursorPosition({'x': '30', 'y': '40'}, gFFI.id);
    await t.pump();
    expect(there(), true);
    // The trackpad on the phone, in touch mode.
    DuoPointerAway.moved();
    await wait(1100);
    await t.pump();
    expect(there(), true);
    await wait(2000);
    await t.pump();
    expect(there(), false);
  });

  // Our line in RustDesk's file: an update could lose it.
  test('the session page draws the pointer that way', () {
    final page = File('lib/mobile/pages/remote_page.dart').readAsStringSync();
    expect(page, contains('DuoPointerWhileTyping(child: CursorPaint('));
  });

  group('the big lights', () {
    final sent = <Map<String, dynamic>>[];
    final bar = DuoToolbar.instance, move = DuoMove.instance;
    Finder light(DuoLight l) =>
        find.byWidgetPredicate((w) => w is DuoLightCircle && w.light == l);

    Future<void> start(WidgetTester t, {bool toolbar = true}) async {
      t.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(951, 669);
      gFFI.ffiModel.pi.displays
        ..clear()
        ..add(Display()
          ..width = 951
          ..height = 669);
      gFFI.ffiModel.pi.currentDisplay = 0;
      gFFI.canvasModel.update(0, 0, 1);
      await t.runAsync(() async {
        final r = ui.PictureRecorder();
        Canvas(r).drawColor(Colors.white, BlendMode.src);
        await gFFI.imageModel.update(await r.endRecording().toImage(951, 669));
      });
      sent.clear();
      bar.onForTest = true;
      DuoLibrary.instance
        ..features = {
          'toolbar', 'move', 'resize', 'unfolded', 'split', //
        }
        ..send = sent.add;
      DuoWindows.instance.free = true;
      DuoFrame.instance
        ..at = const Rect.fromLTWH(.1, .1, .5, .6)
        ..lights = const Rect.fromLTWH(.11, .12, .05, .02)
        ..can = const ['close', 'min', 'full', 'resize'];
      bar.handle({
        'type': 'toolbar-at',
        'n': 1,
        'at': toolbar ? [.1, .1, .5, .08] : null,
        'read': false,
      });
      await t.pumpWidget(const MaterialApp(home: SizedBox.expand()));
      addTearDown(() {
        t.view.reset();
        gFFI.ffiModel.pi.displays.clear();
        DuoWindows.instance.reset();
        DuoFrame.instance.reset();
        bar.reset();
        DuoLibrary.instance
          ..features = {}
          ..send = null;
      });
    }

    Future<void> up(WidgetTester t) async {
      duoFloatingLights(t.element(find.byType(SizedBox).last), gFFI,
          const Rect.fromLTWH(105, 80, 48, 14));
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      expect(light(DuoLight.close), findsOneWidget);
    }

    testWidgets('a swipe up from them, or the arrow, puts the toolbar away',
        (t) async {
      await start(t);
      final arrow = find.byIcon(Icons.keyboard_arrow_up);
      await up(t);
      expect(bar.active, true);
      // Level with them, at the toolbar's other end.
      final place = bar.placeWithLights(const Size(951, 669), gFFI)!;
      final red = t.getRect(light(DuoLight.close));
      final at = t.getRect(find.bySemanticsLabel('Smaller toolbar'));
      expect(at.center.dy, red.center.dy);
      expect(at.height, red.height + 16);
      expect(at.right, closeTo(place.right, 1));
      await t.dragFrom(t.getCenter(light(DuoLight.full)), const Offset(4, -60));
      await t.pump();
      expect((bar.active, light(DuoLight.close).evaluate().length), (false, 0));
      expect(sent.where((m) => m['cmd'] == 'fill'), isEmpty);
      await up(t);
      await t.tap(arrow);
      await t.pump();
      expect((bar.active, light(DuoLight.close).evaluate().length), (false, 0));
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('without the big toolbar there is no arrow', (t) async {
      await start(t, toolbar: false);
      await up(t);
      expect(find.byIcon(Icons.keyboard_arrow_up), findsNothing);
      await t.tapAt(const Offset(800, 600));
      await t.pump(const Duration(seconds: 1));
    });

    List<Map<String, dynamic>> moves() => [
          for (final m in sent)
            if (m['cmd'] == 'move') m
        ];

    testWidgets('blue, and on with the same finger', (t) async {
      await start(t);
      await up(t);
      final g = await t.startGesture(t.getCenter(light(DuoLight.move)));
      await g.moveBy(const Offset(0, 20));
      await t.pump();
      expect((move.moving, move.carrying), (true, true));
      expect(moves().single['begin'], true);
      await g.moveBy(const Offset(30, 10)); // the Mac hasn't answered yet
      await t.pump(const Duration(milliseconds: 40));
      expect(moves().length, 1);
      move.handle({'type': 'move', 'ok': true, 'w': 951});
      expect((moves().last['x'], moves().last['y']), (30, 30));
      expect(find.byIcon(Icons.check), findsNothing);
      await g.moveBy(const Offset(10, 0));
      await t.pump(const Duration(milliseconds: 40));
      expect(moves().last['x'], 40);
      await g.up();
      await t.pump();
      expect(moves().last, {'cmd': 'move', 'drop': true});
      await t.pump(const Duration(seconds: 1));
      expect(move.moving, false); // that was all
      expect(moves().last, {'cmd': 'move', 'end': true});
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('up from blue: quick for the toolbar, held for the window',
        (t) async {
      await start(t);
      await up(t);
      Duration ms(int n) => Duration(milliseconds: n);
      var g = await t.createGesture();
      await g.down(t.getCenter(light(DuoLight.move)), timeStamp: ms(1000));
      await g.moveBy(const Offset(1, -16), timeStamp: ms(1060));
      expect((bar.active, move.moving), (true, false));
      await g.moveBy(const Offset(1, -16), timeStamp: ms(1300));
      await g.up(timeStamp: ms(1310));
      await t.pump();
      expect((bar.active, move.moving), (false, false));
      expect(moves(), isEmpty);
      await up(t);
      g = await t.createGesture();
      await g.down(t.getCenter(light(DuoLight.move)), timeStamp: ms(2000));
      await g.moveBy(const Offset(1, -16), timeStamp: ms(2300));
      await t.pump();
      expect((move.moving, move.carrying), (true, true));
      await g.up(timeStamp: ms(2400));
      move.done();
      await t.pump(const Duration(seconds: 1));
      // Quick, but it turns to the side: the window after all.
      await up(t);
      g = await t.createGesture();
      await g.down(t.getCenter(light(DuoLight.move)), timeStamp: ms(5000));
      await g.moveBy(const Offset(1, -16), timeStamp: ms(5060));
      await g.moveBy(const Offset(40, 0), timeStamp: ms(5100));
      await t.pump();
      expect(move.carrying, true);
      await g.up(timeStamp: ms(5200));
      move.done();
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('snapped that way: it waits for the other half', (t) async {
      await start(t);
      await up(t);
      final g = await t.startGesture(t.getCenter(light(DuoLight.move)));
      await g.moveBy(const Offset(-60, 20));
      await g.up(); // before the Mac answered
      await t.pump();
      expect(moves().length, 1);
      move.handle({'type': 'move', 'ok': true, 'w': 951});
      expect([moves()[1]['x'], moves()[2]['drop']], [-60, true]);
      DuoFrame.instance
        ..dock = DuoSide.left
        ..moved();
      await t.pump(const Duration(seconds: 1));
      expect(move.moving, true);
      expect(find.byIcon(Icons.check), findsOneWidget);
      move.done();
      await t.pump(const Duration(seconds: 1));
    });

    testWidgets('a tap on blue is as it was', (t) async {
      await start(t);
      await up(t);
      await t.tap(light(DuoLight.move), warnIfMissed: false);
      await t.pump();
      expect((move.moving, move.carrying), (true, false));
      expect(find.byIcon(Icons.check), findsOneWidget);
      await t.pump(const Duration(seconds: 2));
      expect(move.moving, true);
      move.done();
      await t.pump(const Duration(seconds: 1));
    });
  });
}
