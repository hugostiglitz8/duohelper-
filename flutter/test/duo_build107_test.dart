import 'package:flutter/material.dart';
import 'package:flutter_hbb/duo/duo_apps.dart';
import 'package:flutter_hbb/duo/duo_lights.dart';
import 'package:flutter_hbb/duo/duo_pointer_show.dart';
import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_test/flutter_test.dart';

class _NoFfi extends Fake implements FFI {}

void main() {
  const screen = Size(700, 1018);

  test('a finger beside the lights still means the nearest', () {
    final p =
        DuoLightsPlace.row(const Rect.fromLTWH(60, 200, 54, 14), screen, 4);
    expect(p.near(p.centers[1] + const Offset(6, 40)), 1);
    expect(p.near(p.centers[3] + const Offset(40, 0)), 3);
    expect(p.near(p.centers[1] + const Offset(0, 80)), null);
    // Quit: under the row, over it at the bottom.
    expect(p.quit(screen, 200).top, greaterThan(p.centers.first.dy + 21));
    final low =
        DuoLightsPlace.row(const Rect.fromLTWH(60, 990, 54, 14), screen, 4);
    expect(low.quit(screen, 200).bottom, lessThan(low.centers.first.dy - 21));
    // Left of the side rail's column.
    final col = DuoLightsPlace(
        Rect.fromCenter(center: const Offset(670, 400), width: 48, height: 50),
        screen,
        3);
    expect(col.quit(screen, 200).right, lessThan(col.centers.first.dx - 21));
  });

  testWidgets('red held asks about quitting, and closes nothing', (t) async {
    final link = DuoAppsLink.instance;
    link
      ..apps = const [DuoApp('com.apple.Safari', 'Safari')]
      ..front = 'com.apple.Safari'
      ..features = {'quit'};
    addTearDown(() => link
      ..apps = []
      ..front = ''
      ..features = {});
    await t.pumpWidget(MaterialApp(
        home: Align(
            alignment: Alignment.centerRight,
            child: DuoWindowButton(
                ffi: _NoFfi(), child: const SizedBox(width: 48, height: 50)))));
    final button = t.getCenter(find.byType(DuoWindowButton));
    await t.tapAt(button);
    await t.pump();
    await t.pump(const Duration(milliseconds: 200));
    final red = t.getCenter(find.byType(DuoLightCircle).first);
    final g = await t.startGesture(red);
    await t.pump(const Duration(milliseconds: 600));
    await t.pump();
    expect(find.text('Quit Safari'), findsOneWidget);
    await g.up();
    await t.pump();
    expect(find.text('Quit Safari'), findsOneWidget); // waits for an answer
    await t.tapAt(const Offset(20, 20));
    await t.pump();
    expect(find.byType(DuoLightCircle), findsNothing);
    // Slid there from the button in one go.
    final s = await t.startGesture(button);
    await t.pump();
    await s.moveTo(red);
    await t.pump(); // the lights come up only now
    await t.pump(const Duration(milliseconds: 600));
    await s.up();
    await t.pump();
    expect(find.text('Quit Safari'), findsOneWidget);
    await t.tapAt(const Offset(20, 20));
    await t.pump();
  });

  test('where the pointer shows itself', () {
    expect(duoPointerHome(const Size(466, 678), 0), const Offset(233, 169.5));
    expect(duoPointerHome(const Size(466, 678), 278), const Offset(233, 100));
  });
}
