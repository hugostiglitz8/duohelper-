import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_hbb/duo/duo_dock.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const hold = Duration(milliseconds: 420);
  DuoEdgeSwipe finger() => DuoEdgeSwipe(
      const PointerDownEvent(pointer: 1, position: Offset(200, 670)), hold);
  PointerMoveEvent to(double x, double y, int ms) => PointerMoveEvent(
      pointer: 1,
      position: Offset(x, y),
      timeStamp: Duration(milliseconds: ms));

  test('only the bottom edge counts', () {
    expect(DuoEdgeSwipe.inZone(const Offset(200, 670), 678), true);
    expect(DuoEdgeSwipe.inZone(const Offset(200, 640), 678), false);
  });

  test('the bottom left corner is for going home', () {
    expect(DuoEdgeSwipe.inHomeCorner(const Offset(20, 670)), true);
    expect(DuoEdgeSwipe.inHomeCorner(const Offset(120, 670)), false);
  });

  testWidgets('a swipe up pulls the dock', (t) async {
    final f = finger()..move(to(200, 666, 10));
    expect(f.state, DuoPull.waiting);
    f.move(to(203, 640, 20));
    expect(f.state, DuoPull.pull);
    expect(f.along, 30);
  });

  testWidgets('a flick with only a lift after it, and a thumb\'s arc',
      (t) async {
    final f = finger()
      ..move(const PointerUpEvent(
          pointer: 1,
          position: Offset(200, 655),
          timeStamp: Duration(milliseconds: 25)));
    expect(f.state, DuoPull.pull);
    expect(f.speed, closeTo(600, 1));
    expect((finger()..move(to(212, 660, 20))).state, DuoPull.pull);
  });

  test('sideways, or a drag after holding, is for the computer', () {
    expect((finger()..move(to(230, 665, 20))).state, DuoPull.leave);
    expect((finger()..move(to(200, 600, 600))).state, DuoPull.leave);
  });

  test('letting go', () {
    for (final h in [466.0, 678.0, 951.0]) {
      expect(duoDockEnd(10, 0, h), DuoDockEnd.hide);
      expect(duoDockEnd(20, 600, h), DuoDockEnd.dock);
      expect(duoDockEnd(90, 0, h), DuoDockEnd.dock);
      expect(duoDockEnd(150, 1500, h), DuoDockEnd.dock);
      expect(duoDockEnd(120, -600, h), DuoDockEnd.hide);
      expect(duoDockEnd(24, 0, h), DuoDockEnd.dock); // small, but a swipe
      // The finger only slipped back as it lifted.
      expect(duoDockEnd(60, -400, h, back: 6), DuoDockEnd.dock);
      expect(duoDockEnd(duoDockCardsAt(h) + 1, 0, h), DuoDockEnd.cards);
    }
  });
}
