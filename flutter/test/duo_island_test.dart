// A regular iPhone: the session keeps clear of the Dynamic Island, and the Duo
// keeps its whole screen. DUO_SHOTS=<existing folder> also
// draws pictures of the whole session at several sizes.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/duo/duo_desktop.dart';
import 'package:flutter_hbb/duo/duo_editor.dart';
import 'package:flutter_hbb/duo/duo_frame.dart';
import 'package:flutter_hbb/duo/duo_gestures.dart';
import 'package:flutter_hbb/duo/duo_icon_bar.dart';
import 'package:flutter_hbb/duo/duo_island.dart';
import 'package:flutter_hbb/duo/duo_keypad.dart';
import 'package:flutter_hbb/duo/duo_laptop.dart';
import 'package:flutter_hbb/duo/duo_library.dart';
import 'package:flutter_hbb/duo/duo_lights.dart';
import 'package:flutter_hbb/duo/duo_preview.dart';
import 'package:flutter_hbb/duo/duo_rail.dart';
import 'package:flutter_hbb/duo/duo_remote.dart';
import 'package:flutter_hbb/duo/duo_remote_link.dart';
import 'package:flutter_hbb/duo/duo_scroll_button.dart';
import 'package:flutter_hbb/duo/duo_split.dart';
import 'package:flutter_hbb/duo/duo_status.dart';
import 'package:flutter_hbb/duo/duo_touches.dart';
import 'package:flutter_hbb/duo/duo_window.dart';
import 'package:flutter_hbb/generated_bridge.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

class _Binding extends AutomatedTestWidgetsFlutterBinding
    with DuoIslandBinding {}

class _NoRust implements RustdeskImpl {
  @override
  dynamic noSuchMethod(Invocation i) {
    final name = '${i.memberName}';
    if (name.contains('translate')) return '${i.namedArguments[#name]}';
    if (name.contains('"is')) return false;
    if (name.contains('Set') || name.contains('SendMouse')) {
      return Future<void>.value();
    }
    if (name.contains('GetSync') || name.contains('GetInputSource')) return '';
    if (name.contains('sessionGetToggle')) {
      return name.contains('Sync') ? false : Future.value(false);
    }
    if (RegExp('EdgeThickness|TrackpadSpeed|sessionGetFlutterOptionInt')
        .hasMatch(name)) {
      return Future<int?>.value(100);
    }
    if (name.contains('ScrollStyle'))
      return Future<String?>.value('scrollauto');
    if (name.contains('sessionGet')) return Future<String?>.value('');
    if ('${i.namedArguments[#key]}'.contains('awake')) return 'N'; // a plugin
    return name.contains('Sync') || name.contains('et') ? '' : null;
  }
}

/// Upright: size, then iOS's safe area upright (top, right, bottom) and on its
/// side (left, right, bottom).
const phones = {
  'iPhone 14 Pro Max': (Size(430, 932), (59.0, 0.0, 34.0), (59.0, 59.0, 21.0)),
  'iPhone 17': (Size(402, 874), (62.0, 0.0, 34.0), (62.0, 62.0, 21.0)),
  'iPhone 12 Pro Max': (Size(428, 926), (47.0, 0.0, 34.0), (47.0, 47.0, 21.0)),
  'iPhone 13 mini': (Size(375, 812), (50.0, 0.0, 34.0), (50.0, 50.0, 21.0)),
  'iPhone SE': (Size(375, 667), (20.0, 0.0, 0.0), (0.0, 0.0, 0.0)),
};

/// the owner's two, and the smallest there is.
const iPads = {
  'iPad Pro 11': (Size(834, 1194), (24.0, 0.0, 20.0), (0.0, 0.0, 20.0)),
  'iPad Pro 12.9': (Size(1024, 1366), (24.0, 0.0, 20.0), (0.0, 0.0, 20.0)),
  'iPad mini': (Size(744, 1133), (24.0, 0.0, 20.0), (0.0, 0.0, 20.0)),
};
const closedDuo = (Size(466, 678), (0.0, 84.0, 34.0), (0.0, 84.0, 21.0));

