// The remote's screen (duo_remote.dart) at the phone's real sizes: nothing may
// overflow, and there is always a trackpad worth the name. The Rust side is a
// stand-in that answers nothing.
//
// Pictures of all of them, for looking at:
//   DUO_SHOTS=/some/folder flutter test --update-goldens test/duo_remote_layout_test.dart

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/duo/duo_gestures.dart';
import 'package:flutter_hbb/duo/duo_keyboard.dart';
import 'package:flutter_hbb/duo/duo_keypad.dart';
import 'package:flutter_hbb/duo/duo_laptop.dart';
import 'package:flutter_hbb/duo/duo_remote.dart';
import 'package:flutter_hbb/duo/duo_remote_link.dart';
import 'package:flutter_hbb/generated_bridge.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_test/flutter_test.dart';

class _NoRust implements RustdeskImpl {
  @override
  dynamic noSuchMethod(Invocation i) {
    final name = '${i.memberName}';
    if (name.contains('translate')) return '${i.namedArguments[#name]}';
    if (name.contains('"is')) return false;
    if ('${i.namedArguments[#key]}'.contains('awake')) return 'N'; // a plugin
    return name.contains('Sync') || name.contains('et') ? '' : null;
  }
}

const _closed = Size(466, 678), _open = Size(669, 951);
final _shots = Platform.environment['DUO_SHOTS'];

Future<void> _fonts() async {
  final flutter = Platform.environment['FLUTTER_ROOT'];
  final dir = '$flutter/bin/cache/artifacts/material_fonts';
  const mac = '/System/Library/Fonts/SFNS.ttf';
  for (final (family, file) in [
    ('MaterialIcons', '$dir/MaterialIcons-Regular.otf'),
    for (final f in ['CupertinoSystemText', 'CupertinoSystemDisplay'])
      (f, File(mac).existsSync() ? mac : '$dir/Roboto-Regular.ttf'),
  ]) {
    final bytes = File(file).readAsBytesSync();
    await (FontLoader(family)
          ..addFont(Future.value(ByteData.sublistView(bytes))))
        .load();
  }
}

