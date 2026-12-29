import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_hbb/duo/duo_apps.dart';
import 'package:flutter_hbb/duo/duo_dock.dart';
import 'package:flutter_hbb/duo/duo_library.dart';
import 'package:flutter_hbb/duo/duo_lights.dart';
import 'package:flutter_hbb/duo/duo_taskbar.dart';
import 'package:flutter_hbb/duo/duo_windows.dart';
import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_test/flutter_test.dart';

class _NoFfi extends Fake implements FFI {}

/// Set DUO_SHOTS to a folder to look at them.
Future<void> _shot(WidgetTester t, String name) async {
  final dir = Platform.environment['DUO_SHOTS'];
  if (dir == null) return;
  await t.runAsync(() async {
    final b = t.renderObject<RenderRepaintBoundary>(
        find.byKey(const ValueKey('shot')));
    final i = await b.toImage(pixelRatio: 2);
    final png = await i.toByteData(format: ui.ImageByteFormat.png);
    File('$dir/$name.png').writeAsBytesSync(png!.buffer.asUint8List());
  });
}

Widget _page(Widget child) => MaterialApp(
    debugShowCheckedModeBanner: false,
    home: RepaintBoundary(
        key: const ValueKey('shot'),
        child: ColoredBox(
            color: const Color(0xFF5C7FA3), child: Center(child: child))));

void main() {
  final link = DuoAppsLink.instance, dock = DuoPhoneDock.instance;
  final lib = DuoLibrary.instance, windows = DuoWindows.instance;
  final sent = <Map<String, dynamic>>[];

  void apps(List<String> open, String front) {
    link
      ..apps = [for (final a in open) DuoApp(a, a)]
      ..front = front;
    link.notifyListeners();
  }

  void list(List<(int, String, bool)> all) => windows.handle({
        'type': 'windows',
        'windows': [
          for (final (n, app, min) in all)
            {'n': n, 'app': app, 'title': '$app $n', 'min': min}
        ]
      });

  setUp(() {
    sent.clear();
    link.windowsSample = true;
    lib
      ..features = {'windows', 'minimize', 'pinned', 'front-windows'}
      ..send = sent.add;
    apps(['Edge', 'Files', 'Notes'], 'Edge');
    dock.pinned = [
      for (final n in ['Files', 'Mail', 'Edge', 'Store']) DuoLibraryApp(n, n)
    ];
    list([(1, 'Edge', false), (2, 'Files', false), (3, 'Files', true)]);
  });
  tearDown(() {
    link
      ..windowsSample = false
      ..apps = []
      ..front = ''
      ..features = {};
    lib
      ..features = {}
      ..send = null;
    dock.clear();
    dock.into.value = null;
    windows.reset();
  });

  test('a tap does what it does in Windows', () {
    DuoTaskbarTap tap(bool open, bool front, List<bool> min) =>
        duoTaskbarTap(open: open, front: front, minimized: min);
    expect(tap(false, false, []), DuoTaskbarTap.open);
    expect(tap(true, false, [false]), DuoTaskbarTap.restore);
    expect(tap(true, false, [true]), DuoTaskbarTap.restore);
    expect(tap(true, true, [true]), DuoTaskbarTap.restore);
    expect(tap(true, true, [false]), DuoTaskbarTap.minimize);
    expect(tap(true, false, [false, true]), DuoTaskbarTap.choose);
  });

  testWidgets('Windows first, then the taskbar, from the left', (t) async {
    t.view.physicalSize = const Size(466 * 3, 200 * 3);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    dock.pinned = [
      ...dock.pinned,
      for (var i = 0; i < 8; i++) DuoLibraryApp('App $i', 'App $i')
    ];
    await t.pumpWidget(_page(SizedBox(
        width: 380,
        child: ListenableBuilder(
            listenable: link, builder: (_, __) => DuoTaskbar(ffi: _NoFfi())))));
    await t.pump(const Duration(milliseconds: 400));
    double x(String label) =>
        t.getCenter(find.bySemanticsLabel(label).first).dx;
    final order = ['Start', 'Files, 2 windows', 'Mail', 'Edge', 'Store'];
    for (var i = 1; i < order.length; i++) {
      expect(x(order[i - 1]) < x(order[i]), true, reason: order[i]);
    }
    expect(x('Start') < 43 + 60, true); // at the left end
    await _shot(t, 'dock');
    // To the right are the others, and the one that was opened later.
    await t.drag(find.byType(SingleChildScrollView), const Offset(-900, 0));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    await _shot(t, 'dock-end');
    expect(x('Notes') > 200 && x('Notes') < 423, true);
    apps(['Edge', 'Files', 'Notes', 'Paint'], 'Paint');
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    expect(find.bySemanticsLabel('Paint'), findsOneWidget);
    expect(x('Paint') > x('Notes'), true);
    apps(['Edge', 'Files', 'Notes'], 'Edge');
    await t.pump();
    expect(find.bySemanticsLabel('Paint'), findsNothing);
  });

  testWidgets('starting, restoring and minimizing', (t) async {
    await t.pumpWidget(_page(DuoTaskbar(ffi: _NoFfi())));
    await t.pump(const Duration(milliseconds: 400));
    Future<Map<String, dynamic>> tap(String label) async {
      sent.clear();
      await t.tap(find.bySemanticsLabel(label));
      await t.pump(const Duration(milliseconds: 400));
      return sent.firstWhere((m) => m['cmd'] != 'windows');
    }

    expect(await tap('Mail'), {'cmd': 'open', 'id': 'Mail'});
    expect(await tap('Edge'), {'cmd': 'minimize'});
    // As from minimizeFront, which needs a phone.
    dock.into.value = 'Edge';
    await t.pump();
    await t.pump(const Duration(milliseconds: 200));
    await _shot(t, 'dock-into');
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets("the window's own buttons, as in Windows", (t) async {
    expect(duoLightsFor(['close', 'min', 'full'], move: true),
        [DuoLight.move, DuoLight.minimize, DuoLight.full, DuoLight.close]);
    // Close is under the end of the toolbar.
    const screen = Size(466, 678), toolbar = Rect.fromLTWH(0, 40, 466, 120);
    final p = DuoLightsPlace.end(screen, 4, toolbar);
    expect(p.bar.right <= 466 && p.bar.right > 455, true);
    expect(p.bar.top > toolbar.bottom, true);
    expect(p.quit(screen, 200, 3).right <= 466 - 8, true);
    await t.pumpWidget(_page(Row(mainAxisSize: MainAxisSize.min, children: [
      const DuoFrontAppIcon(size: 72, plain: 40, glass: true),
      const SizedBox(width: 20),
      const DuoFrontAppIcon(size: 72, plain: 40),
      const SizedBox(width: 20),
      DuoWindowButton(
          ffi: _NoFfi(), child: const DuoFrontAppIcon(size: 36, plain: 22)),
      const SizedBox(width: 20),
      for (final l in duoLightsFor(['close', 'min', 'full'], move: true))
        Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: DuoLightCircle(l)),
    ])));
    await _shot(t, 'buttons');
    await t.tap(find.byType(DuoWindowButton));
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    double y(String label) =>
        t.getCenter(find.bySemanticsLabel(label).first).dy;
    expect(y('Minimize window') < y('Restore'), true);
    expect(y('Restore') < y('Close window'), true);
    await t.tapAt(const Offset(5, 5));
    await t.pump();
  });
}
