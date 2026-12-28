import 'package:flutter_hbb/duo/duo_actions.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('one tap or two', (t) async {
    final out = <int>[];
    final d = DuoTaps()
      ..single = (() => out.add(1))
      ..double = (() => out.add(2));
    void tap() {
      d.down();
      d.tap();
    }

    tap();
    await t.pump(const Duration(milliseconds: 190));
    expect(out, isEmpty);
    await t.pump(const Duration(milliseconds: 20));
    expect(out, [1]);
    tap();
    await t.pump(const Duration(milliseconds: 150));
    tap();
    await t.pump(const Duration(seconds: 1));
    expect(out, [1, 2]);
    // The second became a hold.
    tap();
    await t.pump(const Duration(milliseconds: 100));
    d.down();
    d.cancel();
    await t.pump(const Duration(seconds: 1));
    expect(out, [1, 2, 1]);
    // Nothing to wait for.
    d.double = null;
    tap();
    expect(out, [1, 2, 1, 1]);
  });
}
