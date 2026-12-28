import 'dart:ui';

import 'package:flutter_hbb/duo/duo_space_cursor.dart';
import 'package:flutter_test/flutter_test.dart';

(int, int) slide(DuoCaretSteps s, Offset by, int moves) {
  var x = 0, y = 0;
  for (var i = 0; i < moves; i++) {
    final (a, b) = s.move(by / moves.toDouble());
    x += a;
    y += b;
  }
  return (x, y);
}

void main() {
  test('characters and lines, both ways', () {
    for (final way in [1, -1]) {
      expect(slide(DuoCaretSteps(), Offset(way * 100.5, 0), 40), (way * 10, 0));
      expect(slide(DuoCaretSteps(), Offset(0, way * 91), 30), (0, way * 3));
    }
  });

  test('a slightly slanted slide stays on its line', () {
    final (x, y) = slide(DuoCaretSteps(), const Offset(300, 75), 60);
    expect(x, greaterThan(28));
    expect(y, 0);
  });

  test('one-line fields and terminals: never up or down', () {
    final s = DuoCaretSteps(lines: false);
    expect(slide(s, const Offset(0, 200), 50), (0, 0));
    s.lines = true; // the helper answered: nothing saved up from before
    expect(s.move(const Offset(0, 1)), (0, 0));
  });
}
