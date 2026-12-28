import 'package:flutter/cupertino.dart';
import 'package:flutter_hbb/duo/duo_asks.dart';
import 'package:flutter_hbb/duo/duo_pan.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a window too big for the screen goes to its ends, without a gap', () {
    expect(duoPanned(0, 1, -0.2), 0); // it fits
    expect(duoPanned(0.1, 0.5, -0.2), 0.1);
    expect(duoPanned(0, 1.5, -0.2), closeTo(-0.2, 1e-9));
    expect(duoPanned(-0.4, 1.5, -0.2), -0.5);
    expect(duoPanned(-0.1, 1.5, 0.3), 0);
    // In the middle of the screen, cut off at the bottom.
    expect(duoPanned(0.1, 1.2, 0.2), 0.1);
    expect(duoPanned(0.1, 1.2, -0.5), closeTo(-0.2, 1e-9));
  });

  test('a question from the computer', () {
    final a = DuoAsk.of(const {
      'app': 'com.apple.TextEdit',
      'name': 'TextEdit',
      'text': ['Do you want to keep this new document “Untitled”?'],
      'buttons': ['Delete', 'Cancel', 'Save'],
      'form': true,
    });
    expect(a.inOrder, ['Save', 'Delete', 'Cancel']);
    expect([for (final b in a.inOrder) a.shows(b)], [true, false, false]);
    expect(DuoAsk.loses("Don’t Save"), true);
  });

  testWidgets('its buttons', (t) async {
    final got = <String>[];
    await t.pumpWidget(CupertinoApp(
        home: DuoAskBox(
            const DuoAsk('a', 'Pages', ['Save the changes?'],
                ["Don't Save", 'Cancel', 'Save']),
            got.add)));
    for (final b in ['Save', "Don't Save", 'Cancel']) {
      await t.tap(find.text(b));
    }
    expect(got, ['Save', "Don't Save", 'Cancel']);
  });
}
