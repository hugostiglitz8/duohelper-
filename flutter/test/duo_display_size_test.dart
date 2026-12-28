import 'package:flutter/widgets.dart';
import 'package:flutter_hbb/duo/duo_display_size.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('three sizes, open and closed', (t) async {
    void phone(double w, double h) {
      t.view.devicePixelRatio = 3;
      t.view.physicalSize = Size(w, h);
    }

    addTearDown(t.view.reset);
    String size(Size area, Size phone, DuoDisplaySize s) {
      final k = duoPointSize(area, phone, s);
      return '${(area.width / k).floor()}x${(area.height / k).floor()}';
    }

    const open = Size(2007, 2853), closed = Size(1398, 2034);
    phone(2007, 2853);
    expect([for (final s in DuoDisplaySize.values) size(open, open, s)],
        ['669x951', '836x1188', '1003x1426']);
    expect(size(open.flipped, open.flipped, DuoDisplaySize.more), '1426x1003');
    phone(1398, 2034);
    const rail = Size(1152, 2034); // as in Yosei
    expect([for (final s in DuoDisplaySize.values) size(rail, closed, s)],
        ['600x1059', '700x1235', '800x1412']);
  });
}
