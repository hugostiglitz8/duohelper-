import 'package:flutter/material.dart';
import 'package:flutter_hbb/duo/duo_apps.dart';
import 'package:flutter_hbb/duo/duo_context.dart';
import 'package:flutter_hbb/duo/duo_library.dart';
import 'package:flutter_hbb/duo/duo_lights.dart';
import 'package:flutter_hbb/duo/duo_menus.dart';
import 'package:flutter_hbb/duo/duo_toolbar.dart';
import 'package:flutter_hbb/duo/duo_windows.dart';
import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_test/flutter_test.dart';

class _NoFfi extends Fake implements FFI {}

void main() {
  test('the circles: yellow level with the button, on its left', () {
    const screen = Size(700, 1018);
    final b =
        Rect.fromCenter(center: const Offset(670, 400), width: 48, height: 50);
    final p = DuoLightsPlace(b, screen, 4);
    expect(p.centers[1].dy, 400);
    expect(p.centers.every((c) => c.dx < b.left - 27), true);
    expect(p.at(p.centers[3] + const Offset(10, -20)), 3);
    expect(p.at(b.center), null); // still on the button: none
    // Near the bottom they all fit.
    final low = DuoLightsPlace(b.shift(const Offset(0, 590)), screen, 4);
    expect(low.centers.last.dy + 27 < screen.height, true);
    // At the left edge: on the other side.
    final left = DuoLightsPlace(
        Rect.fromCenter(center: const Offset(40, 400), width: 58, height: 40),
        screen,
        3);
    expect(left.centers.first.dx > 69 + 27, true);
  });

  test('over a small window: a row at its own buttons, within the screen', () {
    const screen = Size(466, 678);
    final p =
        DuoLightsPlace.row(const Rect.fromLTWH(60, 200, 54, 14), screen, 4);
    expect(p.centers.first, const Offset(75, 207));
    expect(p.centers.map((c) => c.dy).toSet().length, 1);
    final right =
        DuoLightsPlace.row(const Rect.fromLTWH(420, 4, 40, 14), screen, 4);
    expect(
        right.centers.last.dx + 21 < 466 && right.centers.first.dy > 30, true);
    expect(
        duoLightsFor(['close'], move: true), [DuoLight.close, DuoLight.move]);
  });

  testWidgets('the window button: a tap, or a slide in one go', (t) async {
    await t.pumpWidget(MaterialApp(
        home: Align(
            alignment: Alignment.centerRight,
            child: DuoWindowButton(
                ffi: _NoFfi(), child: const SizedBox(width: 48, height: 50)))));
    final at = t.getCenter(find.byType(DuoWindowButton));
    var g = await t.startGesture(at);
    await t.pump();
    await t.pump(const Duration(milliseconds: 200));
    expect(find.byType(DuoLightCircle), findsNothing); // it may be a hold
    await g.up(); // not slid: they stay
    await t.pump();
    expect(find.byType(DuoLightCircle), findsNWidgets(3));
    await t.tapAt(const Offset(20, 20));
    await t.pump();
    expect(find.byType(DuoLightCircle), findsNothing);
    // Slid away from them and let go.
    g = await t.startGesture(at);
    await t.pump();
    await g.moveBy(const Offset(-10, 60));
    await t.pump();
    expect(find.byType(DuoLightCircle), findsNWidgets(3));
    await g.moveBy(const Offset(-200, 100));
    await g.up();
    await t.pump();
    expect(find.byType(DuoLightCircle), findsNothing);
  });

  testWidgets('the window button held: New Window and Quit, no toolbar',
      (t) async {
    final link = DuoAppsLink.instance, windows = DuoWindows.instance;
    final sent = <Map<String, dynamic>>[];
    link
      ..apps = const [DuoApp('s', 'Safari')]
      ..front = 's'
      ..features = {'quit'};
    DuoLibrary.instance
      ..features = {'front-windows', 'toolbar'}
      ..send = sent.add;
    void front(bool? canNew) => windows.handle({
          'type': 'front-windows',
          'app': 's',
          'front': 1,
          'windows': [
            {'n': 1, 'title': 'Apple'}
          ],
          if (canNew != null) 'new': canNew,
        });
    front(null); // an older DuoDisplay doesn't say
    addTearDown(() {
      link
        ..apps = []
        ..front = ''
        ..features = {};
      DuoLibrary.instance
        ..features = {}
        ..send = null;
      windows.reset();
    });
    await t.pumpWidget(MaterialApp(
        home: Align(
            alignment: Alignment.centerRight,
            child: DuoWindowButton(
                ffi: _NoFfi(), child: const SizedBox(width: 48, height: 50)))));
    final at = t.getCenter(find.byType(DuoWindowButton));
    Future<void> hold() async {
      final g = await t.startGesture(at);
      await t.pump(const Duration(milliseconds: 500));
      await t.pump(const Duration(milliseconds: 300));
      await g.up();
      await t.pump(const Duration(milliseconds: 300));
    }

    await hold();
    expect(find.text('New Window'), findsOneWidget);
    expect(find.text('Quit Safari'), findsOneWidget);
    expect(find.text('Hide Safari'), findsNothing); // an older DuoDisplay
    expect(find.text('Apple'), findsNothing); // not its windows
    expect(find.byType(DuoLightCircle), findsNothing);
    expect(DuoToolbar.instance.active, false);
    await t.tap(find.text('New Window'));
    await t.pump(const Duration(milliseconds: 300));
    await t.pump(const Duration(milliseconds: 300));
    expect(sent.last, {'cmd': 'new-window', 'app': 's'});
    expect(find.text('Quit Safari'), findsNothing);
    front(false); // no such menu item
    await hold();
    expect(find.text('New Window'), findsNothing);
    expect(find.text('Quit Safari'), findsOneWidget);
    await t.tapAt(const Offset(20, 20));
    await t.pump(const Duration(milliseconds: 300));
    await t.pump(const Duration(milliseconds: 300));
    expect(find.text('Quit Safari'), findsNothing);
    // Swiping the rail away from here is no hold.
    final g = await t.startGesture(at);
    await g.moveBy(const Offset(12, 0));
    await t.pump(const Duration(milliseconds: 600));
    expect(find.text('Quit Safari'), findsNothing);
    await g.up();
    await t.pump();
  });

  test('what the finger is on in a right-click menu', () {
    const items = [
      DuoMenuItem(0, 'Open'),
      DuoMenuItem(1, '', line: true),
      DuoMenuItem(2, 'Rename', enabled: false),
      DuoMenuItem(3, 'Sort By', submenu: true),
    ];
    const top = DuoContextPage([], '', items);
    expect([
      for (final y in [2, 20, 50, 80, 120, 170]) top.at(y * 1.0)
    ], [
      null,
      0,
      null,
      null,
      3,
      null
    ]);
    const inner = DuoContextPage([3], 'Sort By', items);
    expect([inner.at(20), inner.at(70)], [-1, 0]);
    // Right at the click. A long one ends at the bottom and scrolls; only one
    // that has hardly any room goes higher.
    const screen = Size(700, 1018);
    expect(duoContextPlace(const Offset(300, 200), 300, screen).top, 206);
    final long = duoContextPlace(const Offset(300, 600), 900, screen);
    expect((long.top.round(), long.bottom.round()), (586, 926));
    final low = duoContextPlace(const Offset(690, 990), 900, screen);
    // Not to the very end: a finger that slides past it is still on the screen.
    expect((low.top.round(), low.bottom.round(), low.right), (586, 926, 622));
  });
}