void hold(WidgetTester t,
    (Size, (double, double, double), (double, double, double)) p,
    {bool wide = false}) {
  final (size, up, side) = p;
  t.view.devicePixelRatio = 3;
  t.view.physicalSize = (wide ? size.flipped : size) * 3;
  t.view.viewPadding = t.view.padding = wide
      ? FakeViewPadding(
          left: side.$1 * 3, right: side.$2 * 3, bottom: side.$3 * 3)
      : FakeViewPadding(top: up.$1 * 3, right: up.$2 * 3, bottom: up.$3 * 3);
}

final _shots = Platform.environment['DUO_SHOTS'];

Future<void> _fonts() async {
  final dir =
      '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts';
  for (final (family, file) in [
    ('Roboto', 'Roboto-Regular.ttf'),
    ('MaterialIcons', 'MaterialIcons-Regular.otf'),
    ('CupertinoSystemText', 'Roboto-Regular.ttf'),
    ('CupertinoSystemDisplay', 'Roboto-Regular.ttf'),
  ]) {
    final bytes = File('$dir/$file').readAsBytesSync();
    await (FontLoader(family)
          ..addFont(Future.value(ByteData.sublistView(bytes))))
        .load();
  }
}

/// The glass itself, with what is beside the session.
Future<void> _picture(WidgetTester t, String path) => t.runAsync(() async {
      final view = t.binding.renderViews.first;
      final layer = view.debugLayer! as OffsetLayer;
      final image = await layer.toImage(Offset.zero & t.view.physicalSize,
          pixelRatio: 1 / 1.5);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      File(path).writeAsBytesSync(png!.buffer.asUint8List());
    });

