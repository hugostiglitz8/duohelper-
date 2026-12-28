import 'package:flutter/material.dart';
import 'package:flutter_hbb/duo/duo_hd.dart';
import 'package:flutter_hbb/duo/duo_hifi_settings.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Map<String, String> kept;
  late int sent;
  late DuoHd hd;

  Future<void> show(WidgetTester t, {double width = 390}) async {
    t.view.physicalSize = Size(width, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: SingleChildScrollView(
                child: DuoHifiSettings(
                    hd: hd,
                    get: (key) => kept[key] ?? '',
                    set: (key, value) async => kept[key] = value)))));
  }

  Finder chip(String key) => find.byKey(ValueKey(key));
  bool on(WidgetTester t, String key) =>
      t.widget<ChoiceChip>(chip(key)).selected;

  setUp(() {
    kept = {};
    sent = 0;
    hd = DuoHd(
        send: (on, _, __) => sent += on ? 1 : 0,
        shown: () => (display: 0, width: 3024, height: 1890),
        setUpWifi: () {},
        sayInView: (_) {},
        session: ChangeNotifier());
  });

  testWidgets('Automatic until something is picked', (t) async {
    kept['duo-hifi-size'] = 'huge'; // of some other version
    await show(t);
    for (final s in DuoHifiSetting.values) {
      expect(on(t, '${s.option} '), true, reason: s.title);
    }
    await t.tap(chip('duo-hifi-rate 60'));
    await t.pump(const Duration(seconds: 1));
    expect(kept['duo-hifi-rate'], '60');
    expect(on(t, 'duo-hifi-rate 60'), true);
    expect(on(t, 'duo-hifi-rate '), false);
    // HiFi is off, and stays off.
    expect(sent, 0);
    await t.tap(chip('duo-hifi-rate '));
    await t.pump(const Duration(seconds: 1));
    expect(kept['duo-hifi-rate'], '');
  });

  testWidgets('several taps begin HiFi again once', (t) async {
    hd.start();
    hd.eventForTest('on');
    hd.eventForTest('plan', '3024 1890 60 54644 slow');
    await show(t);
    expect(find.textContaining('3024 x 1890, 60 pictures a second'),
        findsOneWidget);
    expect(find.textContaining("couldn't keep up"), findsOneWidget);
    await t.tap(chip('duo-hifi-size 75'));
    await t.pump(const Duration(milliseconds: 300));
    await t.tap(chip('duo-hifi-quality low'));
    await t.pump(const Duration(milliseconds: 300));
    expect(sent, 1);
    await t.pump(const Duration(seconds: 1));
    expect(sent, 2);
    expect(kept, {'duo-hifi-size': '75', 'duo-hifi-quality': 'low'});
    await t.pump(const Duration(seconds: 11));
  });

  testWidgets('fits on a small phone', (t) async {
    await show(t, width: 260);
    expect(t.takeException(), null);
  });
}
