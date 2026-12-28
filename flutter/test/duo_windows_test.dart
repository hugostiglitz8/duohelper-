import 'package:flutter_hbb/duo/duo_apps.dart';
import 'package:flutter_hbb/duo/duo_windows.dart';
import 'package:flutter_hbb/duo/duo_windows_button.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const safari = DuoApp('s', 'Safari'), finder = DuoApp('f', 'Finder');
  const mail = DuoApp('m', 'Mail');
  Map<String, dynamic> list(List<(int, String, String)> w) => {
        'type': 'windows',
        'windows': [
          for (final (n, app, title) in w) {'n': n, 'app': app, 'title': title}
        ]
      };
  List<String> keys(List<DuoApp> apps) =>
      [for (final c in DuoWindows.instance.cards(apps)) c.key];

  test('a card for every window, in the order they were used', () {
    final w = DuoWindows.instance;
    // A helper that can't list windows: one card per app.
    expect(keys([safari, finder]), ['s', 'f']);

    w.sample = true;
    w.handle(list([
      (7, 's', 'Apple'),
      (3, 'f', 'Downloads'),
      (9, 's', 'Weather'),
      (0, 'x', ''),
    ]));
    // Not for an app that has quit; one that opened since comes last.
    expect(keys([finder, safari, mail]), ['7', '3', '9', 'm']);

    // An app without a window has no card.
    w.handle(list([(7, 's', 'Apple'), (0, 'f', ''), (9, 's', 'Weather')]));
    expect(keys([finder, safari]), ['7', '9']);
    w.handle(list([(7, 's', 'Apple'), (3, 'f', 'Downloads'), (9, 's', 'W')]));

    // Closing one leaves the app's other window.
    w.close(w.cards([safari, finder]).first);
    expect(keys([finder, safari]), ['3', '9']);
    w.reset();
  });

  test('the windows button goes around the windows of the app in front', () {
    final w = DuoWindows.instance..reset();
    w.sample = true;
    DuoAppsLink.instance.front = 's';
    Map<String, dynamic> front(int n, List<int> all) => {
          'type': 'front-windows',
          'app': 's',
          'front': n,
          'windows': [
            for (final i in all) {'n': i, 'title': 'w$i'}
          ]
        };
    w.handle(front(4, [4]));
    expect(w.showButton, false);
    w.handle(front(5, [4, 5, 9]));
    expect(w.showButton, true);
    w.activate(w.nextUp!);
    expect(w.front, 9);
    w.activate(w.nextUp!); // before the computer has answered the first
    w.handle(front(9, [4, 5, 9])); // the answer to the first
    expect(w.front, 4);
    w.handle(front(0, [5, 9])); // that one was closed
    expect(w.front, 0);
    DuoAppsLink.instance.front = 'f';
    expect(w.showButton, false);
    w.reset();
  });

  test('the column starts beside the button, and the finger finds each one',
      () {
    final c = DuoWindowColumn(n: 3, base: 600, top: 12, pitch: 100);
    expect([for (var i = 0; i < 3; i++) c.middle(i)], [600, 500, 400]);
    expect([for (var i = 0; i < 3; i++) c.at(c.middle(i))], [0, 1, 2]);
    expect(c.scale(1, 500), greaterThan(c.scale(0, 500)));
    expect((c.at(-50), c.at(5000)), (2, 0));
    c.run(20, 5); // all in view: nothing to scroll
    expect(c.scroll, 0);
  });

  test('beside the button, lower only if there is no room above', () {
    expect(duoColumnBase(560, 12, 104, 12, 678), 560);
    expect(duoColumnBase(670, 3, 104, 12, 678), 622); // all in view
    expect(duoColumnBase(237, 3, 124, 12, 669), 322);
    expect(duoColumnBase(237, 9, 124, 12, 669), 446);
  });

  test('more windows than fit come down further up, and go back', () {
    final c = DuoWindowColumn(n: 12, base: 600, top: 12, pitch: 100);
    c.run(400, 5); // two windows above the button
    expect(c.scroll, 0);
    expect(c.speed(300), inExclusiveRange(0, 60)); // starts here, slowly
    expect(c.speed(20), greaterThan(3 * c.speed(200)));
    c.run(20, 60);
    expect(c.middle(11), 62); // the last one all in view
    expect(c.at(20), 11);
    c.run(600, 60);
    expect(c.scroll, 0);
  });
}
