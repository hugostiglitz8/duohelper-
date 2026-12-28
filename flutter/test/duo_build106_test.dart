import 'package:flutter/material.dart';
import 'package:flutter_hbb/duo/duo_actions.dart';
import 'package:flutter_hbb/duo/duo_editor.dart';
import 'package:flutter_hbb/duo/duo_keybar.dart';
import 'package:flutter_hbb/duo/duo_library.dart';
import 'package:flutter_hbb/duo/duo_lights.dart';
import 'package:flutter_hbb/duo/duo_windows.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('a title gets a line as high as it is', (t) async {
    Future<double> height(double size) async {
      await t.pumpWidget(MaterialApp(
          key: UniqueKey(),
          home: DuoEditor(field: {
            'id': 1,
            'app': 'TextEdit',
            'text': 'one\ntwo',
            'sel': [7, 7],
            'runs': [
              {'n': 4, 'f': 'Helvetica', 'z': 12},
              {'n': 3, 'f': 'Helvetica', 'z': size, 'b': true},
            ],
          })));
      await t.pump(const Duration(milliseconds: 50));
      return t.getSize(find.byType(EditableText)).height;
    }

    final body = await height(12), title = await height(24);
    expect(body, closeTo(48, 2));
    expect(title, closeTo(72, 3));
  });

  testWidgets('a swipe that starts on a button does not press it', (t) async {
    var taps = 0;
    await t.pumpWidget(MaterialApp(
        home: Center(
            child: GestureDetector(
                onVerticalDragUpdate: (_) {},
                child: DuoGlassCircle(
                    item: DuoGlassItem(
                        text: 'esc',
                        label: 'Escape',
                        onLift: true,
                        onTap: () => taps++))))));
    final at = t.getCenter(find.text('esc'));
    final g = await t.startGesture(at);
    await t.pump(const Duration(milliseconds: 250));
    await g.moveBy(const Offset(0, 40));
    await g.up();
    expect(taps, 0);
    await t.tapAt(at);
    expect(taps, 1);
    await t.pumpAndSettle();
  });

  test('holding a key in the row is not a swipe', () {
    final l = DuoLatch(), t = DateTime(2026);
    l.down(DuoMod.cmd, t);
    expect(l.holding(t.add(const Duration(milliseconds: 100))), false);
    expect(l.holding(t.add(const Duration(milliseconds: 500))), true);
    l.up(DuoMod.cmd, t.add(const Duration(milliseconds: 500)));
    expect(l.holding(t.add(const Duration(seconds: 1))), false);
  });

  testWidgets('unfolded, a full window can be moved too', (t) async {
    addTearDown(t.view.reset);
    t.view.devicePixelRatio = 3;
    t.view.physicalSize = const Size(2007, 2853);
    final w = DuoWindows.instance, was = DuoLibrary.instance.features;
    addTearDown(() => DuoLibrary.instance.features = was);
    DuoLibrary.instance.features = {'move', 'move-full'};
    w
      ..free = false
      ..fullCan = ['close', 'min', 'full', 'resize'];
    final m = DuoMove.instance;
    expect((m.usable, m.offered), (false, true));
    w.fullCan = ['close']; // it has only the one size
    expect(m.offered, false);
    w.fullCan = ['resize'];
    t.view.physicalSize = const Size(1398, 2034); // folded
    expect(m.offered, false);
    w.free = true;
    expect(m.offered, true);
  });
}