void main() {
  _Binding();
  setUpAll(() async {
    platformFFI.setBindingForTesting(_NoRust());
    isTest = true;
    await initGlobalFFI();
    if (_shots != null) await _fonts();
    // The glass is iOS's.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            SystemChannels.platform_views, (_) async => null);
  });
  setUp(() => duoRailForTest = true);
  tearDown(() => duoRailForTest = false);

  Future<void> session(WidgetTester t, bool on) async {
    duoIslandSession(on);
    await t.pump();
    await t.pump();
  }

  test('which phones', () {
    for (final p in phones.values) {
      expect(duoRegularPhone(p.$1), true);
      expect(duoRegularPhone(p.$1.flipped), true);
      // Also what is left of it.
      final room = duoIslandRoom(
          p.$1.flipped, EdgeInsets.symmetric(horizontal: p.$3.$1));
      expect(duoRegularPhone(room.deflateSize(p.$1.flipped)), true);
    }
    for (final s in const [
      Size(466, 678), // the Duo closed, and open
      Size(669, 951),
      Size(744, 1133), // the smallest iPad
    ]) {
      expect(duoRegularPhone(s), false);
      expect(duoRegularPhone(s.flipped), false);
      expect(duoIslandRoom(s, const EdgeInsets.all(62)), EdgeInsets.zero);
    }
  });

  testWidgets('the session gets what is beside the island', (t) async {
    addTearDown(t.view.reset);
    final key = GlobalKey();
    late MediaQueryData mq;
    var made = 0;
    final taps = <Offset>[];
    await t.pumpWidget(_Kept(
        made: () => made++,
        child: Builder(builder: (c) {
          mq = MediaQuery.of(c);
          return Listener(
              key: key,
              behavior: HitTestBehavior.opaque,
              onPointerDown: (e) => taps.add(e.position),
              child: const SizedBox.expand());
        })));
    void check(Size size, EdgeInsets room) {
      final box = key.currentContext!.findRenderObject() as RenderBox;
      expect(box.size, size);
      expect(mq.size, size);
      expect(duoScreen(t.view).size, size);
      expect(mq.padding.top, 0);
      expect(duoIslandNow, room);
      // To the widgets it begins at 0, on the glass it doesn't.
      expect(box.localToGlobal(Offset.zero), Offset.zero);
      final glass = t.binding.renderViews.first.configuration.toMatrix();
      expect(MatrixUtils.transformPoint(glass, Offset.zero),
          within(distance: 0.01, from: room.topLeft * 3));
    }

    for (final MapEntry(key: name, value: p) in phones.entries) {
      hold(t, p);
      await session(t, true);
      final s = p.$1;
      check(Size(s.width, s.height - p.$2.$1), EdgeInsets.only(top: p.$2.$1));
      hold(t, p, wide: true);
      await t.pump();
      final x = p.$3.$1;
      check(
          Size(s.height - 2 * x, s.width), EdgeInsets.symmetric(horizontal: x));
      expect(mq.padding.left, 0, reason: name);
      expect(mq.padding.bottom, p.$3.$3);
      // Out of the session everything is as before.
      await session(t, false);
      expect(mq.size, s.flipped);
      expect(mq.padding.left, x);
    }
    for (final wide in [false, true]) {
      hold(t, closedDuo, wide: wide);
      await session(t, true);
      final s = wide ? closedDuo.$1.flipped : closedDuo.$1;
      check(s, EdgeInsets.zero);
      expect(mq.padding.right, 84);
      await session(t, false);
    }
    expect(made, 1, reason: 'the app started over');
  });

  testWidgets('iOS\'s clock is hidden over a session, ours is there',
      (t) async {
    addTearDown(t.view.reset);
    final m = t.binding.defaultBinaryMessenger;
    dynamic shown;
    var asked = 0;
    m.setMockMethodCallHandler(SystemChannels.platform, (c) async {
      if (c.method == 'SystemChrome.setEnabledSystemUIOverlays') {
        shown = c.arguments;
      }
      return null;
    });
    const edge = MethodChannel('duo/edge');
    m.setMockMethodCallHandler(edge, (c) async {
      if (c.method != 'battery') return null;
      asked++;
      return <int>[82, 0];
    });
    addTearDown(() {
      m.setMockMethodCallHandler(SystemChannels.platform, null);
      m.setMockMethodCallHandler(edge, null);
    });
    await t.pumpWidget(const SizedBox.expand());
    for (final MapEntry(key: name, value: p) in phones.entries) {
      hold(t, p);
      await session(t, true);
      duoApplyStatusIcon(otherwise: false);
      await t.pump();
      expect(shown, isEmpty, reason: name);
      if (_shots != null) {
        await _picture(t, '$_shots/clock ${name.replaceAll(' ', '-')}.png');
      }
      await session(t, false);
    }
    final was = asked;
    expect(was, greaterThan(0));
    await session(t, true);
    await t.pump(const Duration(seconds: 61));
    expect(asked, greaterThan(was + 1));
    final woke = asked;
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pump();
    expect(asked, woke + 1, reason: 'back in the app: at once');
    final then = asked;
    await session(t, false);
    await t.pump(const Duration(minutes: 5));
    expect(asked, then, reason: 'no timer without a session');
  });

  testWidgets('fingers', (t) async {
    addTearDown(t.view.reset);
    hold(t, phones['iPhone 14 Pro Max']!);
    final seen = <String>[];
    String at(PointerEvent e) =>
        '${e.localPosition.dx.round()},${e.localPosition.dy.round()}';
    await t.pumpWidget(Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (e) => seen.add('down ${at(e)}'),
        onPointerMove: (e) => seen.add('move ${at(e)}'),
        onPointerUp: (e) => seen.add('up ${at(e)}'),
        child: const SizedBox.expand()));
    await session(t, true);
    // Given to the binding as iOS does, in places on the glass.
    void send(PointerEvent e) => t.binding.handlePointerEvent(e);
    send(const PointerDownEvent(pointer: 1, position: Offset(100, 200)));
    send(const PointerUpEvent(pointer: 1, position: Offset(100, 200)));
    expect(seen, ['down 100,141', 'up 100,141']);
    seen.clear();
    // A tap on the clock is for nobody.
    send(const PointerDownEvent(pointer: 2, position: Offset(100, 30)));
    send(const PointerMoveEvent(pointer: 2, position: Offset(100, 40)));
    send(const PointerUpEvent(pointer: 2, position: Offset(100, 40)));
    expect(seen, isEmpty);
    // Down from the island: from the session's top edge.
    send(const PointerDownEvent(pointer: 3, position: Offset(215, 30)));
    send(const PointerMoveEvent(pointer: 3, position: Offset(215, 50)));
    send(const PointerMoveEvent(pointer: 3, position: Offset(215, 79)));
    send(const PointerMoveEvent(pointer: 3, position: Offset(215, 159)));
    send(const PointerUpEvent(pointer: 3, position: Offset(215, 159)));
    expect(seen, [
      'down 215,0',
      'move 215,20',
      'move 215,49',
      'move 215,129',
      'up 215,129'
    ]);
    seen.clear();
    // A short one that ends beside the notch, and a slanted one.
    send(const PointerDownEvent(pointer: 4, position: Offset(100, 4)));
    send(const PointerMoveEvent(pointer: 4, position: Offset(104, 24)));
    send(const PointerUpEvent(pointer: 4, position: Offset(106, 46)));
    expect(seen, ['down 100,0', 'move 104,20', 'up 106,42']);
    seen.clear();
    // Along the strip, or up: for nobody.
    send(const PointerDownEvent(pointer: 5, position: Offset(100, 30)));
    send(const PointerMoveEvent(pointer: 5, position: Offset(180, 32)));
    send(const PointerMoveEvent(pointer: 5, position: Offset(180, 2)));
    send(const PointerUpEvent(pointer: 5, position: Offset(180, 2)));
    expect(seen, isEmpty);
    // On its side, in from the black end.
    hold(t, phones['iPhone 12 Pro Max']!, wide: true);
    await t.pump();
    await t.pump();
    send(const PointerDownEvent(pointer: 6, position: Offset(20, 100)));
    send(const PointerMoveEvent(pointer: 6, position: Offset(40, 100)));
    send(const PointerUpEvent(pointer: 6, position: Offset(90, 100)));
    expect(seen, ['down 0,100', 'move 20,100', 'up 70,100']);
    await session(t, false);
  });

  testWidgets('the camera is not in the way of the toolbar', (t) async {
    addTearDown(t.view.reset);
    hold(t, phones['iPhone 14 Pro Max']!);
    expect(duoCameras(const Size(430, 873)), isEmpty);
    hold(t, closedDuo);
    expect(duoCameras(closedDuo.$1), hasLength(1));
  });

  testWidgets('the computer knows a snapped app from an unfolded Duo',
      (t) async {
    addTearDown(t.view.reset);
    final lib = DuoLibrary.instance, move = DuoMove.instance;
    final sent = <Map<String, dynamic>>[];
    lib.features = {'unfolded'};
    lib.send = sent.add;
    Map<String, dynamic> told() {
      duoTellPosture();
      return sent.last;
    }

    hold(t, phones['iPhone 12 Pro Max']!);
    expect(told(), {'cmd': 'posture', 'open': false});
    move.snapped.value = true;
    expect(told(), {'cmd': 'posture', 'open': true, 'snap': true});
    t.view.physicalSize = const Size(669, 951) * 3;
    expect(told(), {'cmd': 'posture', 'open': true});
    lib.reset();
    expect(move.snapped.value, false);
  });

  testWidgets('a swipe down from the strip at the top, all along it',
      (t) async {
    addTearDown(t.view.reset);
    hold(t, phones['iPhone 17']!);
    duoPreviewOptions = {'offline', 'full', 'picture'};
    setDuoFullScreen(true, gFFI);
    await t.pumpWidget(MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: gFFI.ffiModel),
          ChangeNotifierProvider.value(value: gFFI.imageModel),
          ChangeNotifierProvider.value(value: gFFI.cursorModel),
          ChangeNotifierProvider.value(value: gFFI.canvasModel),
        ],
        child: MaterialApp(
            theme: ThemeData(platform: TargetPlatform.iOS),
            home: duoPreviewHome())));
    for (var i = 0; i < 6; i++) {
      await t.pump(const Duration(milliseconds: 400));
    }
    final bar = DuoIconBar.instance;
    void send(PointerEvent e) => t.binding.handlePointerEvent(e);
    var id = 50;
    // The last two are above the button column.
    for (final x in [30.0, 100.0, 300.0, 370.0, 395.0]) {
      id++;
      var ms = id * 1000;
      Duration at() => Duration(milliseconds: ms += 12);
      send(PointerDownEvent(
          pointer: id, position: Offset(x, 30), timeStamp: at()));
      for (var y = 38.0; y < 280; y += 16) {
        send(PointerMoveEvent(
            pointer: id, position: Offset(x, y), timeStamp: at()));
      }
      send(PointerUpEvent(
          pointer: id, position: Offset(x, 280), timeStamp: at()));
      await t.pump();
      expect(bar.isOpen, true, reason: 'from $x');
      bar.hide();
      await t.pump(const Duration(milliseconds: 400));
    }
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 8));
  });

  testWidgets(
      'an iPad: a swipe down from the very top, where iOS\'s bar would be',
      (t) async {
    addTearDown(t.view.reset);
    hold(t, iPads['iPad Pro 11']!);
    duoPreviewOptions = {'offline', 'full', 'picture'};
    setDuoFullScreen(true, gFFI);
    await t.pumpWidget(MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: gFFI.ffiModel),
          ChangeNotifierProvider.value(value: gFFI.imageModel),
          ChangeNotifierProvider.value(value: gFFI.cursorModel),
          ChangeNotifierProvider.value(value: gFFI.canvasModel),
        ],
        child: MaterialApp(
            theme: ThemeData(platform: TargetPlatform.iOS),
            home: duoPreviewHome())));
    for (var i = 0; i < 6; i++) {
      await t.pump(const Duration(milliseconds: 400));
    }
    final bar = DuoIconBar.instance;
    void send(PointerEvent e) => t.binding.handlePointerEvent(e);
    var id = 50;
    for (final x in [30.0, 417.0, 815.0]) {
      id++;
      var ms = id * 1000;
      Duration at() => Duration(milliseconds: ms += 12);
      send(PointerDownEvent(
          pointer: id, position: Offset(x, 2), timeStamp: at()));
      for (var y = 10.0; y < 280; y += 16) {
        send(PointerMoveEvent(
            pointer: id, position: Offset(x, y), timeStamp: at()));
      }
      send(PointerUpEvent(
          pointer: id, position: Offset(x, 280), timeStamp: at()));
      await t.pump();
      expect(bar.isOpen, true, reason: 'from $x');
      bar.hide();
      await t.pump(const Duration(milliseconds: 400));
    }
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 8));
  });

  testWidgets('no side rail, and a button that snaps', (t) async {
    addTearDown(t.view.reset);
    final p = phones['iPhone 12 Pro Max']!;
    hold(t, p);
    setDuoFullScreen(false, gFFI);
    expect(duoFullScreen, true);
    duoPreviewOptions = {'offline', 'full', 'split', 'picture'};
    await t.pumpWidget(MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: gFFI.ffiModel),
          ChangeNotifierProvider.value(value: gFFI.imageModel),
          ChangeNotifierProvider.value(value: gFFI.cursorModel),
          ChangeNotifierProvider.value(value: gFFI.canvasModel),
        ],
        child: MaterialApp(
            theme: ThemeData(platform: TargetPlatform.iOS),
            home: duoPreviewHome())));
    for (var i = 0; i < 6; i++) {
      await t.pump(const Duration(milliseconds: 400));
    }
    // On the glass it is below the notch.
    Future<void> press(String label) => t.tapAt(
        t.getCenter(find.bySemanticsLabel(label)) + duoIslandNow.topLeft);
    final move = DuoMove.instance;
    final sent = <Map<String, dynamic>>[];
    final lib = DuoLibrary.instance, answer = lib.send!;
    lib.send = (m) {
      sent.add(m);
      answer(m);
    };
    await press('Snap');
    await t.pump(const Duration(milliseconds: 400));
    expect(sent.first, {'cmd': 'move', 'snap': true});
    expect(move.snapped.value, true);
    expect(move.moving, true);
    expect(DuoFrame.instance.dock, DuoSide.top);
    expect(DuoFrame.instance.blurs, false);
    await t.pump(const Duration(milliseconds: 400));
    // The others in the lower half.
    expect(move.beside.value?.rest.top, 0.5);
    expect(
        t.getRect(find.byType(DuoBesidePanel)).top, greaterThan(879 / 2 - 20));
    if (_shots != null) await _picture(t, '$_shots/snap.png');
    move.put(move.beside.value!.all.first);
    await t.pump(const Duration(milliseconds: 400));
    expect(DuoFrame.instance.pair, true);
    move.done();
    await t.pump(const Duration(milliseconds: 400));
    expect(move.snapped.value, true);
    if (_shots != null) await _picture(t, '$_shots/snapped.png');
    // The button is the way back now, and so is another app.
    await press('Full screen again');
    await t.pump(const Duration(milliseconds: 400));
    expect(move.snapped.value, false);
    expect(find.bySemanticsLabel('Snap'), findsOneWidget);
    // Never on the folded Duo; unfolded it is there, either way up (the owner).
    sent.clear();
    for (final size in const [
      Size(466, 678),
      Size(678, 466),
      Size(669, 951),
      Size(951, 669),
    ]) {
      t.view.viewPadding = t.view.padding = FakeViewPadding.zero;
      t.view.physicalSize = size * 3;
      await t.pump(const Duration(milliseconds: 400));
      expect(lib.features, contains('snap-front'));
      if (size.shortestSide > 600) {
        expect(move.hasButton, true);
        final snap = t.getRect(find.bySemanticsLabel('Snap'));
        expect(snap.top,
            greaterThan(t.getRect(find.bySemanticsLabel('Menus')).top));
        continue;
      }
      expect(move.hasButton, false);
      expect(find.bySemanticsLabel('Snap'), findsNothing);
      move.snapButton(t.state(find.byType(Overlay).first), gFFI);
      expect(move.snapped.value, false);
      expect(move.moving, false);
    }
    expect(sent.where((m) => m['snap'] == true), isEmpty);
    void front(double left, double wide, String? side, bool pair) =>
        DuoFrame.instance.handle({
          'type': 'front-frame',
          'n': 1,
          'at': [left, 0.0, wide, 1.0],
          'clear': [],
          'can': ['close', 'min', 'full', 'resize'],
          'dock': side,
          'pair': pair,
        });
    front(0.2, 0.5, null, false);
    // One of several windows there: nothing to come back from.
    move.snapButton(t.state(find.byType(Overlay).first), gFFI);
    expect((move.moving, move.snapped.value), (true, false));
    expect(sent.last, {'cmd': 'move', 'snap': true});
    move.done();
    await t.pump(const Duration(milliseconds: 400));
    // One that is alone at the right stays there: the others come up in the free
    // half (the owner, build 128).
    front(0.5, 0.5, 'right', false);
    sent.clear();
    move.snapButton(t.state(find.byType(Overlay).first), gFFI);
    await t.pump(const Duration(milliseconds: 400));
    expect(sent.first, {'cmd': 'move', 'begin': true});
    expect(sent.where((m) => m['snap'] == true), isEmpty);
    expect(DuoFrame.instance.at!.left, 0.5);
    expect(move.beside.value?.rest, const Rect.fromLTWH(0, 0, 0.5, 1));
    move.done();
    await t.pump(const Duration(milliseconds: 400));
    // Both halves taken: nothing to choose, and nothing moves.
    front(0.5, 0.5, 'right', true);
    sent.clear();
    move.snapButton(t.state(find.byType(Overlay).first), gFFI);
    await t.pump(const Duration(milliseconds: 400));
    expect(sent.where((m) => m['snap'] == true), isEmpty);
    expect(move.beside.value, null);
    move.done();
    await t.pump(const Duration(milliseconds: 400));
    hold(t, closedDuo);
    await t.pump(const Duration(milliseconds: 400));
    setDuoFullScreen(false, gFFI);
    expect(duoFullScreen, false);
    lib.reset();
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 8));
  });

  testWidgets(
      'the scroll button: for the microphone on the Duo, above the pointer',
      (t) async {
    addTearDown(t.view.reset);
    addTearDown(DuoDesktop.reset);
    addTearDown(() => setDuoScrollOnDuo(false));
    hold(t, closedDuo);
    duoPreviewOptions = {'offline', 'full', 'picture'};
    if (gFFI.ffiModel.touchMode) gFFI.ffiModel.toggleTouchMode();
    await t.pumpWidget(MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: gFFI.ffiModel),
          ChangeNotifierProvider.value(value: gFFI.imageModel),
          ChangeNotifierProvider.value(value: gFFI.cursorModel),
          ChangeNotifierProvider.value(value: gFFI.canvasModel),
        ],
        child: MaterialApp(
            theme: ThemeData(platform: TargetPlatform.iOS),
            home: duoPreviewHome())));
    Future<void> settle() async {
      duoViewChanged.value++;
      for (var i = 0; i < 4; i++) {
        await t.pump(const Duration(milliseconds: 400));
      }
    }

    final mic = find.bySemanticsLabel('Microphone');
    final scroll = find.byType(DuoScrollButton);
    await settle();
    expect(scroll, findsNothing);
    final place = t.getCenter(mic);
    await setDuoScrollOnDuo(true);
    await settle();
    expect(mic, findsNothing);
    expect(t.getCenter(scroll), place);
    gFFI.ffiModel.toggleTouchMode();
    await settle();
    expect(scroll, findsNothing);
    expect(t.getCenter(mic), place);
    // A regular iPhone: only with the desktop, and the microphone stays.
    await setDuoScrollOnDuo(false);
    hold(t, phones['iPhone 12 Pro Max']!);
    gFFI.ffiModel.toggleTouchMode();
    await settle();
    expect(scroll, findsNothing);
    DuoDesktop.set(true);
    await settle();
    expect(mic, findsOneWidget);
    final pointer = find.bySemanticsLabel('Mouse mode');
    expect(t.getCenter(pointer).dy - t.getCenter(scroll).dy,
        within(distance: 1, from: 48.0));
    gFFI.ffiModel.toggleTouchMode();
    await settle();
    expect(scroll, findsNothing);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 8));
  });

  for (final name in phones.keys) {
    testWidgets('$name on its side: keys go beside', (t) async {
      addTearDown(t.view.reset);
      hold(t, phones[name]!, wide: true);
      Future<void> show(Widget page) async {
        await t.pumpWidget(MaterialApp(home: page));
        await t.pump(const Duration(milliseconds: 600));
      }

      for (final p in [DuoRemotePanel.arrows, DuoRemotePanel.numbers]) {
        await show(
            DuoRemotePage(link: DuoRemoteLink('', directPort: 0), panel: p));
        final pad = t.getRect(find.byType(DuoGestureRegion).first);
        final keys = t.getRect(find.byType(DuoKeypadKeys));
        expect(pad.height, greaterThan(200));
        expect(pad.right, lessThanOrEqualTo(keys.left));
        await t.pumpWidget(const SizedBox());
        await t.pump(const Duration(seconds: 1));
      }
      await show(const DuoEditor(field: {
        'id': 1,
        'app': 'Test',
        'text': 'Example text',
        'sel': [12, 12],
        'runs': [
          {'n': 12, 'f': 'Helvetica', 'z': 14}
        ],
      }));
      await t.tap(find.text('Aa'));
      await t.pump(const Duration(milliseconds: 600));
      final close = find.bySemanticsLabel('Back to the keyboard');
      expect(close, findsOneWidget);
      // Undo and Back lay over it.
      await t.tapAt(t.getCenter(close));
      await t.pump(const Duration(milliseconds: 600));
      expect(close, findsNothing);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 1));
    });
  }

  if (_shots == null) return;
  for (final MapEntry(key: name, value: p)
      in {...phones, 'Duo closed': closedDuo, ...iPads}.entries) {
    for (final wide in [false, true]) {
      for (final (what, options) in const [
        ('full', 'full dock picture'),
        ('side', 'side picture'),
        ('side-dock', 'side dock home'),
        ('keyboard', 'side keyboard'),
        ('full-keyboard', 'full keyboard'),
        ('numbers', 'side pad-numbers'),
        ('cards', 'side cards'),
        ('settings', 'full settings'),
        ('settings-desktop', 'full settings desktop'),
        ('scroll', 'full scroll desktop picture'),
        ('scroll-side', 'side scroll picture'),
        ('scroll-keyboard', 'full scroll desktop keyboard'),
        ('pull', 'full pull'),
        ('touches', 'full picture touches'),
        ('split', 'full split picture'),
        ('laptop', 'full laptop picture'),
        ('library', 'full library'),
      ]) {
        testWidgets('$name $what ${wide ? 'wide' : ''}', (t) async {
          addTearDown(t.view.reset);
          addTearDown(() => setDuoLaptop(false)); // or the next one has it too
          hold(t, p, wide: wide);
          duoPreviewOptions = {'offline', ...options.split(' ')};
          setDuoFullScreen(options.contains('full'), gFFI);
          await t.pumpWidget(MultiProvider(
              providers: [
                ChangeNotifierProvider.value(value: gFFI.ffiModel),
                ChangeNotifierProvider.value(value: gFFI.imageModel),
                ChangeNotifierProvider.value(value: gFFI.cursorModel),
                ChangeNotifierProvider.value(value: gFFI.canvasModel),
              ],
              child: MaterialApp(
                  debugShowCheckedModeBanner: false,
                  theme: ThemeData(platform: TargetPlatform.iOS),
                  home: duoPreviewHome())));
          await t.pump();
          await t.pump(const Duration(milliseconds: 500));
          await t.pump(const Duration(milliseconds: 500));
          if (what.contains('keyboard')) {
            t.view.viewInsets =
                FakeViewPadding(bottom: wide ? 600 : (p.$1.height * 0.36) * 3);
          }
          await t.pump(const Duration(seconds: 1));
          if (what == 'pull') {
            void send(PointerEvent e) => t.binding.handlePointerEvent(e);
            final x = t.view.physicalSize.width / 6;
            send(PointerDownEvent(pointer: 9, position: Offset(x, 2)));
            for (var y = 10.0; y < 330; y += 20) {
              send(PointerMoveEvent(pointer: 9, position: Offset(x, y)));
            }
            send(PointerUpEvent(pointer: 9, position: Offset(x, 330)));
          }
          if (options.contains('touches')) {
            await DuoTouches.instance.setOn(true);
            addTearDown(() => DuoTouches.instance.setOn(false));
            await t.pump();
            final s = t.view.physicalSize / 3;
            for (final (i, at) in const [(0.3, 0.6), (0.5, 0.5)].indexed) {
              t.binding.handlePointerEvent(PointerDownEvent(
                  pointer: 20 + i,
                  position: Offset(s.width * at.$1, s.height * at.$2)));
            }
          }
          if (options.contains('scroll')) {
            setDuoScrollOnDuo(true);
            duoViewChanged.value++;
            addTearDown(() => setDuoScrollOnDuo(false));
            if (gFFI.ffiModel.touchMode) gFFI.ffiModel.toggleTouchMode();
          }
          if (options.contains('desktop')) {
            DuoDesktop.set(true);
            addTearDown(DuoDesktop.reset);
          }
          if (options.contains('settings')) {
            showDuoSessionPanel(
                t.element(find.byType(DuoRail)), GlobalKey(), gFFI,
                showRustDeskToolbar: () {});
          }
          for (var i = 0; i < 6; i++) {
            await t.pump(const Duration(milliseconds: 400));
          }
          final error = t.takeException();
          if (error != null) debugPrint('LAYOUT $name $what $wide $error');
          await _picture(t, '$_shots/$name-$what${wide ? '-wide' : ''}.png');
          await t.pumpWidget(const SizedBox());
          await t.pump(const Duration(seconds: 8));
        });
      }
    }
  }
}

/// Counts how often the app below it is made.
class _Kept extends StatefulWidget {
  final VoidCallback made;
  final Widget child;
  const _Kept({required this.made, required this.child});

  @override
  State<_Kept> createState() => _KeptState();
}

class _KeptState extends State<_Kept> {
  @override
  void initState() {
    super.initState();
    widget.made();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
