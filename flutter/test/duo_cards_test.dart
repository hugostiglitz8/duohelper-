import 'dart:ui';

import 'package:flutter/widgets.dart';
import 'package:flutter_hbb/duo/duo_apps.dart';
import 'package:flutter_hbb/duo/duo_cards.dart';
import 'package:flutter_hbb/duo/duo_windows.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('how far a swipe goes depends on its length, not only its speed', () {
    int to(double dragged, double speed) =>
        duoCardGlide(dragged, speed).round();
    expect(to(0.1, 1.5), 1); // a flick: the next one
    expect(to(0.35, 5), 1); // short, however quick
    expect(to(0.35, 20), 1);
    expect(to(0.7, 6), 2);
    expect(to(1.2, 10), 4); // long and quick
    expect(to(1.2, 0), 1); // slowly: where it was let go
    expect(to(-0.35, -5), -1);
    expect(to(0.6, -4), 1); // taken back at the end
    expect(to(0.3, -4), 0);
  });

  test('a tap on a stack: its windows, or the one in front', () {
    const body = Rect.fromLTWH(60, 44, 200, 300);
    const small = Rect.fromLTWH(0.2, 0.5, 0.5, 0.3);
    bool opens(double x, double y, {bool several = true, Rect? small}) =>
        duoOpensWindows(Offset(x, y), body, several: several, small: small);
    expect(opens(20, 200), true); // the sheets behind it
    expect(opens(120, 20), true); // its name
    expect(opens(120, 370), true); // under it
    expect(opens(120, 100), false);
    expect(opens(120, 100, small: small), true); // above the small window
    expect(opens(150, 240, small: small), false); // on it
    expect(opens(120, 20, several: false), false);
  });

  test('the windows of one app, for its stack and the dock', () {
    final w = DuoWindows.instance..sample = true;
    w.handle({
      'type': 'windows',
      'windows': [
        {'n': 4, 'app': 's', 'title': 'Apple'},
        {'n': 2, 'app': 'f', 'title': 'Desktop'},
        {'n': 9, 'app': 's', 'title': 'Weather'},
        {'n': 0, 'app': 'm', 'title': ''},
      ]
    });
    expect([for (final c in w.of(const DuoApp('s', 'Safari'))) c.n], [4, 9]);
    expect(w.of(const DuoApp('m', 'Mail')), isEmpty);
    w.reset();
  });

  test('minimized windows on the card and in their row', () {
    const card = Size(289, 420);
    final (three, none) = duoSmallOnCard(3, card);
    expect((three.length, none), (3, 0));
    expect(three.last.bottom, 408);
    final (some, more) = duoSmallOnCard(12, card);
    expect(some.length + more, 12);
    expect(some.first.left >= 12 && some.last.right <= 277, true);
    const room = Rect.fromLTRB(16, 500, 450, 584);
    for (final n in [1, 4, 15]) {
      final row = duoSmallRow(n, 0.69, room);
      expect(row.length, n);
      expect(row.first.left >= 15.9 && row.last.right <= 450.1, true);
      expect(row.first.height <= 84.01, true);
    }
  });
}
