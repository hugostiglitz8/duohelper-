import 'package:flutter/gestures.dart';
import 'package:flutter_hbb/duo/duo_dock.dart';
import 'package:flutter_hbb/duo/duo_icon_bar.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const hold = Duration(milliseconds: 420);
  DuoEdgeSwipe finger() => DuoEdgeSwipe(
      const PointerDownEvent(pointer: 1, position: Offset(200, 8)), hold,
      fromTop: true);
  PointerMoveEvent to(double x, double y, int ms) => PointerMoveEvent(
      pointer: 1,
      position: Offset(x, y),
      timeStamp: Duration(milliseconds: ms));

  test('only the top edge counts', () {
    expect(DuoEdgeSwipe.inTopZone(const Offset(200, 8)), true);
    expect(DuoEdgeSwipe.inTopZone(const Offset(200, 40)), false);
  });

  testWidgets('a swipe down pulls the bar', (t) async {
    final f = finger()..move(to(200, 12, 10));
    expect(f.state, DuoPull.waiting);
    f.move(to(203, 38, 20));
    expect(f.state, DuoPull.pull);
    expect(f.along, 30);
  });

  test('sideways, up, or after holding, it is for the computer', () {
    expect((finger()..move(to(230, 12, 20))).state, DuoPull.leave);
    expect((finger()..move(to(200, -4, 20))).state, DuoPull.leave);
    expect((finger()..move(to(200, 80, 600))).state, DuoPull.leave);
  });

  test('letting go', () {
    expect(duoIconBarStays(10, 0), false);
    expect(duoIconBarStays(15, 600), true);
    expect(duoIconBarStays(50, 0), true);
    expect(duoIconBarStays(120, -600), false);
  });

  test('the menu icons: as many beside each other as fit', () {
    (int, int) grid(double w, int n, {int most = 5}) {
      final g = DuoIconGrid(w, n, most: most);
      expect(g.cell(w) * g.columns, closeTo(w - 16, 0.01));
      return (g.columns, g.rows);
    }

    expect(grid(362, 5), (5, 1));
    expect(grid(362, 7), (5, 2));
    expect(grid(362, 15), (5, 3));
    expect(grid(362, 15, most: 2), (5, 2)); // the third scrolls
    expect(grid(400, 0), (6, 1)); // not known yet
  });

  test('menus come with everything below them', () {
    const menu = [
      {'i': 0, 't': 'Open', 'on': true},
      {'i': 1, 'sep': true},
      {
        'i': 2,
        't': 'More',
        'on': true,
        'sub': true,
        'items': [
          {'i': 0, 't': 'Below', 'on': false}
        ]
      },
    ];
    expect(duoMenuAt(menu, const [])!.length, 3);
    expect(duoMenuAt(menu, const [])![1].line, true);
    final below = duoMenuAt(menu, const [2])!.single;
    expect((below.title, below.enabled), ('Below', false));
    expect(duoMenuAt(menu, const [9]), null);
  });
}
