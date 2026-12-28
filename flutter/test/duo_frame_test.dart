import 'package:flutter/widgets.dart';
import 'package:flutter_hbb/duo/duo_apps.dart';
import 'package:flutter_hbb/duo/duo_frame.dart';
import 'package:flutter_hbb/duo/duo_windows.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('a small window in front: what is behind it is blurred',
      (t) async {
    addTearDown(t.view.reset);
    t.view.devicePixelRatio = 3;
    t.view.physicalSize = const Size(1398, 2034); // folded
    final f = DuoFrame.instance;
    DuoWindows.instance.frontApp = DuoAppsLink.instance.front = 's';
    Map<String, dynamic> frame(bool behind) => {
          'type': 'front-frame',
          'n': 12,
          'at': [0.1, 0.2, 0.5, 0.4],
          'clear': [
            [0.1, 0.2, 0.5, 0.4],
            [0, 0, 1, 0.1]
          ],
          'behind': behind,
          'lights': [0.12, 0.21, 0.08, 0.02],
          'can': ['close'],
        };
    expect(f.handle(frame(true)), true);
    expect((f.blurs, f.clear.length), (true, 2));
    t.view.physicalSize = const Size(2007, 2853);
    expect(f.blurs, false); // unfolded, the windows are side by side
    t.view.physicalSize = const Size(1398, 2034);
    final on = DuoFrame.on(f.at!, const Rect.fromLTWH(10, 0, 100, 200));
    expect([on.left, on.top, on.width, on.height].map((d) => d.round()),
        [20, 40, 50, 80]);
    f.handle(frame(false)); // only the desktop
    expect(f.blurs, false);
    f.handle(frame(true));
    DuoAppsLink.instance.front = 'x'; // picked another app
    expect(f.blurs, false);
    f.handle({'type': 'front-frame', 'n': 0});
    expect((f.at, f.known), (null, false));
  });
}
