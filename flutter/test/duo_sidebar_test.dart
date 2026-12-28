import 'package:flutter_hbb/duo/duo_sidebar.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('a swipe from the left edge only brings the button in',
      (t) async {
    final s = DuoSidebar.instance;
    var asked = 0;
    s.sample = () => asked++;

    s.drag(20);
    s.drop(50); // slow and short
    s.drag(70);
    s.drop(-600); // thrown back
    s.drag(70);
    s.cancel();
    expect((s.parked, s.pull), (false, 0.0));

    s.drag(20);
    s.drop(700); // a flick
    expect((s.parked, s.pull, asked), (true, 1.0, 0));
    await t.pump(const Duration(milliseconds: 2300));
    // Not tapped: gone again, without changing its colour on the way.
    expect((s.parked, s.lit), (false, true));
    s.drag(5);
    expect(s.lit, false);
    s.cancel();

    s.drag(80);
    s.drop(0);
    s.toggle();
    expect((asked, s.parked), (1, false)); // it goes with the tap
    s.toggle(); // at once again: would undo the first
    expect(asked, 1);
    await t.pump(const Duration(seconds: 6));
  });

  test('the swipes only work where there is a sidebar', () {
    final s = DuoSidebar.instance..sample = () {};
    Map<String, dynamic> says(bool has, [bool? shown]) => {
          'type': 'sidebar-state',
          'app': 'x',
          'has': has,
          if (shown != null) 'shown': shown
        };
    expect((s.usable, s.hides), (true, false)); // it didn't say
    s.handle(says(true, true));
    expect((s.usable, s.hides), (true, true));
    s.handle(says(true, false));
    expect((s.usable, s.hides), (true, false));
    s.handle(says(true)); // "Toggle Sidebar"
    expect(s.hides, true);
    s.handle(says(false));
    expect((s.usable, s.hides), (false, false));
    s.reset();
    // The left edge itself is for the other swipe.
    expect([for (final x in [10, 40, 116, 200]) duoSidebarBack(x * 1.0, 466)],
        [false, true, true, false]);
  });
}
