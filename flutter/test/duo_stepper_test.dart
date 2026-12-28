import 'package:flutter/material.dart';
import 'package:flutter_hbb/duo/duo_gestures.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('plus and minus, and hold to keep going', (t) async {
    var v = 100;
    await t.pumpWidget(MaterialApp(
        home: Material(
            child: StatefulBuilder(
                builder: (_, set) => DuoStepper(
                    title: 'Hold until ready to drag',
                    value: '$v ms',
                    onStep: (n) => set(() => v += n * 10))))));
    await t.tap(find.byIcon(Icons.add));
    await t.pump();
    expect(find.text('110 ms'), findsOneWidget);
    await t.tap(find.byIcon(Icons.remove));
    await t.tap(find.byIcon(Icons.remove));
    await t.pump();
    expect(find.text('90 ms'), findsOneWidget);
    final g = await t.startGesture(t.getCenter(find.byIcon(Icons.add)));
    await t.pump(const Duration(milliseconds: 600));
    await t.pump(const Duration(milliseconds: 900));
    await g.up();
    await t.pump();
    final after = v;
    expect(after, greaterThan(150));
    await t.pump(const Duration(seconds: 1));
    expect(v, after);
  });
}
