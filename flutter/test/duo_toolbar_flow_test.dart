// From the lights to what goes to DuoDisplay, with a stand-in for
// the Rust side.
//
// Pictures: DUO_MAC=<a picture of a Mac's screen> DUO_SHOTS=<folder> flutter
// test --update-goldens test/duo_toolbar_flow_test.dart

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/duo/duo_apps.dart';
import 'package:flutter_hbb/duo/duo_actions.dart' show DuoRailButton;
import 'package:flutter_hbb/duo/duo_context.dart';
import 'package:flutter_hbb/duo/duo_gestures.dart';
import 'package:flutter_hbb/duo/duo_library.dart';
import 'package:flutter_hbb/duo/duo_frame.dart';
import 'package:flutter_hbb/duo/duo_hd.dart';
import 'package:flutter_hbb/duo/duo_icon_bar.dart';
import 'package:flutter_hbb/duo/duo_keyboard.dart';
import 'package:flutter_hbb/duo/duo_lights.dart';
import 'package:flutter_hbb/duo/duo_rail.dart';
import 'package:flutter_hbb/duo/duo_windows.dart';
import 'package:flutter_hbb/duo/duo_toolbar.dart';
import 'package:flutter_hbb/generated_bridge.dart' hide Display;
import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_test/flutter_test.dart';

final _mouse = <String>[];

class _NoRust implements RustdeskImpl {
  @override
  dynamic noSuchMethod(Invocation i) {
    final name = '${i.memberName}';
    if (name.contains('sessionSendMouse')) {
      _mouse.add('${i.namedArguments[#msg]}');
      return Future<void>.value();
    }
    if (name.contains('sessionSetSize')) return Future<void>.value();
    if (name.contains('sessionGet') && !name.contains('Sync')) {
      return Future<Null>.value();
    }
    if (name.contains('translate')) return '${i.namedArguments[#name]}';
    if (name.contains('"is')) return false;
    if (name.contains('SetLocalOption')) return Future<void>.value();
    return name.contains('Sync') || name.contains('et') ? '' : null;
  }
}

const _items = [
  ('paragraph style', 'menu', 14, 96),
  ('bold', 'toggle', 118, 42),
  ('italic', 'toggle', 160, 42),
  ('underline', 'toggle', 202, 42),
  ('text color', 'button', 296, 44),
  ('typeface', 'menu', 396, 164),
  ('style', 'menu', 566, 164),
  ('align left', 'toggle', 760, 48),
  ('line spacing', 'menu', 826, 106),
];

