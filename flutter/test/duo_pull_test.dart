// What a swipe down from the top edge brings, used with made-up menus.
//
// Pictures: DUO_MAC=<a picture of the phone> DUO_SHOTS=<folder> flutter test
// --update-goldens test/duo_pull_test.dart

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/duo/duo_actions.dart';
import 'package:flutter_hbb/duo/duo_icon_bar.dart';
import 'package:flutter_hbb/duo/duo_menus.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final shots = Platform.environment['DUO_SHOTS'];
  final bar = DuoIconBar.instance;
  var settings = 0;

  setUpAll(() async {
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

  Future<void> start(WidgetTester t, {double height = 678}) async {
    settings = 0;
    t.view.devicePixelRatio = 3;
    t.view.physicalSize = Size(1398, height * 3);
    addTearDown(t.view.reset);
    DuoMenus.instance
      ..settings = (() => settings++)
      ..sample = (path) => DuoMenuPage(1, 'Claude', [
            for (final (i, n) in (path.isEmpty
                    ? const ['Claude', 'File', 'Edit', 'View', 'Window', 'Help']
                    : path.first == 2
                        ? [for (var i = 1; i <= 20; i++) 'Item $i']
                        : const ['New Window', 'Open…', 'Close Window'])
                .indexed)
              DuoMenuItem(i, n, submenu: path.isEmpty)
          ]);
    bar.sample = const [
      DuoMenuBarIcon('a', 0, 'Dot'),
      DuoMenuBarIcon('b', 0, 'RustDesk', menu: [
        {'i': 0, 't': 'Open', 'on': true},
        {'i': 1, 't': 'Stop service', 'on': true},
      ]),
      DuoMenuBarIcon('c', 0, 'Yosei'),
      DuoMenuBarIcon('d', 0, 'Wi-Fi'),
      DuoMenuBarIcon('e', 0, 'Battery'),
      DuoMenuBarIcon('f', 0, 'ChatGPT'),
      DuoMenuBarIcon('g', 0, 'Claude'),
    ];
    final mac = Platform.environment['DUO_MAC'];
    final ui.Image? image = mac == null
        ? null
        : await t
            .runAsync(() => decodeImageFromList(File(mac).readAsBytesSync()));
    await t.pumpWidget(MaterialApp(
        debugShowCheckedModeBanner: false,
        home: Material(
          child: Stack(children: [
            Positioned.fill(child: RawImage(image: image, fit: BoxFit.fill)),
            const Positioned.fill(child: DuoIconBarLayer()),
          ]),
        )));
    bar.show();
    await t.pumpAndSettle();
  }

  Future<void> shot(WidgetTester t, String name) async {
    if (shots == null) return;
    await expectLater(
        find.byType(MaterialApp), matchesGoldenFile('$shots/$name.png'));
  }

  Future<void> end(WidgetTester t) async {
    bar.hide();
    await t.pumpAndSettle();
    expect(find.byType(DuoMenuPanel), findsNothing);
  }

  // Whether a tap would reach it.
  bool there(WidgetTester t, String text) =>
      find.text(text).hitTestable().evaluate().isNotEmpty;

  Finder sign(String name) => find.bySemanticsLabel(name);
  Future<void> swipe(WidgetTester t, double by) async {
    await t.dragFrom(const Offset(233, 520), Offset(0, by));
    await t.pumpAndSettle();
  }

  testWidgets('first the File Menu, a swipe up brings the icons', (t) async {
    await start(t);
    await shot(t, 'pull');
    expect(t.getCenter(find.byType(DuoMenuPanel)).dx, 233); // the middle
    expect((there(t, 'File'), there(t, 'D')), (true, false));
    await swipe(t, -90);
    await shot(t, 'pull-icons');
    expect((there(t, 'File'), there(t, 'D')), (false, true));
    expect(there(t, 'Search'), isTrue);
    await swipe(t, 90);
    expect((there(t, 'File'), there(t, 'D')), (true, false));
    await swipe(t, 90); // nothing before it
    expect((there(t, 'File'), bar.isOpen), (true, true));
    await t.tap(sign('Menu icons'));
    await t.pumpAndSettle();
    expect(there(t, 'D'), isTrue);
    await swipe(t, -90); // the last one: all of it goes
    expect(bar.isOpen, isFalse);
    await end(t);
  });

  testWidgets('a long menu scrolls and turns no page', (t) async {
    await start(t);
    await t.tap(find.text('Edit'));
    await t.pumpAndSettle();
    expect((there(t, 'Item 1'), there(t, 'Item 20')), (true, false));
    await t.drag(find.text('Item 3'), const Offset(0, -900));
    await t.pumpAndSettle();
    expect((there(t, 'Item 20'), bar.isOpen), (true, true));
    await shot(t, 'pull-long');
    await t.tap(find.text('Edit'));
    await t.pumpAndSettle();
    await t.tap(find.text('File'));
    await t.pumpAndSettle();
    await t.tap(find.text('New Window'));
    await t.pumpAndSettle();
    expect(bar.isOpen, isFalse);
    await end(t);
  });

  testWidgets('no room (the keyboard is up): each page scrolls', (t) async {
    await start(t, height: 374);
    expect(t.takeException(), isNull);
    expect(there(t, 'File'), isTrue);
    await t.tap(sign('Menu icons'));
    await t.pumpAndSettle();
    expect(there(t, 'D'), isTrue);
    expect(t.takeException(), isNull);
    await end(t);
  });

  testWidgets("an icon's menu opens from it", (t) async {
    await start(t);
    await t.tap(sign('Menu icons'));
    await t.pumpAndSettle();
    await t.tap(find.text('R'));
    await t.pumpAndSettle();
    await shot(t, 'pull-icon');
    expect(there(t, 'Stop service'), isTrue);
    await t.tap(find.text('Stop service'));
    await t.pumpAndSettle();
    expect(bar.isOpen, isFalse);
    await end(t);
  });

  testWidgets('settings, a tap beside it', (t) async {
    await start(t);
    await t.tap(sign('DuoDesk Settings'));
    await t.pumpAndSettle();
    expect((settings, bar.isOpen), (1, false));
    await start(t);
    await t.tapAt(const Offset(20, 660));
    await t.pumpAndSettle();
    expect(bar.isOpen, isFalse);
    await end(t);
  });

  // Build 118 stopped answering with the keyboard up: all its glass lay under
  // the page's blur, each piece a layer as large as the screen.
  testWidgets('no native glass under the blur, and it is back after',
      (t) async {
    duoGlassForTest = true;
    addTearDown(() => duoGlassForTest = null);
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform_views, (_) async => null);
    const under = Key('under');
    // On the screen; one that is only kept alive doesn't count.
    int glass(Finder within) => find
        .descendant(of: within, matching: find.byType(UiKitView))
        .evaluate()
        .length;
    await t.pumpWidget(const MaterialApp(
      home: Material(
        child: Stack(children: [
          Positioned(
              left: 0,
              bottom: 0,
              child: DuoGlass(key: under, width: 42, child: SizedBox())),
          Positioned.fill(child: DuoIconBarLayer()),
        ]),
      ),
    ));
    await t.pump();
    final below = find.byKey(under), page = find.byType(DuoIconBarLayer);
    expect((glass(below), glass(page)), (1, 0));
    final view = t.element(find.byType(UiKitView));

    bar.position.value = 0.01; // the finger has only just started
    await t.pump();
    expect(glass(below), 0);
    expect(glass(page), greaterThan(0));
    bar.show();
    await t.pump(const Duration(milliseconds: 400));
    expect(glass(below), 0);

    bar.hide();
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    expect((glass(below), glass(page)), (1, 0));
    expect(t.element(find.byType(UiKitView)), same(view)); // the same one
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
}
