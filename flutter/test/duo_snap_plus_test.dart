import 'package:flutter/material.dart';
import 'package:flutter_hbb/duo/duo_split.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('the + is a button', (t) async {
    var n = 0;
    await t.pumpWidget(MaterialApp(
        home: Center(
            child: SizedBox(
                width: 72, height: 72, child: DuoSnapPlus(onTap: () => n++)))));
    await t.tap(find.bySemanticsLabel('Snap another window'));
    expect(n, 1);
    expect(t.takeException(), null);
  });
}
