import 'package:flutter/material.dart';
import 'package:flutter_hbb/duo/duo_apps.dart';
import 'package:flutter_hbb/duo/duo_dock.dart';
import 'package:flutter_hbb/duo/duo_frame.dart';
import 'package:flutter_hbb/duo/duo_library.dart';
import 'package:flutter_hbb/duo/duo_split.dart';
import 'package:flutter_hbb/duo/duo_windows.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const all = Rect.fromLTWH(0, 0, 600, 400);

  test('the bar is on the free edge, and what is left lies beyond it', () {
    expect(DuoSide.left.edge(const Rect.fromLTWH(0, 0, 300, 400)), 300);
    expect(DuoSide.right.edge(const Rect.fromLTWH(300, 0, 300, 400)), 300);
    expect(DuoSide.top.edge(const Rect.fromLTWH(0, 0, 600, 180)), 180);
    expect(DuoSide.bottom.edge(const Rect.fromLTWH(0, 220, 600, 180)), 220);
    expect(DuoSide.left.rest(all, 200), const Rect.fromLTRB(200, 0, 600, 400));
    expect(DuoSide.right.rest(all, 200), const Rect.fromLTRB(0, 0, 200, 400));
    expect(DuoSide.top.rest(all, 100), const Rect.fromLTRB(0, 100, 600, 400));
    expect(DuoSide.bottom.rest(all, 100), const Rect.fromLTRB(0, 0, 600, 100));
    expect(DuoSide.of('left'), DuoSide.left);
    expect(DuoSide.of(null), null);
  });

  test('a frame says where it is snapped, an older helper does not', () {
    final f = DuoFrame.instance;
    addTearDown(f.reset);
    Map<String, dynamic> m(Map<String, dynamic> more) => {
          'type': 'front-frame',
          'n': 1,
          'at': [0, 0, 0.5, 1],
          'clear': [],
          'can': <String>[],
          ...more
        };
    f.handle(m({'dock': 'left', 'pair': true}));
    expect((f.dock, f.pair), (DuoSide.left, true));
    f.handle(m({}));
    expect((f.dock, f.pair), (null, false));
  });

  Future<(List<int>, List<String>)> panel(WidgetTester t, DuoSide side,
      {bool apps = true}) async {
    addTearDown(t.view.reset);
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(600, 400);
    DuoWindows.instance.sample = true;
    addTearDown(() => DuoWindows.instance.sample = false);
    final dock = DuoPhoneDock.instance;
    dock.pinned = [const DuoLibraryApp('m', 'Mail')];
    DuoLibrary.instance.apps = [const DuoLibraryApp('c', 'Chess')];
    addTearDown(() {
      dock.pinned = [];
      DuoLibrary.instance.apps = [];
    });
    final picked = <int>[], opened = <String>[];
    await t.pumpWidget(MaterialApp(
      home: Center(
        child: SizedBox(
          width: side.across ? 300 : 600,
          height: side.across ? 400 : 200,
          child: DuoBesidePanel(
              beside: DuoBeside(side, const Rect.fromLTWH(0.5, 0, 0.5, 1), [
                DuoCard(DuoApp('a', 'Safari'), n: 4, title: 'Apple'),
                DuoCard(DuoApp('b', 'Notes'), n: 5, title: 'Notes'),
              ]),
              below: 0,
              pick: (c) => picked.add(c.n),
              pickApp: apps ? opened.add : null),
        ),
      ),
    ));
    await t.pumpAndSettle();
    return (picked, opened);
  }

  testWidgets('a tap picks that window', (t) async {
    final (picked, opened) = await panel(t, DuoSide.left);
    await t.tap(find.text('Notes'));
    expect(picked, [5]);
    expect(opened, []);
    expect(t.takeException(), null);
  });

  for (final side in DuoSide.values) {
    testWidgets('${side.name}: a swipe leaves it there', (t) async {
      final (picked, opened) = await panel(t, side);
      for (final d in const [Offset(150, 0), Offset(0, 150)]) {
        await t.drag(find.byType(DuoBesidePanel), d);
        await t.drag(find.byType(DuoBesidePanel), -d);
      }
      await t.pumpAndSettle();
      expect(find.text('Notes'), findsOneWidget);
      expect(picked, []);
      expect(opened, []);
    });

    testWidgets('${side.name}: an app from the dock or the library', (t) async {
      final (_, opened) = await panel(t, side);
      await t.tap(find.text('Dock'));
      await t.pumpAndSettle();
      await t.tap(find.bySemanticsLabel('Open Mail here'));
      await t.tap(find.bySemanticsLabel('Close the dock'));
      await t.pumpAndSettle();
      await t.tap(find.text('App Library'));
      await t.pumpAndSettle();
      await t.tap(find.text('Chess'));
      expect(opened, ['m', 'c']);
      await t.tap(find.bySemanticsLabel('Close'));
      await t.pumpAndSettle();
      expect(find.text('Notes'), findsOneWidget);
      expect(t.takeException(), null);
    });
  }

  testWidgets('no such buttons with an older helper', (t) async {
    await panel(t, DuoSide.left, apps: false);
    expect(find.text('App Library'), findsNothing);
  });
}
