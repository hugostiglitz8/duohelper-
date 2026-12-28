// AssistiveTouch switched by a shortcut (duo_assistive.dart). iOS and the
// Shortcuts app are played by the test; the Rust side only keeps options.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/duo/duo_assistive.dart';
import 'package:flutter_hbb/generated_bridge.dart' hide Display;
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_test/flutter_test.dart';

final _options = <String, String>{};

class _Options implements RustdeskImpl {
  @override
  dynamic noSuchMethod(Invocation i) {
    final name = '${i.memberName}', key = '${i.namedArguments[#key]}';
    if (name.contains('SetLocalOption')) {
      _options[key] = '${i.namedArguments[#value]}';
      return Future<void>.value();
    }
    if (name.contains('GetLocalOption')) return _options[key] ?? '';
    if (name.contains('translate')) return '${i.namedArguments[#name]}';
    if (name.contains('"is')) return false;
    return name.contains('Sync') || name.contains('et') ? '' : null;
  }
}

void main() {
  const native = MethodChannel('duo/monitor');
  final opened = <String>[];

  setUpAll(() async {
    platformFFI.setBindingForTesting(_Options());
    isTest = true;
    await initGlobalFFI();
  });

  setUp(() {
    _options.clear();
    opened.clear();
  });

  DuoAssistive make(WidgetTester t) {
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(native,
        (c) async {
      if (c.method == 'open') opened.add(c.arguments as String);
      return true;
    });
    final a = DuoAssistive(link: 'https://www.icloud.com/shortcuts/x');
    addTearDown(() {
      a.dispose();
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(native, null);
    });
    return a;
  }

  /// Which way the shortcut was run, each time.
  List<String> runs() =>
      [for (final u in opened) Uri.parse(u).queryParameters['text'] ?? u];

  void app(WidgetTester t, bool front) {
    for (final s in front
        ? const [AppLifecycleState.hidden, AppLifecycleState.inactive]
        : const [
            AppLifecycleState.inactive,
            AppLifecycleState.hidden,
            AppLifecycleState.paused
          ]) {
      t.binding.handleAppLifecycleStateChanged(s);
    }
    if (front) {
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    }
  }

  /// Shortcuts comes to the front, does it, and gives the user back.
  Future<void> shortcut(WidgetTester t, DuoAssistive a,
      {bool ok = true}) async {
    final u = Uri.parse(opened.last).queryParameters;
    app(t, false);
    await t.pump(const Duration(seconds: 1));
    app(t, true);
    a.answered(u[ok ? 'x-success' : 'x-error']!);
    await t.pump();
  }

  test('the address', () {
    final u = Uri.parse(duoAssistiveUrl(false));
    expect(u.scheme, 'shortcuts');
    expect(u.path, '/run-shortcut');
    expect(u.queryParameters, {
      'name': 'DuoDesk Mouse',
      'input': 'text',
      'text': 'off',
      'x-success': 'duodesk://assistive?did=off&how=done',
      'x-cancel': 'duodesk://assistive?did=off&how=cancel',
      'x-error': 'duodesk://assistive?did=off&how=error',
    });
    expect(duoAssistiveUrl(true), contains('name=DuoDesk%20Mouse&'));
  });

  testWidgets('on with a mouse at a monitor, off after unplugging', (t) async {
    final a = make(t)..choose(true);
    a.heard(monitor: true);
    a.heard(mouse: true);
    await t.pump(const Duration(minutes: 10));
    expect(runs(), []);

    a.heard(monitor: true, mouse: true);
    await t.pump(const Duration(seconds: 2));
    expect(runs(), ['on']);
    // iOS takes the monitor away meanwhile, and gives it back.
    a.heard(mouse: true);
    await shortcut(t, a);
    await t.pump(const Duration(seconds: 1));
    a.heard(monitor: true, mouse: true);
    await t.pump(const Duration(minutes: 10));
    a.heard(monitor: true, mouse: true, works: true);
    await t.pump(const Duration(minutes: 10));
    expect(runs(), ['on']);
    expect(_options['duo-assistive-on'], 'Y');

    a.heard(mouse: true);
    await t.pump(const Duration(seconds: 4));
    expect(runs(), ['on']); // the phone's own screen first
    await t.pump(const Duration(seconds: 3));
    expect(runs(), ['on', 'off']);
    await shortcut(t, a);
    await t.pump(const Duration(minutes: 10));
    expect(runs(), ['on', 'off']);
    expect(_options['duo-assistive-on'], '');
  });

  testWidgets('a monitor that is slow to come back', (t) async {
    final a = make(t)..choose(true);
    a.heard(monitor: true, mouse: true);
    await t.pump(const Duration(seconds: 2));
    a.heard(mouse: true);
    await shortcut(t, a);
    await t.pump(const Duration(seconds: 18));
    a.heard(monitor: true, mouse: true);
    await t.pump(const Duration(minutes: 10));
    expect(runs(), ['on']);
    // Unplugged during the run: it doesn't come back at all.
    a.run(false);
    await t.pump();
    await shortcut(t, a);
    await t.pump(const Duration(seconds: 6));
    expect(runs(), ['on', 'off', 'on']);
    a.heard(mouse: true);
    await shortcut(t, a);
    await t.pump(const Duration(seconds: 35));
    expect(runs(), ['on', 'off', 'on', 'off']);
    await shortcut(t, a);
    await t.pump(DuoAssistive.settle);
  });

  testWidgets('a mouse that sleeps for a moment changes nothing', (t) async {
    final a = make(t)..choose(true);
    a.heard(monitor: true, mouse: true);
    await t.pump(const Duration(seconds: 2));
    await shortcut(t, a);
    a.heard(monitor: true);
    await t.pump(const Duration(minutes: 3));
    a.heard(monitor: true, mouse: true);
    await t.pump(const Duration(minutes: 10));
    expect(runs(), ['on']);
    a.heard(monitor: true);
    await t.pump(const Duration(minutes: 6));
    expect(runs(), ['on', 'off']);
    await shortcut(t, a);
    await t.pump(DuoAssistive.settle);
  });

  testWidgets('only what DuoDesk switched on is switched off', (t) async {
    // It was on already: the mouse moves.
    final a = make(t)..choose(true);
    a.heard(monitor: true, mouse: true, works: true);
    a.heard();
    await t.pump(const Duration(minutes: 10));
    expect(runs(), []);
    // The user has it on for themselves.
    a.choose(false);
    a.heard(monitor: true, mouse: true);
    a.heard();
    await t.pump(const Duration(minutes: 10));
    expect(runs(), []);
    expect(_options['duo-assistive'], 'keep');
  });

  testWidgets('the choice can change while it is on', (t) async {
    final a = make(t)..choose(true);
    a.heard(monitor: true, mouse: true);
    await t.pump(const Duration(seconds: 2));
    await shortcut(t, a);
    a.choose(false);
    a.heard();
    await t.pump(const Duration(minutes: 10));
    expect(runs(), ['on']);
  });

  testWidgets('unplugged while another app is in front', (t) async {
    final a = make(t)..choose(true);
    a.heard(monitor: true, mouse: true);
    await t.pump(const Duration(seconds: 2));
    await shortcut(t, a);
    await t.pump(DuoAssistive.settle);
    app(t, false);
    a.heard();
    await t.pump(const Duration(minutes: 10));
    expect(runs(), ['on']); // iOS wouldn't open anything from there
    app(t, true);
    await t.pump(const Duration(seconds: 7));
    expect(runs(), ['on', 'off']);
    await shortcut(t, a);
    await t.pump(DuoAssistive.settle);
  });

  testWidgets('iOS ended the app before it was switched off', (t) async {
    _options.addAll({'duo-assistive': 'auto', 'duo-assistive-on': 'Y'});
    final a = make(t)..again();
    await t.pump(const Duration(seconds: 7));
    expect(runs(), ['off']);
    await shortcut(t, a);
    await t.pump(DuoAssistive.settle);
  });

  testWidgets('a shortcut that fails is not run again by itself', (t) async {
    final a = make(t)..choose(true);
    a.heard(monitor: true, mouse: true);
    await t.pump(const Duration(seconds: 2));
    // It was deleted: no answer at all.
    app(t, false);
    await t.pump(const Duration(seconds: 20));
    app(t, true);
    await t.pump(const Duration(seconds: 4));
    expect(a.failed, true);
    expect(_options['duo-assistive-on'], '');
    a.heard(mouse: true);
    a.heard(monitor: true, mouse: true);
    await t.pump(const Duration(minutes: 10));
    expect(runs(), ['on']);

    a.run(true); // the button
    await t.pump();
    expect(runs(), ['on', 'on']);
    await shortcut(t, a, ok: false);
    expect(a.failed, true);
    await t.pump(const Duration(minutes: 1));
  });

  testWidgets('an answer to something else is ignored', (t) async {
    final a = make(t)..choose(true);
    a.answered('duodesk://assistive?did=on&how=done');
    a.run(true);
    await t.pump();
    a.answered('duodesk://assistive?did=off&how=done');
    a.answered('duodesk://other');
    expect(a.busy, true);
    a.answered('duodesk://assistive?did=on&how=done&result=');
    expect(a.isOn, true);
    await t.pump(const Duration(minutes: 1));
    a.choose(false);
  });

  Future<void> page(WidgetTester t, Widget child) => t.pumpWidget(
      MaterialApp(home: Scaffold(body: SingleChildScrollView(child: child))));

  testWidgets('the pop-up and the switch', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(375, 700);
    addTearDown(t.view.reset);
    var settings = 0;
    final a = make(t);
    await page(t, DuoAssistiveSwitch(assistive: a, settings: () => settings++));
    bool on() => t.widget<Switch>(find.byType(Switch)).value;
    expect(on(), false);

    await t.tap(find.byType(Switch));
    await t.pumpAndSettle();
    await t.tap(find.text('Yes, never turn it off'));
    await t.pumpAndSettle();
    expect(on(), false);
    expect(_options['duo-assistive'], 'keep');

    await t.tap(find.byType(Switch));
    await t.pumpAndSettle();
    await t.tap(find.text('No, turn it on and off for me'));
    await t.pumpAndSettle();
    await t.tap(find.text('Add shortcut'));
    await t.tap(find.text('Open AssistiveTouch settings'));
    expect(opened, ['https://www.icloud.com/shortcuts/x']);
    expect(settings, 1);
    expect(a.auto, false); // not before Done
    await t.tap(find.text('Done'));
    await t.pumpAndSettle();
    expect(on(), true);

    await t.tap(find.byType(Switch));
    await t.pumpAndSettle();
    expect(on(), false);
  });

  testWidgets('without a shortcut nothing is offered', (t) async {
    final a = DuoAssistive(link: '');
    addTearDown(a.dispose);
    await page(t, DuoAssistiveSwitch(assistive: a, settings: () {}));
    expect(find.byType(Switch), findsNothing);
    a.choose(true);
    expect(a.auto, false);
  });
}
