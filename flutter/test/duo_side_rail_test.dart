// The rail as the owner wanted to try it on 2026-12-28: the menus, the input
// buttons, the windows button with the window button, the dock button.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/duo/duo_actions.dart';
import 'package:flutter_hbb/duo/duo_apps.dart';
import 'package:flutter_hbb/duo/duo_apps_button.dart';
import 'package:flutter_hbb/duo/duo_dock.dart';
import 'package:flutter_hbb/duo/duo_library.dart';
import 'package:flutter_hbb/duo/duo_lights.dart';
import 'package:flutter_hbb/duo/duo_rail.dart';
import 'package:flutter_hbb/duo/duo_windows.dart';
import 'package:flutter_hbb/duo/duo_windows_button.dart';
import 'package:flutter_hbb/generated_bridge.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_test/flutter_test.dart';

class _NoRust implements RustdeskImpl {
  @override
  dynamic noSuchMethod(Invocation i) {
    final name = '${i.memberName}';
    if (name.contains('sessionSendMouse')) {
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

void main() {
  setUpAll(() async {
    platformFFI.setBindingForTesting(_NoRust());
    isTest = true;
    await initGlobalFFI();
    if (!gFFI.ffiModel.touchMode) gFFI.ffiModel.toggleTouchMode();
    if (Platform.environment['DUO_SHOTS'] == null) return;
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

  final link = DuoAppsLink.instance, windows = DuoWindows.instance;
  final sent = <Map<String, dynamic>>[];
  final shot = GlobalKey();

  void front(int n) => windows.handle({
        'type': 'front-windows',
        'app': 's',
        'front': 1,
        'windows': [
          for (var i = 1; i <= n; i++) {'n': i, 'title': 'Window $i'}
        ],
      });

  Future<void> start(WidgetTester t, Size size) async {
    duoRailForTest = true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            SystemChannels.platform_views, (_) async => null);
    t.view
      ..devicePixelRatio = 3
      ..physicalSize = size * 3
      ..padding = const FakeViewPadding(right: 84 * 3, bottom: 21 * 3);
    sent.clear();
    link
      ..apps = const [DuoApp('s', 'Safari'), DuoApp('m', 'Mail')]
      ..front = 's'
      ..features = {'quit', 'hide'};
    DuoLibrary.instance
      ..features = {
        'desktop',
        'front-windows',
        'toolbar',
        'context',
        'menus',
        'extras'
      }
      ..send = sent.add;
    front(1);
    addTearDown(() {
      duoRailForTest = false;
      DuoPhoneDock.instance.hide();
      link
        ..apps = []
        ..front = ''
        ..features = {};
      DuoLibrary.instance
        ..features = {}
        ..send = null;
      windows.reset();
      t.view.reset();
    });
    await t.pumpWidget(MaterialApp(
        home: RepaintBoundary(
            key: shot,
            child: Material(
                color: Colors.blueGrey,
                child: duoWithRail(
                    DuoRail(
                        ffi: gFFI,
                        toggleKeyboard: () {},
                        showRustDeskToolbar: () {}),
                    const SizedBox.expand())))));
    await t.pump(const Duration(milliseconds: 600));
  }

  Future<void> picture(WidgetTester t, String name) async {
    final to = Platform.environment['DUO_SHOTS'];
    if (to == null) return;
    await t.runAsync(() async {
      final image = await (shot.currentContext!.findRenderObject()
              as RenderRepaintBoundary)
          .toImage(pixelRatio: 2);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      File('$to/$name.png').writeAsBytesSync(png!.buffer.asUint8List());
    });
  }

  Future<void> end(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 3));
  }

  final dock = find.byType(DuoDockButton);
  final window = find.byType(DuoWindowButton);
  final several = find.byType(DuoWindowsButton);
  Finder labelled(String l) =>
      find.byWidgetPredicate((w) => w is DuoRailButton && w.label == l);

  for (final (name, size) in const [
    ('closed', Size(466, 678)),
    ('on its side', Size(678, 466)),
    ('open', Size(669, 951)),
  ])
    testWidgets('the order, $name', (t) async {
      await start(t, size);
      expect(several, findsNothing);
      final alone = t.getRect(window), low = t.getRect(dock);
      expect(alone.bottom, lessThan(low.top));
      expect(low.bottom, lessThanOrEqualTo(size.height));
      expect(t.getRect(labelled('Microphone')).bottom, lessThan(alone.top));
      expect(t.getRect(labelled('Menus')).bottom,
          lessThan(t.getRect(labelled('Microphone')).top));
      await picture(t, 'rail-$name-1');
      // The windows button comes below it, the others stay where they are.
      front(3);
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      if (size.height > 600) {
        expect((t.getRect(window).top - alone.top).abs(), lessThan(1));
      }
      await t.pump(const Duration(milliseconds: 400));
      if (size.height > 600) {
        expect((t.getRect(window).top - alone.top).abs(), lessThan(1));
        expect(t.getRect(dock), low);
      }
      expect(t.getRect(several).top,
          greaterThanOrEqualTo(t.getRect(window).bottom - 1));
      expect(t.getRect(several).bottom, lessThan(t.getRect(dock).top));
      expect(find.ancestor(of: several, matching: find.byType(DuoRailCapsule)),
          findsOneWidget);
      await picture(t, 'rail-$name-3');
      await end(t);
    });

  testWidgets('the dock doesn\'t cover the dock button', (t) async {
    await start(t, const Size(466, 678));
    await setDuoFullScreen(true, gFFI);
    addTearDown(() => setDuoFullScreen(false, gFFI));
    front(2);
    await t.pump(const Duration(milliseconds: 600));
    await picture(t, 'rail-floating');
    DuoPhoneDock.instance.showOver();
    for (var i = 0; i < 4; i++) {
      await t.pump(const Duration(milliseconds: 300));
    }
    await picture(t, 'rail-floating-dock');
    expect(t.getRect(dock).bottom,
        lessThanOrEqualTo(678 - kDuoDockMargin - kDuoDockHeight));
    expect(t.getRect(window).bottom, lessThan(t.getRect(dock).top));
    expect(t.getRect(labelled('Microphone')).top,
        greaterThan(t.getRect(labelled('Menus')).bottom));
    await end(t);
  });

  testWidgets('dock button: tap, double tap, hold', (t) async {
    await start(t, const Size(466, 678));
    final at = t.getCenter(dock);
    await t.tapAt(at);
    await t.pump(const Duration(milliseconds: 250));
    await t.pump(const Duration(milliseconds: 600));
    expect(DuoPhoneDock.instance.isOpen, isTrue);
    DuoPhoneDock.instance.hide();
    await t.pump(const Duration(milliseconds: 600));
    expect(sent.where((m) => m['cmd'] == 'desktop'), isEmpty);

    await t.tapAt(at);
    await t.pump(const Duration(milliseconds: 80));
    await t.tapAt(at);
    await t.pump(const Duration(milliseconds: 600));
    expect(sent.where((m) => m['cmd'] == 'desktop'), hasLength(1));
    expect(DuoPhoneDock.instance.isOpen, isFalse);

    // Held: the open apps stay.
    final library = find.bySemanticsLabel('App Library');
    await t.longPressAt(at);
    await t.pump(const Duration(milliseconds: 400));
    await t.pump(const Duration(milliseconds: 400));
    expect(library, findsOneWidget);
    await picture(t, 'dock-held');
    await t.tapAt(const Offset(40, 100));
    await t.pump(const Duration(milliseconds: 400));
    await t.pump(const Duration(milliseconds: 400));
    expect(library, findsNothing);

    // Held and slid a little up: the first app, not the App Library beside it.
    final g = await t.startGesture(at);
    await t.pump(const Duration(milliseconds: 500));
    await g.moveBy(const Offset(0, -12));
    await t.pump(const Duration(milliseconds: 50));
    await g.moveBy(const Offset(0, -100));
    await t.pump(const Duration(milliseconds: 50));
    await g.up();
    await t.pump(const Duration(milliseconds: 400));
    expect(link.front, 'm');
    await end(t);
  });

  testWidgets('Hide Safari, from the window button', (t) async {
    expect(link.canHide, isFalse);
    await start(t, const Size(466, 678));
    await t.longPressAt(t.getCenter(window));
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('Hide Safari'), findsOneWidget);
    expect(t.getRect(find.text('Hide Safari')).bottom,
        lessThan(t.getRect(find.text('Quit Safari')).top));
    await picture(t, 'hide');
    await t.tap(find.text('Hide Safari'));
    await t.pump(const Duration(milliseconds: 400));
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('Hide Safari'), findsNothing);
    await end(t);
  });
}
