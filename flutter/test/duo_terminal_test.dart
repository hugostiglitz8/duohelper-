// The terminal page, with made-up answers of a computer. DUO_SHOTS=<existing
// folder> also draws pictures of it.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/duo/duo_rail.dart';
import 'package:flutter_hbb/duo/duo_terminal.dart';
import 'package:flutter_hbb/duo/duo_terminal_commands.dart';
import 'package:flutter_hbb/duo/duo_terminal_model.dart';
import 'package:flutter_hbb/generated_bridge.dart';
import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_hbb/models/peer_model.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uuid/uuid.dart';
import 'package:xterm/xterm.dart';

final sent = <(int, String)>[], opened = <int>[], closed = <int>[];
bool keeps = false;
String size = ''; // the saved text size
Completer<void>? closing; // Rust is still busy with it

class _Rust implements RustdeskImpl {
  @override
  dynamic noSuchMethod(Invocation i) {
    final name = '${i.memberName}', a = i.namedArguments;
    if (name.contains('translate')) return '${a[#name]}';
    if (name.contains('sessionSendTerminalInput')) {
      sent.add((a[#terminalId] as int, a[#data] as String));
      return Future<void>.value();
    }
    if (name.contains('sessionOpenTerminal')) {
      opened.add(a[#terminalId] as int);
      return Future<void>.value();
    }
    if (name.contains('sessionCloseTerminal')) {
      closed.add(a[#terminalId] as int);
      return Future<void>.value();
    }
    if (name.contains('sessionToggleOption')) {
      expectSync(a[#value], kOptionTerminalPersistent);
      keeps = !keeps;
      return Future<void>.value();
    }
    if (name.contains('sessionGetToggleOptionSync')) return keeps;
    if (name.contains('sessionClose"') && closing != null) {
      return closing!.future;
    }
    if (name.contains('mainHandleRelayId')) {
      return Future<String>.value('${a[#id]}');
    }
    if (name.contains('mainGetLocalOption') &&
        a[#key] == kDuoOptionTerminalSize) return size;
    if (name.contains('mainSetLocalOption') &&
        a[#key] == kDuoOptionTerminalSize) {
      size = '${a[#value]}';
    }
    if (name.contains('"is')) return false;
    if (RegExp('Set|Resize|sessionClose|queryOnlines').hasMatch(name)) {
      return Future<void>.value();
    }
    return name.contains('Sync') || name.contains('et') ? '' : null;
  }
}

late FFI linux; // the second computer

void answer(int id, String type,
        [Map<String, dynamic> more = const {}, FFI? from]) =>
    (from ?? gFFI).routeTerminalResponse({
      'type': type,
      'terminal_id': id,
      if (type == 'opened') 'success': true,
      ...more
    });
void say(int id, String text) =>
    answer(id, 'data', {'data': base64Encode(utf8.encode(text))});

final _shots = Platform.environment['DUO_SHOTS'];

Future<void> _fonts() async {
  final dir =
      '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts';
  for (final (family, file) in [
    ('Roboto', '$dir/Roboto-Regular.ttf'),
    ('Signs', '/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf'),
    ('MaterialIcons', '$dir/MaterialIcons-Regular.otf'),
    (
      'monospace',
      Platform.environment['DUO_MONO'] ??
          '/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf'
    ),
  ]) {
    final bytes = File(file).readAsBytesSync();
    await (FontLoader(family)
          ..addFont(Future.value(ByteData.sublistView(bytes))))
        .load();
  }
}

Future<void> _picture(WidgetTester t, String name) async {
  if (_shots == null) return;
  await t.runAsync(() async {
    final layer = t.binding.renderViews.first.debugLayer! as OffsetLayer;
    final image = await layer.toImage(Offset.zero & t.view.physicalSize,
        pixelRatio: 1 / 1.5);
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    File('$_shots/$name.png').writeAsBytesSync(png!.buffer.asUint8List());
  });
}

/// Labels can be found once what changed has been drawn.
Future<void> press(WidgetTester t, String label) async {
  await t.pump();
  await t.tap(find.bySemanticsLabel(RegExp('^$label')));
}

const mac = '\x1B[1;32muser@computer\x1B[0m \x1B[1;34m~\x1B[0m % ';
const text = '${mac}df -h /\r\n'
    'Filesystem      Size   Used  Avail Capacity\r\n'
    '/dev/disk3s1s1 460Gi   11Gi  212Gi     5%\r\n'
    '${mac}uptime\r\n'
    '12:31  up 3 days,  2:14, 2 users, load averages: 1.42 1.60 1.71\r\n'
    '${mac}ls\r\n'
    '\x1B[34mApplications\x1B[0m  \x1B[34mDesktop\x1B[0m  \x1B[34mDownloads\x1B[0m  '
    '\x1B[34mdev\x1B[0m  notes.txt\r\n$mac';

void main() {
  setUpAll(() async {
    platformFFI.setBindingForTesting(_Rust());
    isTest = true;
    await initGlobalFFI();
    if (_shots != null) await _fonts();
  });
  setUp(() {
    size = '';
    gFFI.closed = false;
    linux = FFI(const Uuid().v4obj())
      ..ffiModel.pi.platform = kPeerPlatformLinux;
    duoTerminalFfiForTest = (id) => id == 'mini' ? gFFI : linux;
    gFFI.recentPeersModel.peers = [
      for (final (id, name, os) in [
        ('mini', 'Mac mini', kPeerPlatformMacOS),
        ('ai', 'Linux PC', kPeerPlatformLinux),
        ('pc', 'Gaming PC', kPeerPlatformWindows),
        ('tab', 'Tablet', kPeerPlatformAndroid),
      ])
        Peer.fromJson({'id': id, 'alias': name, 'platform': os})
    ];
    sent.clear();
    opened.clear();
    closed.clear();
    keeps = false;
    gFFI.ffiModel.pi.platform = kPeerPlatformMacOS;
  });

  Future<void> page(WidgetTester t, Size size,
      {EdgeInsets safe = EdgeInsets.zero, double keyboard = 0}) async {
    t.view.devicePixelRatio = 3;
    t.view.physicalSize = size * 3;
    t.view.padding = t.view.viewPadding = FakeViewPadding(
        top: safe.top * 3,
        right: safe.right * 3,
        bottom: safe.bottom * 3,
        left: safe.left * 3);
    t.view.viewInsets = FakeViewPadding(bottom: keyboard * 3);
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: ThemeData(fontFamily: 'Roboto', fontFamilyFallback: ['Signs']),
        home: const DuoTerminalPage(id: 'mini')));
    await t.pump();
    answer(0, 'opened');
    await t.pump();
  }

  const closedDuo = Size(466, 678);
  const closedSafe = EdgeInsets.only(right: 84, bottom: 34);

  test('what is new after coming back', () {
    Uint8List b(String s) => utf8.encode(s);
    String after(String seen, String again) =>
        utf8.decode(duoAfter(b(seen), b(again)));
    expect(after('', 'abc'), 'abc');
    expect(after('two\n', 'one\ntwo\nthree'), 'three');
    expect(after('two\n', 'one\ntwo\n'), '');
    expect(after('zzz', 'one'), 'one'); // too much has happened: all of it
    expect(after('% ', '% ls\n% '), 'ls\n% '); // rather twice than not at all
  });

  test('saved commands', () {
    final all = [const DuoCommand('Update', 'brew upgrade "x"')];
    final back = duoReadCommands(duoWriteCommands(all)).single;
    expect((back.title, back.text), ('Update', 'brew upgrade "x"'));
    expect(duoReadCommands(''), isEmpty);
    expect(duoReadCommands('{"no": 1}'), isEmpty);
  });

  testWidgets('keys, and shells that stay', (t) async {
    await page(t, closedDuo, safe: closedSafe);
    expect(keeps, true); // asked for once
    say(0, text);
    await t.pump();

    await press(t, 'Up');
    expect(sent.removeLast(), (0, '\x1B[A'));
    say(0, '\x1B[?1h'); // a program that wants them the other way
    await press(t, 'Up');
    expect(sent.removeLast(), (0, '\x1BOA'));
    say(0, '\x1B[?1l');
    await press(t, 'Escape');
    expect(sent.removeLast(), (0, '\x1B'));
    await press(t, 'Tab');
    expect(sent.removeLast(), (0, '\t'));

    // Control, then c on the iPhone's keyboard: once.
    await press(t, 'Control');
    gFFI.terminalModels[0]!.terminal.textInput('c');
    gFFI.terminalModels[0]!.terminal.textInput('c');
    expect(sent, [(0, '\x03'), (0, 'c')]);
    sent.clear();
    await press(t, 'Option');
    await press(t, 'Left');
    expect(sent.single, (0, '\x1Bb'));
    await t.pump(const Duration(seconds: 1));
    expect(t.takeException(), isNull);
  });

  testWidgets('shells left open come back, a new one is another', (t) async {
    await page(t, closedDuo, safe: closedSafe);
    answer(0, 'opened', {
      'persistent_sessions': [4, 2]
    });
    await t.pump();
    await t.pump();
    expect(gFFI.terminalModels.keys, [0, 2, 4]);
    expect(opened, containsAll([2, 4]));
    answer(2, 'opened');
    answer(4, 'opened');
    say(2, '\x1B]0;claude\x07');
    await t.pump();
    expect(find.text('claude'), findsOneWidget);
    await press(t, 'New terminal');
    await t.pump();
    await t.pump();
    expect(opened.last, 5);
    answer(5, 'opened');
    await t.pump();
    await press(t, 'Escape');
    expect(sent.last, (5, '\x1B'));
    // Its shell ends, the one before it is in front.
    answer(5, 'closed', {'exit_code': 0});
    await t.pump();
    await t.pump();
    expect(gFFI.terminalModels.keys, [0, 2, 4]);
    await press(t, 'Escape');
    expect(sent.last, (4, '\x1B'));
    // One before it ends: the title stays with its own shell.
    answer(0, 'closed', {'exit_code': 0});
    await t.pump();
    await t.pump();
    expect(find.text('claude'), findsOneWidget);
    say(2, '\x1B]0;vim\x07');
    await t.pump();
    expect(find.text('vim'), findsOneWidget);
    expect(find.text('claude'), findsNothing);
    await t.pump(const Duration(seconds: 1));
    expect(t.takeException(), isNull);
  });

  testWidgets('coming back writes nothing twice', (t) async {
    await page(t, closedDuo, safe: closedSafe);
    say(0, 'one\r\ntwo\r\n');
    answer(0, 'opened', {'replay_terminal_output': true});
    say(0, 'one\r\ntwo\r\nthree\r\n');
    say(0, 'two\r\n'); // not a replay any more
    await t.pump();
    final all = gFFI.terminalModels[0]!.terminal.buffer.getText();
    expect(all.trim().split('\n').map((l) => l.trim()),
        ['one', 'two', 'three', 'two']);
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('a command is typed, not run', (t) async {
    await page(t, closedDuo, safe: closedSafe);
    await press(t, 'Commands');
    await t.pumpAndSettle();
    await t.tap(find.text('Free disk space'));
    await t.pumpAndSettle();
    expect(sent.single, (0, 'df -h /'));
  });

  testWidgets('terminal mode: two computers', (t) async {
    await page(t, closedDuo, safe: closedSafe);
    say(0, 'on the mini');
    await press(t, 'Computers');
    await t.pumpAndSettle();
    expect(find.text('Tablet'), findsNothing);
    expect(find.text('1 terminal'), findsOneWidget);
    await t.tap(find.text('Linux PC'));
    await t.pumpAndSettle();
    answer(0, 'opened', {}, linux);
    await t.pump();
    expect(find.text('Linux PC'), findsOneWidget); // its name at the top
    linux.terminalModels[0]!.terminal.write('on Linux PC');
    await press(t, 'New terminal');
    await t.pump();
    expect(linux.terminalModels.keys, [0, 1]);
    expect(gFFI.terminalModels.keys, [0]);

    // Back: the same terminal, still connected.
    await press(t, 'Computers');
    await t.pumpAndSettle();
    expect(find.text('2 terminals'), findsOneWidget);
    await t.tap(find.text('Mac mini').last);
    await t.pumpAndSettle();
    expect(gFFI.terminalModels[0]!.terminal.buffer.getText(),
        contains('on the mini'));
    expect(linux.closed, false);
    // Disconnect the other one.
    await press(t, 'Computers');
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('Disconnect, its terminals go on').last);
    await t.pumpAndSettle();
    expect(linux.closed, true);
    expect(gFFI.closed, false);
    expect(closed, isEmpty); // no shell was ended
    await t.pump(const Duration(seconds: 1));
    expect(t.takeException(), isNull);
  });

  testWidgets("a message ends one computer, not all of them", (t) async {
    t.view.devicePixelRatio = 3;
    t.view.physicalSize = closedDuo * 3;
    addTearDown(t.view.reset);
    await t.pumpWidget(
        MaterialApp(navigatorKey: globalKey, home: const Text('main screen')));
    globalKey.currentState!.push(MaterialPageRoute(
        settings: kDuoTerminalRoute,
        builder: (_) => const DuoTerminalPage(id: 'mini')));
    await t.pumpAndSettle();
    await press(t, 'Computers');
    await t.pumpAndSettle();
    await t.tap(find.text('Linux PC'));
    await t.pumpAndSettle();
    // RustDesk's own message, over that computer's terminals only.
    linux.dialogManager.show((setState, close, context) => CustomAlertDialog(
        content: TextButton(
            onPressed: () {
              close();
              // as closeConnection() on a phone
              Navigator.popUntil(
                  globalKey.currentContext!, ModalRoute.withName('/'));
            },
            child: const Text('It is offline'))));
    await t.pump();
    await t.tap(find.text('It is offline'));
    await t.pumpAndSettle();
    expect(linux.closed, true);
    expect(find.text('Mac mini'), findsOneWidget);
    expect(find.text('main screen'), findsNothing);
    // Again for the last one: the main screen.
    Navigator.popUntil(globalKey.currentContext!, ModalRoute.withName('/'));
    await t.pumpAndSettle();
    expect(find.text('main screen'), findsOneWidget);
    expect(gFFI.closed, true);
    await t.pump(const Duration(seconds: 1));
    expect(t.takeException(), isNull);
  });

  testWidgets('from a session, without the main screen in between', (t) async {
    t.view.devicePixelRatio = 3;
    t.view.physicalSize = closedDuo * 3;
    addTearDown(t.view.reset);
    await t.pumpWidget(
        MaterialApp(navigatorKey: globalKey, home: const Text('main screen')));
    globalKey.currentState!.push(MaterialPageRoute(
        builder: (_) => const ColoredBox(
            color: Colors.blue, child: Center(child: Text('the picture')))));
    await t.pumpAndSettle();
    gFFI.id = 'mini';
    duoSwitchToTerminal();
    gFFI.id = '';
    for (var i = 0; i < 40; i++) {
      await t.pump(const Duration(milliseconds: 20));
      expect(find.text('main screen'), findsNothing);
    }
    expect(find.byType(DuoTerminalPage), findsOneWidget);
    expect(find.text('the picture', skipOffstage: false), findsNothing);
    await press(t, 'Leave');
    await t.pumpAndSettle();
    expect(find.text('main screen'), findsOneWidget);
    await t.pump(const Duration(seconds: 1));
    expect(t.takeException(), isNull);
  });

  test('sessions are used again, but not while they close', () async {
    final a = DuoSpareSessions.take();
    a.ffiModel.pi.platform = kPeerPlatformMacOS;
    closing = Completer();
    addTearDown(() => closing = null);
    final done = DuoSpareSessions.close(a);
    // The same computer again, at once.
    await Future.delayed(const Duration(milliseconds: 20));
    final b = DuoSpareSessions.take();
    expect(identical(a, b), false);
    expect(a.sessionId == b.sessionId, false);
    closing!.complete();
    await done;
    final c = DuoSpareSessions.take();
    expect(identical(a, c), true);
    expect(c.ffiModel.pi.platform, ''); // nothing of the one before
    expect(c.terminalModels, isEmpty);
    // Never more than were open at once.
    await DuoSpareSessions.close(b);
    await DuoSpareSessions.close(c);
    expect({DuoSpareSessions.take(), DuoSpareSessions.take()}, {b, c});
  });

  testWidgets('the keypad', (t) async {
    await page(t, closedDuo, safe: closedSafe);
    await press(t, 'Keypad');
    await t.pump();
    await press(t, '⌃C, stop');
    await press(t, r'\|');
    await press(t, 'Return');
    await press(t, 'Line start');
    expect(sent.map((s) => s.$2), ['\x03', '|', '\r', '\x01']);
    // Apple's keyboard comes: only one of them.
    t.view.viewInsets = const FakeViewPadding(bottom: 304 * 3);
    await t.pump();
    expect(find.bySemanticsLabel(RegExp('^⌃C')), findsNothing);
    await t.pump(const Duration(seconds: 1));
    expect(t.takeException(), isNull);
  });

  testWidgets('two fingers change the text size, one scrolls', (t) async {
    await page(t, closedDuo, safe: closedSafe);
    say(0, [for (var i = 0; i < 200; i++) 'line $i'].join('\r\n'));
    await t.pump();
    double now() =>
        t.widget<TerminalView>(find.byType(TerminalView)).textStyle.fontSize;
    final at = t.getCenter(find.byType(TerminalView));
    expect(now(), 13);
    final a = await t.startGesture(at - const Offset(0, 40), pointer: 1);
    final b = await t.startGesture(at + const Offset(0, 40), pointer: 2);
    for (var i = 0; i < 4; i++) {
      await a.moveBy(const Offset(0, -5));
      await b.moveBy(const Offset(0, 5));
      await t.pump();
    }
    expect(now(), 19.5);
    final place = t.state<ScrollableState>(find.descendant(
        of: find.byType(TerminalView), matching: find.byType(Scrollable)));
    expect(place.position.pixels, place.position.maxScrollExtent);
    expect(size, ''); // saved at the end
    await a.up();
    await b.up();
    await t.pump();
    expect(size, '19.5');
    await t.dragFrom(at, const Offset(0, 120));
    await t.pump();
    expect(place.position.pixels, lessThan(place.position.maxScrollExtent));
    expect(now(), 19.5);
    await t.pump(const Duration(seconds: 1));
    expect(t.takeException(), isNull);
  });

  testWidgets('floating buttons can be swiped away', (t) async {
    addTearDown(() async {
      await setDuoFullScreen(false, gFFI);
      duoRailForTest = false;
    });
    double width() => t.getSize(find.byType(TerminalView)).width;
    final keypad = find.bySemanticsLabel(RegExp('^Keypad'));
    duoRailForTest = true;

    // Fixed Vertical Bar: they stay.
    await setDuoFullScreen(false, gFFI);
    await page(t, closedDuo, safe: closedSafe);
    await t.pump();
    final narrow = width();
    await t.drag(keypad, const Offset(60, 0));
    await t.pumpAndSettle();
    expect((width(), keypad.evaluate().length), (narrow, 1));
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 1));

    await setDuoFullScreen(true, gFFI);
    await page(t, closedDuo, safe: closedSafe);
    say(0, text);
    await t.pump();
    expect(width(), narrow);
    // The text keeps its width while the finger is down.
    final finger = await t.startGesture(t.getCenter(keypad));
    await finger.moveBy(const Offset(30, 0));
    await t.pump();
    expect(width(), narrow);
    await finger.up();
    await t.pumpAndSettle();
    expect(keypad, findsNothing);
    expect(width(), closedDuo.width - 4);
    // Below the camera, which is there still.
    expect(t.getTopLeft(find.byType(TerminalView)).dy, greaterThan(66.5));
    expect(t.takeException(), isNull);
    await _picture(t, 'closed-away');

    // A swipe in the middle of the text does nothing, one from the edge does.
    await t.dragFrom(const Offset(230, 400), const Offset(-80, 0));
    await t.pumpAndSettle();
    expect(keypad, findsNothing);
    await t.dragFrom(const Offset(460, 400), const Offset(-60, 0));
    await t.pumpAndSettle();
    expect(keypad, findsOneWidget);
    expect(width(), narrow);
    // Beside the buttons is near enough; and one still scrolls there.
    await t.dragFrom(const Offset(350, 400), const Offset(60, 0));
    await t.pumpAndSettle();
    expect(keypad, findsNothing);
    await t.dragFrom(const Offset(460, 400), const Offset(-60, 0));
    await t.pumpAndSettle();
    say(0, [for (var i = 0; i < 200; i++) 'line $i'].join('\r\n'));
    await t.pump();
    final place = t.state<ScrollableState>(find.descendant(
        of: find.byType(TerminalView), matching: find.byType(Scrollable)));
    await t.dragFrom(const Offset(350, 300), const Offset(0, 120));
    await t.pump();
    expect(place.position.pixels, lessThan(place.position.maxScrollExtent));
    // The buttons themselves still work.
    await press(t, 'New terminal');
    await t.pump();
    expect(opened.last, 1);
    await t.pump(const Duration(seconds: 1));
    expect(t.takeException(), isNull);
  });

  testWidgets('sizes', (t) async {
    addTearDown(() => duoRailForTest = false);
    for (final (name, size, safe, keyboard) in [
      ('closed', closedDuo, closedSafe, 0.0),
      ('closed-keyboard', closedDuo, closedSafe, 304.0),
      ('open', const Size(951, 669), const EdgeInsets.only(bottom: 20), 0.0),
      (
        'open-upright',
        const Size(669, 951),
        const EdgeInsets.only(top: 40, bottom: 20),
        340.0
      ),
      (
        'iphone',
        const Size(428, 926),
        const EdgeInsets.only(top: 47, bottom: 34),
        336.0
      ),
      ('small', const Size(375, 667), const EdgeInsets.only(top: 20), 260.0),
      (
        'iphone-side',
        const Size(926, 428),
        const EdgeInsets.fromLTRB(47, 0, 47, 21),
        200.0
      ),
    ]) {
      duoRailForTest = name.endsWith('floating') || !name.startsWith('closed');
      await page(t, size, safe: safe, keyboard: keyboard);
      say(0, '\x1B]0;~\x07$text');
      if (name.startsWith('open')) {
        // Two of them, the second with a title of its own.
        answer(0, 'opened', {
          'persistent_sessions': [1]
        });
        await t.pump();
        answer(1, 'opened');
        say(1, '\x1B]0;claude\x07');
      }
      await t.pump(const Duration(milliseconds: 100));
      expect(t.takeException(), isNull, reason: name);
      await _picture(t, name);
      if (keyboard == 0) {
        await press(t, 'Keypad');
        await t.pump(const Duration(milliseconds: 100));
        expect(t.takeException(), isNull, reason: name);
        await _picture(t, '$name-keypad');
        if (!name.startsWith('open')) {
          await press(t, 'Computers');
          await t.pump();
          await t.pump(const Duration(milliseconds: 300));
          expect(t.takeException(), isNull, reason: name);
          await _picture(t, '$name-computers');
        }
      }
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 1));
    }
  });
}