void main() {
  setUpAll(() async {
    platformFFI.setBindingForTesting(_NoRust());
    isTest = true;
    await initGlobalFFI();
    if (_shots != null) await _fonts();
  });

  Future<void> show(
      WidgetTester t, String name, Size size, DuoRemotePanel? panel, double pad,
      {double keyboard = 0, Rect? fold, bool wide = false}) async {
    addTearDown(t.view.reset);
    addTearDown(() {
      duoFoldChanged(null);
      duoLaptop.value = null;
      duoKeypad.value = null;
    });
    t.view.devicePixelRatio = 3;
    t.view.physicalSize = size * 3;
    // About what iOS keeps for itself.
    t.view.viewPadding = wide
        ? const FakeViewPadding(left: 62 * 3, right: 62 * 3, bottom: 21 * 3)
        : const FakeViewPadding(top: 62 * 3, bottom: 34 * 3);
    t.view.padding = t.view.viewPadding;
    t.view.viewInsets = FakeViewPadding(bottom: keyboard * 3);
    if (fold != null) {
      duoFoldChanged(fold);
      duoLaptop.value = DuoLaptopSplit(fold.top, fold.bottom);
    }
    final link = DuoRemoteLink('', directPort: 0);
    await t.pumpWidget(MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: ThemeData(platform: TargetPlatform.iOS),
        home: DuoRemotePage(link: link, panel: panel)));
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    expect(t.takeException(), isNull);

    // Of its two, the lower one only where it is of use.
    final pads = find.byType(DuoGestureRegion);
    final screen = Offset.zero & size;
    for (var i = 0; i < pads.evaluate().length; i++) {
      final r = t.getRect(pads.at(i));
      expect(screen.contains(r.topLeft), true, reason: '$name: $r');
      expect(r.bottom, lessThanOrEqualTo(size.height - keyboard));
      expect(r.height, greaterThanOrEqualTo(60), reason: name);
    }
    final first = t.getRect(pads.first);
    debugPrint(
        '$name: trackpad ${first.width.round()}x${first.height.round()}');
    expect(first.height, greaterThanOrEqualTo(pad), reason: name);

    if (_shots != null) {
      await expectLater(
          find.byType(MaterialApp), matchesGoldenFile('$_shots/$name.png'));
    }
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 1));
  }

  for (final (p, pad, keys) in const [
    (null, 300.0, 0.0),
    (DuoRemotePanel.arrows, 180.0, 0.0),
    (DuoRemotePanel.numbers, 100.0, 0.0),
    (DuoRemotePanel.iPhone, 130.0, 310.0),
  ]) {
    testWidgets('closed, ${p?.name}', (t) async {
      await show(t, 'closed-${p?.name ?? 'plain'}', _closed, p, pad,
          keyboard: keys);
    });
  }

  for (final (p, keys) in const [
    (DuoRemotePanel.laptop, 0.0),
    (DuoRemotePanel.arrows, 0.0),
    (DuoRemotePanel.numbers, 0.0),
    (DuoRemotePanel.iPhone, 390.0),
  ]) {
    testWidgets('open, ${p.name}', (t) async {
      await show(t, 'open-${p.name}', _open, p, 250, keyboard: keys);
    });
    testWidgets('open on its side, ${p.name}', (t) async {
      await show(t, 'open-side-${p.name}', _open.flipped, p, 140,
          keyboard: keys * 0.9, wide: true);
    });
    testWidgets('half folded, ${p.name}', (t) async {
      await show(t, 'half-${p.name}', _open, p, 200,
          keyboard: keys, fold: const Rect.fromLTWH(0, 455.5, 669, 40));
    });
  }

  for (final p in [null, DuoRemotePanel.numbers, DuoRemotePanel.iPhone]) {
    testWidgets('closed on its side, ${p?.name}', (t) async {
      await show(t, 'closed-side-${p?.name ?? 'plain'}', _closed.flipped, p, 60,
          keyboard: p == DuoRemotePanel.iPhone ? 230 : 0, wide: true);
    });
  }

  for (final (p, stays) in const [
    (DuoRemotePanel.arrows, DuoKeypad.arrows),
    (DuoRemotePanel.iPhone, null), // the Mac keyboard instead
  ]) {
    testWidgets('folded halfway with ${p.name}', (t) async {
      addTearDown(t.view.reset);
      t.view.devicePixelRatio = 3;
      t.view.physicalSize = _open * 3;
      await t.pumpWidget(MaterialApp(
          home:
              DuoRemotePage(link: DuoRemoteLink('', directPort: 0), panel: p)));
      await t.pump();
      // As duoLaptopCheck does it on an iPhone.
      duoLaptop.value = const DuoLaptopSplit(455, 496);
      duoKeypad.value = null;
      DuoKeyboardHooks.close?.call();
      await t.pump();
      await t.pump(const Duration(seconds: 1));
      expect(duoKeypad.value, stays);
      expect(find.byType(DuoLaptopKeyboard),
          stays == null ? findsOneWidget : findsNothing);
      await t.pumpWidget(const SizedBox());
      duoLaptop.value = null;
    });
  }

  testWidgets('fingers on the trackpad and the keys', (t) async {
    addTearDown(t.view.reset);
    t.view.devicePixelRatio = 3;
    t.view.physicalSize = _closed * 3;
    final sent = <Map<String, dynamic>>[];
    final link = DuoRemoteLink('', directPort: 0)..sent = sent.add;
    await t.pumpWidget(MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: ThemeData(platform: TargetPlatform.iOS),
        home: DuoRemotePage(link: link)));
    await t.pump();
    Finder key(String l) => find
        .byWidgetPredicate((w) => w is Semantics && w.properties.label == l);
    Future<List<Map<String, dynamic>>> tap(Finder f) async {
      sent.clear();
      await t.tap(f);
      await t.pump();
      await t.pump(const Duration(milliseconds: 600)); // keypads slide
      await t.pump();
      return [...sent];
    }

    // One finger moves, all of it to the right.
    final pad = t.getCenter(find.byType(DuoGestureRegion).first);
    await t.timedDragFrom(
        pad, const Offset(100, 0), const Duration(milliseconds: 300));
    await t.pump(const Duration(milliseconds: 600));
    expect(sent, isNotEmpty);
    expect(sent.every((m) => m['k'] == 'move'), true, reason: '$sent');
    expect(sent.fold<num>(0, (a, m) => a + (m['x'] as num)), greaterThan(80));

    expect((await tap(find.byType(DuoGestureRegion).first)).single,
        {'cmd': 'input', 'k': 'click', 'b': 0});
    expect((await tap(key('Escape'))).single['key'], 'VK_ESCAPE');
    expect((await tap(key('Play or pause'))).single['k'], 'media');
    expect((await tap(key('Paste'))).single, {
      'cmd': 'input',
      'k': 'key',
      'held': ['cmd'],
      'key': 'VK_V'
    });

    // The microphone: iOS's side is a stand-in.
    const ios = MethodChannel('duo/mic');
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        ios, (c) async => c.method == 'start' ? 'on' : null);
    expect((await tap(key('Microphone'))).single, {'cmd': 'mic', 'on': true});
    expect(find.byIcon(Icons.mic), findsOneWidget);
    if (_shots != null) {
      await expectLater(find.byType(MaterialApp),
          matchesGoldenFile('$_shots/closed-microphone-on.png'));
    }
    expect((await tap(key('Microphone'))).single, {'cmd': 'mic', 'on': false});
    expect(find.byIcon(Icons.mic_none), findsOneWidget);

    // A modifier stays on for the keypad below, until it is tapped again.
    await tap(key('Arrow keys'));
    await tap(key('Option'));
    expect((await tap(key('Left'))).single, {
      'cmd': 'input',
      'k': 'key',
      'held': ['alt'],
      'key': 'VK_LEFT'
    });
    await tap(key('Option'));
    expect((await tap(key('Left'))).single,
        {'cmd': 'input', 'k': 'key', 'key': 'VK_LEFT'});

    // The iPhone's keyboard in its place, and what it types.
    await tap(key('iPhone keyboard'));
    expect(key('Left'), findsNothing);
    sent.clear();
    final ones = t.widget<TextField>(find.byType(TextField)).controller!.text;
    await t.enterText(find.byType(TextField), '${ones}h');
    await t.enterText(find.byType(TextField), '${ones}hi');
    await t.enterText(find.byType(TextField), '${ones}h');
    expect(
        [for (final m in sent) m['text'] ?? m['key']], ['h', 'i', 'VK_BACK']);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 1));
  });
}
