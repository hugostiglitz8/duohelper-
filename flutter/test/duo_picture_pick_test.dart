import 'package:flutter/material.dart';
import 'package:flutter_hbb/duo/duo_picture.dart';
import 'package:flutter_hbb/duo/duo_picture_pick.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const normal = DuoPictureMode.normal, hd = DuoPictureMode.hd;
  const hifi = DuoPictureMode.hifi;
  late List<DuoPictureMode> picked;
  late bool mobile;

  Future<void> show(WidgetTester t) async {
    picked = [];
    await t.pumpWidget(MaterialApp(
        home: Material(
            child: DuoPicturePick(
                picks: const [normal, hd, hifi],
                mode: normal,
                onPick: picked.add,
                mobileData: () async => mobile))));
    await t.pump();
  }

  Future<void> tap(WidgetTester t, String text) async {
    await t.tap(find.text(text));
    await t.pumpAndSettle();
  }

  testWidgets('on Wi-Fi all of them, without a question', (t) async {
    mobile = false;
    await show(t);
    await tap(t, 'HD');
    await tap(t, 'HiFi');
    expect(picked, [hd, hifi]);
    expect(find.text('(Wi-Fi only)'), findsNothing);
  });

  testWidgets('on mobile data HD asks first', (t) async {
    mobile = true;
    await show(t);
    await tap(t, 'HD');
    expect(find.text('Use HD on cellular?'), findsOneWidget);
    await tap(t, 'Cancel');
    expect(picked, isEmpty);
    await tap(t, 'HD');
    await tap(t, 'Use HD');
    expect(picked, [hd]);
    await tap(t, 'Normal');
    expect(find.text('Use HD on cellular?'), findsNothing);
  });

  testWidgets('on mobile data HiFi is off, until there is Wi-Fi', (t) async {
    mobile = true;
    await show(t);
    expect(find.text('(Wi-Fi only)'), findsOneWidget);
    await tap(t, 'HiFi');
    expect(picked, isEmpty);
    mobile = false;
    await t.pump(const Duration(seconds: 2));
    await t.pump();
    expect(find.text('(Wi-Fi only)'), findsNothing);
    await tap(t, 'HiFi');
    expect(picked, [hifi]);
  });

  testWidgets('Wi-Fi went away just before the tap', (t) async {
    mobile = false;
    await show(t);
    mobile = true;
    await tap(t, 'HiFi');
    expect(picked, isEmpty);
  });
}