void main() {
  final sent = <Map<String, dynamic>>[];
  final bar = DuoToolbar.instance;
  final shots = Platform.environment['DUO_SHOTS'];

  setUpAll(() async {
    platformFFI.setBindingForTesting(_NoRust());
    isTest = true;
    await initGlobalFFI();
    if (!gFFI.ffiModel.touchMode) gFFI.ffiModel.toggleTouchMode();
    if (shots == null) return;
    final dir = '${Platform.environment['FLUTTER_ROOT']}'
        '/bin/cache/artifacts/material_fonts';
    for (final (f, file) in [
      ('MaterialIcons', 'MaterialIcons-Regular.otf'),
      ('Roboto', 'Roboto-Regular.ttf')
    ]) {
      final b = File('$dir/$file').readAsBytesSync();
      await (FontLoader(f)..addFont(Future.value(ByteData.sublistView(b))))
          .load();
    }
  });

  Future<void> start(WidgetTester t, {bool read = true}) async {
    sent.clear();
    _mouse.clear();
    bar.onForTest = true;
    t.view.devicePixelRatio = 2;
    t.view.physicalSize = const Size(1040, 1500);
    addTearDown(t.view.reset);
    await t.runAsync(() async {
      final mac = Platform.environment['DUO_MAC'];
      final ui.Image image;
      if (mac == null) {
        final r = ui.PictureRecorder();
        Canvas(r).drawColor(Colors.white, BlendMode.src);
        image = await r.endRecording().toImage(1040, 1500);
      } else {
        image = await decodeImageFromList(File(mac).readAsBytesSync());
      }
      await gFFI.imageModel.update(image);
    });
    gFFI.canvasModel.update(0, 0, 0.5);
    DuoLibrary.instance
      ..features = {'toolbar', 'context'}
      ..send = sent.add;
    bar.handle({
      'type': 'toolbar-at',
      'n': 1,
      'at': [0, 66 / 1500, 1, 62 / 1500],
      'read': read,
    });
    await t.pumpWidget(MaterialApp(
        debugShowCheckedModeBanner: false,
        home: DuoGestureRegion(
            ffi: gFFI,
            child: ListenableBuilder(
                listenable: gFFI.imageModel,
                builder: (_, __) => SizedBox.expand(
                    child: RawImage(
                        image: gFFI.imageModel.image, fit: BoxFit.fill))))));
    await t.pump(const Duration(milliseconds: 100));
    _mouse.clear(); // the pointer's first place
  }

  void answer() => bar.handle({
        'type': 'toolbar',
        'ok': true,
        'id': 4,
        'app': 'TextEdit',
        'items': [
          for (final (i, (n, k, x, w)) in _items.indexed)
            {
              'i': i,
              't': n,
              'k': k,
              'on': true,
              if (n == 'bold') 'sel': true,
              if (n == 'text color') 'click': true,
              'at': [x / 1040, 76 / 1500, w / 1040, 42 / 1500],
            }
        ],
      });

  Future<void> open(WidgetTester t) async {
    bar.openAlone(t.element(find.byType(DuoGestureRegion)), gFFI);
    await t.pump();
  }

  Future<void> shot(WidgetTester t, String name) async {
    if (shots == null) return;
    await expectLater(
        find.byType(MaterialApp), matchesGoldenFile('$shots/$name.png'));
  }

  Future<void> end(WidgetTester t) async {
    bar.close();
    DuoContext.instance.reset();
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 4));
  }

  /// Where the middle of an item is in ours.
  Offset spot(WidgetTester t, String name) {
    final (_, _, x, w) = _items.firstWhere((i) => i.$1 == name);
    final r = t.getRect(find.descendant(
        of: find.byType(DuoToolbarZoomed), matching: find.byType(CustomPaint)));
    return Offset(r.left + (x + w / 2) / 1040 * r.width,
        r.top + (97 - 66) / 62 * r.height);
  }

  testWidgets('a toggle is a click and it stays, a menu is our own list',
      (t) async {
    await start(t);
    await open(t);
    expect(sent, [
      {'cmd': 'toolbar'}
    ]);
    expect(_mouse, isEmpty);
    answer();
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    await shot(t, 'toolbar-zoomed');
    sent.clear();
    await t.tapAt(spot(t, 'italic'));
    await t.pump(const Duration(milliseconds: 100));
    expect(sent, isEmpty);
    expect(_mouse.join(), allOf(contains('down'), contains('up')));
    expect(bar.active, isTrue);
    _mouse.clear();
    await t.tapAt(spot(t, 'paragraph style'));
    await t.pump(const Duration(milliseconds: 100));
    // It waits for the menu before the button that opens it is pressed.
    expect([for (final m in sent) m['cmd']], ['context', 'toolbar']);
    expect(sent.last,
        {'cmd': 'toolbar', 'id': 4, 'i': 0, 'title': 'paragraph style'});
    expect(bar.active, isTrue);
    expect(_mouse, isEmpty);
    // It wasn't there any more: a click after all.
    bar.handle({'type': 'toolbar-press', 'ok': false});
    await t.pump(const Duration(milliseconds: 100));
    expect(_mouse.join(), contains('down'));
    await end(t);
  });

  testWidgets('an app that says nothing: only clicks', (t) async {
    await start(t, read: false);
    await open(t);
    await t.pump(const Duration(milliseconds: 300));
    expect(sent, isEmpty);
    await shot(t, 'toolbar-end');
    await t.drag(find.byType(DuoToolbarZoomed), const Offset(-700, 0));
    await t.pumpAndSettle();
    await t.tapAt(spot(t, 'line spacing'));
    await t.pump(const Duration(milliseconds: 100));
    expect(sent, isEmpty);
    expect(_mouse.join(), contains('down'));
    expect(bar.active, isTrue);
    await end(t);
  });

  Map<String, dynamic> at(int n, double top, double height) => {
        'type': 'toolbar-at',
        'n': n,
        'at': [0, top / 1500, 1, height / 1500],
        'read': true
      };

  testWidgets('another window: gone; the same one with tabs: it follows',
      (t) async {
    await start(t);
    await open(t);
    await t.pump(const Duration(milliseconds: 300));
    sent.clear();
    bar.handle(at(1, 66, 100));
    await t.pump();
    expect(t.getSize(find.byType(DuoToolbarZoomed)).height, closeTo(110, .1));
    await t.pump(const Duration(milliseconds: 300));
    expect(sent.single, {'cmd': 'toolbar'}); // what is in it now
    bar.handle(at(2, 66, 62));
    await t.pump();
    expect(bar.active, isFalse);
    // None at all: only if that lasts.
    bar.handle(at(1, 66, 62));
    await open(t);
    bar.handle({'type': 'toolbar-at', 'n': 1});
    await t.pump(const Duration(seconds: 1));
    expect(bar.active, isTrue);
    bar.handle(at(1, 66, 62));
    await t.pump(const Duration(seconds: 2));
    expect(bar.active, isTrue);
    bar.handle({'type': 'toolbar-at', 'n': 0});
    await t.pump(const Duration(seconds: 2));
    expect(bar.active, isFalse);
    expect(bar.area, isNull);
    await end(t);
  });

  testWidgets('what a tap in it brings up does not close it', (t) async {
    await start(t);
    await open(t);
    await t.pump(const Duration(milliseconds: 300));
    answer();
    for (final (name, away) in [
      ('a popover', at(7, 200, 40)),
      ('nothing', {'type': 'toolbar-at', 'n': 0})
    ]) {
      await t.tapAt(spot(t, 'bold'));
      await t.pump(const Duration(milliseconds: 300));
      bar.handle(away);
      await t.pump(const Duration(seconds: 3));
      expect(bar.active, isTrue, reason: name);
      expect(bar.area!.top, closeTo(66 / 1500, .0001), reason: name);
      bar.handle(at(1, 66, 62));
      await t.pump(const Duration(seconds: 5));
      expect(bar.active, isTrue, reason: name);
    }
    // It really is another window now.
    sent.clear();
    bar.handle(at(7, 200, 40));
    await t.pump(const Duration(seconds: 5));
    expect(bar.active, isFalse);
    expect(sent.last, {'cmd': 'toolbar', 'closed': 'other window'});
    expect(bar.area!.top, closeTo(200 / 1500, .0001));
    await end(t);
  });

  testWidgets('a click waits for its move, and off the picture there is none',
      (t) async {
    await start(t);
    final pi = gFFI.ffiModel.pi, was = pi.platform;
    pi.platform = kPeerPlatformMacOS;
    addTearDown(() => pi.platform = was);
    String types() => [
          for (final m in _mouse)
            RegExp('"type":"([a-z]+)"').firstMatch(m)?.group(1) ?? 'move'
        ].join(' ');
    await t.tapAt(const Offset(300, 400));
    await t.pump(const Duration(milliseconds: 10));
    expect(types(), 'move');
    await t.pump(const Duration(milliseconds: 400));
    expect(types(), 'move down up');
    // From the big toolbar too.
    _mouse.clear();
    bar.click(const Offset(200, 45), gFFI);
    await t.pump(const Duration(milliseconds: 10));
    expect(types(), 'move');
    await t.pump(const Duration(milliseconds: 100));
    expect(types(), 'move down up');
    // A drag: the button is down for a moment before it moves.
    _mouse.clear();
    final f = await t.startGesture(const Offset(200, 300));
    await t.pump(const Duration(milliseconds: 450));
    Duration ms(int n) => Duration(milliseconds: n);
    await f.moveBy(const Offset(30, 30), timeStamp: ms(450));
    await f.moveBy(const Offset(30, 30), timeStamp: ms(460));
    await t.pump(ms(100));
    await f.moveBy(const Offset(30, 30), timeStamp: ms(560));
    await f.up(timeStamp: ms(570));
    await t.pump(const Duration(milliseconds: 400));
    expect(types(), matches(r'^move down( move)+ up$'));
    // Beside the picture nothing is clicked, else it would be where the
    // pointer was.
    pi.displays
      ..clear()
      ..add(Display()
        ..width = 1040
        ..height = 1500);
    addTearDown(pi.displays.clear);
    gFFI.ffiModel.updateCurDisplay(gFFI.sessionId);
    await t.pump(ms(100));
    expect(gFFI.ffiModel.rect, const Rect.fromLTWH(0, 0, 1040, 1500));
    gFFI.canvasModel.update(0, 100, 0.5);
    _mouse.clear();
    await t.tapAt(const Offset(200, 40));
    await t.pump(const Duration(milliseconds: 400));
    bar.click(const Offset(200, 40), gFFI);
    await t.pump(ms(100));
    expect(types(), '');
    await t.tapAt(const Offset(200, 340));
    await t.pump(const Duration(milliseconds: 400));
    expect(types(), 'move down up');
    await end(t);
  });

  testWidgets('a swipe up on it or right below it closes it, a tap does not',
      (t) async {
    await start(t);
    await open(t);
    await t.pump(const Duration(milliseconds: 300));
    final r = t.getRect(find.byType(DuoToolbarZoomed));
    // Beside it everything goes to the Mac.
    await t.tapAt(r.bottomCenter + const Offset(0, 20));
    await t.pump(const Duration(milliseconds: 400));
    expect(_mouse.join(), contains('down'));
    await t.dragFrom(r.bottomCenter + const Offset(0, 20), const Offset(0, 90));
    await t.pump(const Duration(milliseconds: 400));
    await t.dragFrom(
        r.bottomCenter + const Offset(0, 300), const Offset(0, -90));
    await t.pump(const Duration(milliseconds: 400));
    await t.dragFrom(r.center, const Offset(-90, -5));
    await t.pump(const Duration(milliseconds: 400));
    expect(bar.active, isTrue);
    _mouse.clear();
    await t.dragFrom(
        r.bottomCenter + const Offset(0, 20), const Offset(0, -60));
    await t.pump(const Duration(milliseconds: 400));
    expect(bar.active, isFalse);
    expect(_mouse.join(), isNot(contains('down')));
    await open(t);
    await t.pump(const Duration(milliseconds: 300));
    await t.dragFrom(r.center, const Offset(0, -60));
    await t.pump();
    expect(bar.active, isFalse);
    await end(t);
  });

  testWidgets('Enter closes it only where that ends the typing', (t) async {
    await start(t);
    DuoLibrary.instance.features = {'toolbar', 'context', 'enter'};
    await open(t);
    for (final line in [false, true]) {
      sent.clear();
      duoBeforeEnter(gFFI);
      expect(sent.single['cmd'], 'enter');
      duoKeyboardMessage({'type': 'enter', 'done': line});
      expect(bar.active, !line);
    }
    sent.clear();
    duoBeforeEnter(gFFI);
    expect(sent, isEmpty); // nothing it could close
    await end(t);
  });

  testWidgets('only a few buttons: it stays away, unless the setting says so',
      (t) async {
    await start(t);
    addTearDown(() {
      bar.setLeast(DuoToolbar.usualLeast);
    });
    bool comes() => bar.placeWithLights(const Size(520, 750), gFFI) != null;

    for (final (count, shows) in [
      (null, true),
      (0, false),
      (4, false),
      (5, true)
    ]) {
      bar.handle({...at(1, 66, 62), if (count != null) 'count': count});
      expect(comes(), shows, reason: '$count');
      await open(t);
      expect(bar.active, shows, reason: '$count');
      bar.close();
    }
    // Fewer while it is open, in the same window: it stays.
    await open(t);
    bar.handle({...at(1, 66, 62), 'count': 3});
    expect(bar.active, isTrue);
    bar.close();
    bar.setLeast(3);
    expect(comes(), isTrue);
    bar.setLeast(4);
    expect(comes(), isFalse);
    bar.setLeast(0);
    bar.handle({...at(1, 66, 62), 'count': 0});
    expect(comes(), isTrue);
    bar.setLeast(-1);
    expect(bar.least, 0);
    await end(t);
  });

  testWidgets('the setting', (t) async {
    addTearDown(() => bar.setLeast(DuoToolbar.usualLeast));
    bar.onForTest = true;
    bar.handle({...at(1, 66, 62), 'count': 3});
    await t.pumpWidget(const MaterialApp(
        home: Scaffold(
            backgroundColor: Color(0xFF1C1D21), body: DuoToolbarLeast())));
    expect(find.text('5'), findsOneWidget);
    expect(find.text('The window in front has 3.'), findsOneWidget);
    await shot(t, 'toolbar-least');
    for (var i = 0; i < 6; i++) {
      await t.tap(find.byIcon(Icons.remove));
      await t.pump();
    }
    expect(find.text('Any'), findsOneWidget);
    await t.tap(find.byIcon(Icons.add));
    await t.pump();
    expect(find.text('1'), findsOneWidget);
  });

  testWidgets("no gap where the window's own lights were", (t) async {
    await start(t);
    final w = DuoWindows.instance;
    addTearDown(() {
      w
        ..free = false
        ..fullLights = null;
    });
    // On the phone: 10 to 40 across, in the middle of a toolbar 52 high.
    w.fullLights =
        const Rect.fromLTWH(20 / 1040, 45 / 1500, 60 / 1040, 14 / 1500);
    bar.handle(at(1, 0, 104));
    final paint = find.descendant(
        of: find.byType(DuoToolbarZoomed), matching: find.byType(CustomPaint));
    await open(t);
    await t.pumpAndSettle();
    expect(t.getTopLeft(paint).dx, 0);
    expect(t.getSize(paint).width, closeTo(480 * 2.2, .1));
    // A tap on the first button there is one on the Mac's, beside the lights.
    await t.tapAt(const Offset(22, 57));
    await t.pump(const Duration(milliseconds: 700));
    expect(_mouse.join(), contains('"x":"100"'));
    expect(
        t
            .widget<ClipRRect>(find.descendant(
                of: find.byType(DuoToolbarZoomed),
                matching: find.byType(ClipRRect)))
            .borderRadius,
        BorderRadius.zero);
    // Tabs below them: all of it is there, but the gap is slid past.
    bar.handle(at(1, 0, 136));
    await t.pumpAndSettle();
    expect(t.getTopLeft(paint).dx, closeTo(-40 * 2.2, .5));
    expect(t.getSize(paint).width, closeTo(520 * 2.2, .1));
    bar.close();
    w
      ..free = true
      ..fullLights = null;
    await open(t);
    await t.pumpAndSettle();
    expect(
        t
            .widget<ClipRRect>(find.descendant(
                of: find.byType(DuoToolbarZoomed),
                matching: find.byType(ClipRRect)))
            .borderRadius,
        BorderRadius.circular(kDuoToolbarCorner));
    await end(t);
  });

  testWidgets('settings or the App Library on top: gone', (t) async {
    await start(t);
    await open(t);
    duoCover(true);
    expect(bar.active, isFalse);
    duoCover(false);
    await end(t);
  });

  testWidgets('comes with the lights, they stay while it is used', (t) async {
    await start(t);
    DuoFrame.instance.can = const ['close', 'min', 'full'];
    addTearDown(DuoFrame.instance.reset);
    final lights = find.byWidgetPredicate(
        (w) => w is DuoLightCircle && w.light == DuoLight.close);
    void press() => duoFloatingLights(t.element(find.byType(DuoGestureRegion)),
        gFFI, const Rect.fromLTWH(10, 8, 30, 8));
    press();
    await t.pump(const Duration(milliseconds: 300));
    await t.pump(const Duration(milliseconds: 300));
    expect(lights, findsOneWidget);
    final r = t.getRect(find.byType(DuoToolbarZoomed));
    expect(t.getRect(lights).top, greaterThanOrEqualTo(r.bottom));
    await shot(t, 'linked');
    answer();
    await t.tapAt(spot(t, 'italic'));
    await t.pump(const Duration(milliseconds: 300));
    // They stay with it, and beside them the computer is there again.
    expect(lights, findsOneWidget);
    expect(bar.active, isTrue);
    expect(_mouse.join(), contains('down'));
    await t.tapAt(const Offset(260, 600));
    await t.pump(const Duration(milliseconds: 300));
    expect(lights, findsOneWidget);
    bar.close();
    await t.pump();
    expect(lights, findsNothing);
    // Not used: a tap beside them, and both go.
    press();
    await t.pump(const Duration(milliseconds: 300));
    expect(lights, findsOneWidget);
    await t.tapAt(const Offset(260, 600));
    await t.pump();
    expect(lights, findsNothing);
    expect(bar.active, isFalse);
    // Turned off in the settings: they come alone.
    bar.onForTest = false;
    press();
    await t.pump(const Duration(milliseconds: 300));
    expect(lights, findsOneWidget);
    expect(bar.active, isFalse);
    await t.tapAt(const Offset(260, 600));
    await t.pump();
    expect(lights, findsNothing);
    await end(t);
  });

  for (final (name, size, wide) in const [
    ('closed', Size(466, 678), false),
    ('closed, on its side', Size(678, 466), true),
    ('open', Size(669, 951), false),
    ('open, on its side', Size(951, 669), true),
  ])
    testWidgets('from the rail, $name: they stay through it all', (t) async {
      await start(t);
      duoRailForTest = true;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
              SystemChannels.platform_views, (_) async => null);
      t.view
        ..devicePixelRatio = 3
        ..physicalSize = size * 3
        ..padding = const FakeViewPadding(right: 84 * 3, bottom: 21 * 3);
      final windows = DuoWindows.instance..free = true;
      addTearDown(() {
        duoRailForTest = false;
        windows.free = false;
        DuoFrame.instance.reset();
      });
      gFFI.canvasModel.update(0, 0, size.width / 1040);
      await t.pumpWidget(MaterialApp(
          home: Material(
              child: duoWithRail(
                  DuoRail(
                      ffi: gFFI,
                      toggleKeyboard: () {},
                      showRustDeskToolbar: () {}),
                  DuoGestureRegion(
                      ffi: gFFI, child: const SizedBox.expand())))));
      await t.pump(const Duration(milliseconds: 600));
      final lights = find.byWidgetPredicate(
          (w) => w is DuoLightCircle && w.light == DuoLight.close);
      // No button of its own (the owner, 2026-12-27).
      expect(find.bySemanticsLabel('Toolbar'), findsNothing);
      await t.tap(find.byType(DuoWindowButton));
      await t.pump(); // they begin to grow
      await t.pump(const Duration(milliseconds: 600));
      expect(lights, findsOneWidget);
      expect(bar.active, isTrue);
      answer();
      await t.pump();
      Future<void> still(String when) async {
        await t.pump(const Duration(milliseconds: 600));
        await t.pump(const Duration(milliseconds: 600));
        expect(bar.active, isTrue, reason: when);
        expect(lights, findsOneWidget, reason: when);
      }

      Future<void> tap(String what) async {
        final r = t.getRect(find.byType(DuoToolbarZoomed));
        await t.tapAt(r.centerLeft + const Offset(150, 0));
        await still(what);
      }

      await tap('bold');
      t.view.viewInsets = FakeViewPadding(bottom: wide ? 220 * 3 : 330 * 3);
      await still('the keyboard comes up');
      await tap('italic');
      t.view.resetViewInsets();
      await still('it goes away');
      await tap('bold again');
      windows.free = false;
      gFFI.ffiModel.notifyListeners();
      await still('full now');
      // On its side the big toolbar can lie over the button: a swipe up then.
      if (wide) return end(t);
      // The button again puts both away, also once the window's own lights
      // have brought them up.
      Future<void> button() async {
        await t.tap(find.byType(DuoWindowButton));
        await t.pump(const Duration(milliseconds: 600));
        expect(bar.active, isFalse);
        expect(lights, findsNothing);
      }

      await button();
      windows
        ..fullLights = const Rect.fromLTWH(.02, .01, .06, .01)
        ..fullCan = const ['close', 'min', 'full'];
      addTearDown(() => windows
        ..fullLights = null
        ..fullCan = const []);
      duoFloatingLights(t.element(find.byType(DuoGestureRegion).first), gFFI,
          const Rect.fromLTWH(10, 8, 30, 8));
      await t.pump();
      await t.pump(const Duration(milliseconds: 600));
      await tap('from its own lights');
      await button();
      await end(t);
    });

  testWidgets('Windows: its buttons at the right end, a toolbar of three rows',
      (t) async {
    await start(t);
    DuoAppsLink.instance.windowsSample = true;
    duoRailForTest = true;
    DuoLibrary.instance.features = {'toolbar', 'context', 'move', 'minimize'};
    final windows = DuoWindows.instance
      ..free = false
      ..fullCan = const ['close', 'min', 'full'];
    addTearDown(() {
      duoRailForTest = false;
      windows.fullCan = const [];
      DuoAppsLink.instance.windowsSample = false;
      DuoFrame.instance.reset();
    });
    // As from File Explorer on the folded phone, without its window buttons.
    bar.handle({
      'type': 'toolbar-at',
      'n': 1,
      'at': [0, 0, 1, 280 / 1500],
      'read': true,
    });
    await t.pumpWidget(MaterialApp(
        debugShowCheckedModeBanner: false,
        home: Material(
            child: duoWithRail(
                DuoRail(
                    ffi: gFFI,
                    toggleKeyboard: () {},
                    showRustDeskToolbar: () {}),
                DuoGestureRegion(
                    ffi: gFFI,
                    child: ColoredBox(
                        color: const Color(0xFF8FA8C0),
                        child: const SizedBox.expand()))))));
    await t.pump(const Duration(milliseconds: 600));
    await t.tap(find.byType(DuoWindowButton));
    await t.pump();
    await t.pump(const Duration(milliseconds: 600));
    answer();
    await t.pump(const Duration(milliseconds: 600));
    await shot(t, 'windows-toolbar');
    Rect of(DuoLight l) => t.getRect(
        find.byWidgetPredicate((w) => w is DuoLightCircle && w.light == l));
    final zoomed = t.getRect(find.byType(DuoToolbarZoomed));
    expect(zoomed.height, closeTo(140 * 1.5, 40)); // half as big again
    expect(of(DuoLight.minimize).left < of(DuoLight.full).left, isTrue);
    expect(of(DuoLight.full).left < of(DuoLight.close).left, isTrue);
    expect(of(DuoLight.close).right, closeTo(zoomed.right, 16));
    expect(of(DuoLight.close).top >= zoomed.bottom, isTrue);
    sent.clear();
    await t.tap(find.byWidgetPredicate(
        (w) => w is DuoLightCircle && w.light == DuoLight.minimize));
    await t.pump(const Duration(milliseconds: 600));
    expect([for (final m in sent) m['cmd']], contains('minimize'));
    await end(t);
  });

  testWidgets('Real Touches: Windows gets the fingers in its own pixels',
      (t) async {
    await start(t);
    final was = gFFI.ffiModel.pi.platform;
    gFFI.ffiModel.pi.platform = kPeerPlatformWindows;
    DuoLibrary.instance.features = {'touch'};
    addTearDown(() {
      gFFI.ffiModel.pi.platform = was;
      DuoGestureSettings.realTouches = false;
    });
    Future<void> swipe() async {
      sent.clear();
      _mouse.clear();
      final g = await t.startGesture(const Offset(200, 500));
      await t.pump(const Duration(milliseconds: 20));
      for (var i = 0; i < 5; i++) {
        await g.moveBy(const Offset(0, -40),
            timeStamp: Duration(milliseconds: 20 + 10 * i));
        await t.pump(const Duration(milliseconds: 10));
      }
      await g.up(timeStamp: const Duration(milliseconds: 71));
      await t.pump(const Duration(milliseconds: 10));
    }

    await swipe(); // off at first
    expect([for (final m in sent) m['cmd']], isNot(contains('touch')));
    DuoGestureSettings.realTouches = true;
    await swipe();
    final all = [
      for (final m in sent)
        if (m['cmd'] == 'touch') m
    ];
    // The picture is half as big on the phone.
    expect((all.first['at'] as List).single.sublist(1), [400, 1000]);
    expect((all[all.length - 2]['at'] as List).single.sublist(1), [400, 600]);
    expect(all.last['at'], isEmpty);
    expect(all.last['t'], 71);
    expect(_mouse.join(), isNot(contains('trackpad')));
    // The next finger stops the glide, a tap is still the mouse's.
    sent.clear();
    await t.tapAt(const Offset(200, 500));
    await t.pump(const Duration(milliseconds: 50));
    expect(sent.first, {'cmd': 'touch', 'stop': true});
    expect(_mouse.join(), contains('down'));
    await end(t);
  });

  testWidgets("the rail's small warning about Wi-Fi leaves its button alone",
      (t) async {
    await start(t);
    duoRailForTest = true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            SystemChannels.platform_views, (_) async => null);
    final hd = duoRailHdForTest = DuoHd(
        send: (_, __, ___) {},
        shown: () => (display: 0, width: 932, height: 1356),
        setUpWifi: () {},
        sayInView: (_) {},
        session: ChangeNotifier())
      ..state = DuoHdState.on
      ..wifiLeaves = true;
    addTearDown(() {
      duoRailForTest = false;
      duoRailHdForTest = null;
    });
    final shot = GlobalKey();
    for (final (size, up) in const [
      (Size(466, 678), false),
      (Size(466, 678), true),
      (Size(669, 951), false),
    ]) {
      t.view
        ..devicePixelRatio = 3
        ..physicalSize = size * 3
        ..padding = const FakeViewPadding(right: 84 * 3, bottom: 21 * 3)
        ..viewInsets = FakeViewPadding(bottom: up ? 304 * 3 : 0);
      await t.pumpWidget(MaterialApp(
          home: RepaintBoundary(
              key: shot,
              child: Material(
                  child: duoWithRail(
                      DuoRail(
                          ffi: gFFI,
                          toggleKeyboard: () {},
                          showRustDeskToolbar: () {}),
                      DuoGestureRegion(
                          ffi: gFFI, child: const SizedBox.expand()))))));
      await t.pump(const Duration(milliseconds: 600));
      final icon = find.byIcon(Icons.priority_high);
      expect(icon, findsOneWidget);
      final to = Platform.environment['DUO_SHOTS'];
      if (to != null) {
        await t.runAsync(() async {
          final image = await (shot.currentContext!.findRenderObject()
                  as RenderRepaintBoundary)
              .toImage(pixelRatio: 2);
          final png = await image.toByteData(format: ui.ImageByteFormat.png);
          File('$to/wifi-${size.width.round()}-$up.png')
              .writeAsBytesSync(png!.buffer.asUint8List());
        });
      }
      await t.tap(icon);
      expect(hd.wifiTip, isTrue);
      hd.forgetTip();
      expect(bar.active, isFalse);
    }
    // The button under it still is one.
    await t.tap(find.byType(DuoWindowButton));
    await t.pump();
    expect(hd.wifiTip, isFalse);
    expect(bar.active, isTrue);
    answer();
    await t.pump(const Duration(milliseconds: 600));
    t.view.resetViewInsets();
    await end(t);
  });

  testWidgets('the three-line button in the rail does what a swipe down does',
      (t) async {
    await start(t);
    duoRailForTest = true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            SystemChannels.platform_views, (_) async => null);
    t.view
      ..devicePixelRatio = 3
      ..physicalSize = const Size(466, 678) * 3
      ..padding = const FakeViewPadding(right: 84 * 3, bottom: 21 * 3);
    final icons = DuoIconBar.instance;
    addTearDown(() {
      duoRailForTest = false;
      icons.reset();
    });
    DuoLibrary.instance.features = {'toolbar', 'context', 'menus', 'extras'};
    await t.pumpWidget(MaterialApp(
        home: Material(
            child: duoWithRail(
                DuoRail(
                    ffi: gFFI,
                    toggleKeyboard: () {},
                    showRustDeskToolbar: () {}),
                DuoGestureRegion(ffi: gFFI, child: const SizedBox.expand())))));
    await t.pump(const Duration(milliseconds: 600));
    final button =
        find.byWidgetPredicate((w) => w is DuoRailButton && w.label == 'Menus');
    expect(button, findsOneWidget);
    // The first one, the window button is down by the dock's.
    expect(t.getRect(button).bottom,
        lessThan(t.getRect(find.byType(DuoWindowButton)).top));
    await t.tap(button);
    await t.pump();
    await t.pump(const Duration(milliseconds: 600));
    expect(icons.isOpen, isTrue);
    expect(icons.position.value, 1);
    expect(bar.active, isFalse);
    icons.hide();
    await t.pump();
    await t.pump(const Duration(milliseconds: 600));
    // Held: DuoDesk's own settings (the owner, 2026-12-27).
    expect(t.widget<DuoRailButton>(button).onHold, isNotNull);
    // A computer that can't do it: the list beside the button, as before.
    DuoLibrary.instance.features = {'menus'};
    gFFI.ffiModel.notifyListeners();
    await t.pump();
    expect(button, findsOneWidget);
    icons.reset();
    await t.pump(const Duration(seconds: 10)); // no answers here
    await end(t);
  });

  testWidgets('TextEdit: a tap on its toolbar is not one on the lights above',
      (t) async {
    await start(t);
    final w = DuoWindows.instance..free = true;
    final f = DuoFrame.instance
      ..at = const Rect.fromLTWH(0, 0, 1, 1)
      ..lights = const Rect.fromLTWH(20 / 1040, 40 / 1500, 54 / 1040, 14 / 1500)
      ..can = const ['close'];
    addTearDown(() {
      w.free = false;
      f.reset();
    });
    expect(f.lightsAt(const Offset(24, 24), gFFI), isNotNull);
    expect(f.lightsAt(const Offset(24, 31), gFFI), isNotNull);
    expect(f.lightsAt(const Offset(24, 36), gFFI), isNull);
    await end(t);
  });

  testWidgets('a full window: only its lights bring it up, not its toolbar',
      (t) async {
    await start(t);
    final w = DuoWindows.instance
      ..free = false
      ..fullLights =
          const Rect.fromLTWH(16 / 1040, 16 / 1500, 108 / 1040, 28 / 1500)
      ..fullCan = const ['close', 'min', 'full'];
    addTearDown(() {
      w
        ..fullLights = null
        ..fullCan = const [];
    });
    // On the phone: the toolbar 52 high at the top, the lights at 8 to 62.
    bar.handle(at(1, 0, 104));
    final lights = find.byWidgetPredicate(
        (w) => w is DuoLightCircle && w.light == DuoLight.close);

    /// iOS and Flutter: a tap along the top edge, and a second one that is made
    /// up in the corner ([duoStatusTap]).
    Future<void> tapWithScrollToTop(Offset p) async {
      await t.tapAt(p);
      await t.tapAt(Offset.zero);
      await t.pump(const Duration(milliseconds: 500));
    }

    for (final x in [90.0, 200.0, 350.0, 510.0])
      for (final y in [4.0, 26.0, 48.0]) {
        _mouse.clear();
        await tapWithScrollToTop(Offset(x, y));
        expect(bar.active, isFalse, reason: '$x, $y');
        expect(lights, findsNothing, reason: '$x, $y');
        // One click, where the finger was.
        expect('"down"'.allMatches(_mouse.join()).length, 1,
            reason: '$x, $y: $_mouse');
      }
    _mouse.clear();
    await t.tapAt(const Offset(20, 15));
    await t.pump(); // it begins to grow
    await t.pump(const Duration(milliseconds: 500));
    expect(bar.active, isTrue);
    expect(lights, findsOneWidget);
    expect(_mouse.join(), isNot(contains('down')));
    // And it stays: the made-up tap is not one beside it, nor one in it.
    await tapWithScrollToTop(const Offset(300, 40));
    await tapWithScrollToTop(const Offset(350, 40));
    expect(bar.active, isTrue);
    expect(lights, findsOneWidget);
    expect('"down"'.allMatches(_mouse.join()).length, 2);
    await end(t);
  });

  testWidgets('a tap on the real one goes to the Mac; off: the helper stops',
      (t) async {
    await start(t);
    await bar.setOn(false);
    expect(sent.single, {'cmd': 'toolbar', 'watch': false});
    await t.tapAt(const Offset(300, 48));
    await t.pump(const Duration(milliseconds: 100));
    expect(bar.active, isFalse);
    expect(_mouse.join(), contains('down'));
    await end(t);
  });
}
