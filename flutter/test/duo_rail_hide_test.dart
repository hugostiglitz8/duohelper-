import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_hbb/duo/duo_rail.dart';
import 'package:flutter_hbb/duo/duo_rail_hide.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const hold = Duration(milliseconds: 420);
  DuoEdgeFinger finger() => DuoEdgeFinger(
      const PointerDownEvent(pointer: 1, position: Offset(660, 300)), hold);
  PointerMoveEvent to(double x, double y, int ms) => PointerMoveEvent(
      pointer: 1,
      position: Offset(x, y),
      timeStamp: Duration(milliseconds: ms));

  test('open and closed, whichever way it is turned', () {
    expect(duoIsOpenSize(const Size(466, 678)), false);
    expect(duoIsOpenSize(const Size(678, 466)), false);
    expect(duoIsOpenSize(const Size(669, 951)), true);
    expect(duoIsOpenSize(const Size(951, 669)), true);
  });

  test('only the right edge counts', () {
    expect(DuoEdgeFinger.inZone(const Offset(660, 10), 669), true);
    expect(DuoEdgeFinger.inZone(const Offset(600, 10), 669), false);
  });

  testWidgets('a swipe to the left pulls', (t) async {
    final f = finger();
    expect(f.move(to(656, 300, 10)), 0);
    expect(f.state, DuoEdge.waiting);
    expect(f.move(to(640, 302, 20)), -20);
    expect(f.state, DuoEdge.pull);
    expect(f.move(to(630, 320, 30)), -10);
  });

  test('up and down, or a drag after holding, is for the computer', () {
    final scroll = finger()..move(to(655, 330, 20));
    expect(scroll.state, DuoEdge.leave);
    final drag = finger()..move(to(600, 300, 600));
    expect(drag.state, DuoEdge.leave);
  });

  testWidgets('a fifth of the way or a flick is enough', (t) async {
    duoRailHide.reset();
    duoRailHide.drag(10, 84);
    duoRailHide.drop(0);
    await t.pumpAndSettle();
    expect((duoRailHide.hidden, duoRailHide.position.value), (false, 0.0));
    duoRailHide.drag(25, 84);
    duoRailHide.drop(0);
    await t.pumpAndSettle();
    expect((duoRailHide.hidden, duoRailHide.position.value), (true, 1.0));
    duoRailHide.drag(-10, 84);
    duoRailHide.drop(-900);
    await t.pumpAndSettle();
    expect((duoRailHide.hidden, duoRailHide.position.value), (false, 0.0));
  });
}
