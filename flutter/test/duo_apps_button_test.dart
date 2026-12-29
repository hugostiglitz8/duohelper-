import 'package:flutter/widgets.dart';
import 'package:flutter_hbb/duo/duo_apps.dart';
import 'package:flutter_hbb/duo/duo_apps_button.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  DuoAppsColumn open(int n, {double top = 400}) => DuoAppsColumn(
      [for (var i = 0; i < n; i++) DuoApp('$i', 'App $i')],
      Rect.fromLTWH(394, top, 44, 40),
      const Size(466, 678),
      66);

  test('icons beside the button, the App Library under them', () {
    final c = open(4);
    expect(c.rect(0).center.dy, 420);
    expect(c.rect(1).center.dy, 354);
    expect(c.rect(0).right, lessThan(c.button.left));
    for (var i = 0; i < 4; i++) {
      expect(c.hit(c.rect(i).center), i);
    }
    expect(c.hit(c.libraryAt), DuoAppsColumn.library);
    expect(c.hit(const Offset(60, 300)), null);
  });

  test('all of it on the screen, however low the button is', () {
    for (final n in [1, 5, 30]) {
      for (final top in [180.0, 420.0, 620.0]) {
        final c = open(n, top: top);
        expect(c.libraryAt.dy + DuoAppsColumn.round / 2, lessThan(678));
        expect(c.rect(0).bottom, lessThan(c.libraryAt.dy));
        // The last one can be reached.
        c.column.scroll = c.column.maxScroll;
        expect(c.rect(n - 1).top, greaterThan(0));
      }
    }
  });

  test('a held finger picks, one that did not move does not', () {
    final c = open(6);
    expect(c.picked, null);
    c
      ..moved = true
      ..y = c.rect(2).center.dy;
    expect(c.picked, 2);
    c.y = c.libraryAt.dy;
    expect(c.picked, DuoAppsColumn.library);
  });

  test('from as low as the App Library only a finger going down means it', () {
    final c = open(6, top: 600)
      ..from = 620
      ..moved = true
      ..y = 610;
    expect(c.picked, 0);
    c.y = 632;
    expect(c.picked, DuoAppsColumn.library);
  });

  test('the App Library scrolls along with the apps', () {
    final c = open(30);
    final between = c.libraryAt.dy - c.rect(0).center.dy;
    c.column.scroll = 200;
    expect(c.libraryAt.dy - c.rect(0).center.dy, between);
  });

  test('one that quit is gone from it', () {
    final c = open(3)..only(const [DuoApp('0', 'App 0'), DuoApp('2', 'App 2')]);
    expect([for (final a in c.apps) a.id], ['0', '2']);
    expect(c.column.n, 2);
  });
}
