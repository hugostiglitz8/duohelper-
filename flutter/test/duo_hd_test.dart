import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/duo/duo_hd.dart';
import 'package:flutter_hbb/duo/duo_hifi_helper.dart';
import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_test/flutter_test.dart';

class _Session extends ChangeNotifier {
  void changed() => notifyListeners();
}

void main() {
  late List<(bool, DuoHdShown?, String)> sent;
  late DuoHdShown? shown;
  late _Session session;
  late DuoHd hd;
  late int wifi;
  late bool visible;
  late List<bool> seen;
  late List<String> game;

  setUp(() {
    sent = [];
    wifi = 0;
    visible = true;
    seen = [];
    game = [];
    shown = (display: 0, width: 2560, height: 1600);
    session = _Session();
    hd = DuoHd(
        send: (on, s, address) => sent.add((on, s, address)),
        shown: () => shown,
        setUpWifi: () => wifi++,
        inView: () async => visible,
        sayInView: seen.add,
        sendGame: (on) => game.add('game $on'),
        capture: (on) => game.add('mouse $on'),
        session: session);
  });

  testWidgets('on, off', (t) async {
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Column(children: [
      DuoHdButton(hd: hd, button: (icon, _, __, ___) => icon),
      Expanded(child: DuoHdCard(hd: hd)),
    ]))));
    final dot = find.byKey(const ValueKey('hd-on'));
    hd.toggle();
    expect(sent.single, (true, shown, ''));
    expect(hd.state, DuoHdState.starting);
    await t.pump();
    expect(dot, findsNothing);
    hd.eventForTest('on');
    expect(hd.state, DuoHdState.on);
    await t.pump();
    expect(dot, findsOneWidget);
    expect(find.textContaining('HiFi is on'), findsOneWidget);
    await t.pump(const Duration(seconds: 4));
    expect(find.textContaining('HiFi is on'), findsNothing);
    hd.toggle();
    expect(sent.last, (false, null, ''));
    expect(hd.state, DuoHdState.off);
    await t.pump();
    expect(dot, findsNothing);
    expect(find.textContaining('HiFi is off'), findsOneWidget);
    await t.pump(const Duration(seconds: 4));
  });

  testWidgets('a step of Automatic goes on without a word about HiFi itself',
      (t) async {
    hd.start();
    hd.eventForTest('on');
    hd.eventForTest('plan', '3024 1890 120 77279 ');
    expect(hd.notice, contains('HiFi is on'));
    expect(hd.plan,
        (width: 3024, height: 1890, fps: 120, kbps: 77279, why: DuoHdWhy.best));
    void step(String plan) {
      hd.eventForTest('on');
      hd.eventForTest('plan', plan);
    }

    step('3024 1890 120 46367 lossy');
    expect(hd.notice, contains('less data'));
    step('3024 1890 60 54644 slow');
    expect(hd.notice, contains('60 pictures'));
    step('2268 1416 60 30970 slow');
    expect(hd.notice, contains('less sharp'));
    step('3024 1890 60 54644 ');
    expect(hd.notice, contains('better'));
    // Nobody was asked for anything meanwhile.
    expect(sent, hasLength(1));

    // Another choice in the settings begins anew.
    hd.again();
    expect(sent, hasLength(2));
    expect(hd.plan, null);
    hd.eventForTest('on');
    hd.eventForTest('plan', '1512 944 60 13661 ');
    expect(hd.notice, contains('HiFi is on'));
    hd.stop();
    expect(hd.plan, null);
    hd.again();
    expect(hd.state, DuoHdState.off);
    await t.pump(const Duration(seconds: 11));
  });

  testWidgets('a new size right after a step counts at once', (t) async {
    hd.start();
    hd.eventForTest('on');
    hd.eventForTest('plan', '2560 1600 120 55870 ');
    await t.pump(const Duration(seconds: 11));
    void step() {
      hd.eventForTest('on');
      hd.eventForTest('plan', '1920 1200 120 31427 slow');
    }

    // Folding the phone.
    step();
    shown = (display: 0, width: 1400, height: 2000);
    session.changed();
    await t.pump(const Duration(seconds: 1));
    expect(sent, hasLength(2));
    expect(sent.last.$2, shown);

    // Unless Sunshine fits the screen to the step, also before it says so.
    hd.eventForTest('on');
    hd.eventForTest('plan', '1400 2000 120 27000 ');
    await t.pump(const Duration(seconds: 11));
    shown = (display: 0, width: 1920, height: 1200);
    session.changed();
    step();
    await t.pump(const Duration(seconds: 1));
    session.changed();
    await t.pump(const Duration(seconds: 1));
    expect(sent, hasLength(2));
    hd.stop();
    await t.pump(const Duration(seconds: 11));
  });

  testWidgets('so does one after a step in the first seconds', (t) async {
    hd.start();
    hd.eventForTest('on');
    hd.eventForTest('plan', '2560 1600 120 55870 ');
    await t.pump(const Duration(seconds: 5));
    hd.eventForTest('on');
    hd.eventForTest('plan', '1920 1200 120 31427 slow');
    shown = (display: 0, width: 1400, height: 2000);
    session.changed();
    await t.pump(const Duration(seconds: 1));
    expect(sent, hasLength(2));
    expect(sent.last.$2, shown);
    hd.stop();
    await t.pump(const Duration(seconds: 11));
  });

  test('a new picture is asked for once every size has arrived', () async {
    final pi = PeerInfo()
      ..currentDisplay = kAllDisplayValue
      ..displays.addAll([
        Display()
          ..width = 1920
          ..height = 1080,
        Display()
          ..width = 0
          ..height = 0,
        Display()
          ..width = 2560
          ..height = 1440,
      ]);
    final done = <String>[];
    Future<void> tell(int i, int width, int height) async {
      await Future.delayed(const Duration(milliseconds: 5));
      done.add('$i: $width x $height');
    }

    await DuoHd.sizeAgain(pi, tell, () => done.add('refresh'));
    expect(done, ['0: 1920 x 1080', '2: 2560 x 1440', 'refresh']);
    done.clear();
    pi.currentDisplay = 0;
    await DuoHd.sizeAgain(pi, tell, () => done.add('refresh'));
    expect(done, ['0: 1920 x 1080', 'refresh']);
  });

  test("RustDesk hears the screen's size again once HiFi has ended", () {
    var told = 0;
    hd = DuoHd(
        send: (_, __, ___) {},
        shown: () => shown,
        setUpWifi: () {},
        sayInView: (_) {},
        sizeBack: () => told++,
        session: session);
    hd.start();
    hd.eventForTest('on');
    hd.stop();
    // Not yet: src/duo_hd.rs is still at it.
    expect(told, 0);
    hd.eventForTest('off');
    expect(told, 1);
    hd.start();
    hd.eventForTest('failed', 'why');
    expect(told, 2);
  });

  group('with our helper there', () {
    late List<Map<String, dynamic>> asked;
    late Completer<Map<String, dynamic>?> answer;

    setUp(() {
      asked = [];
      hd = DuoHd(
          send: (on, s, address) => sent.add((on, s, address)),
          shown: () => shown,
          setUpWifi: () {},
          sayInView: (_) {},
          askHelper: (command) {
            asked.add(command);
            return (answer = Completer()).future;
          },
          session: session);
    });

    Future<void> show(WidgetTester t) => t.pumpWidget(MaterialApp(
        home: Scaffold(body: DuoHdCard(hd: hd, sayStarting: true))));

    testWidgets('nobody sees the PIN', (t) async {
      await show(t);
      hd.toggle();
      hd.eventForTest('pin', '0042 47990 DuoDesk-1a2b3c4d');
      expect(asked.single,
          {'cmd': 'hifi-pin', 'pin': '0042', 'name': 'DuoDesk-1a2b3c4d'});
      await t.pump();
      expect(find.text('0042'), findsNothing);
      expect(find.textContaining('HiFi is starting'), findsOneWidget);
      answer.complete({'ok': true});
      hd.eventForTest('starting');
      hd.eventForTest('on');
      expect(hd.pairing, false);
      await t.pump(const Duration(seconds: 11));
      expect(find.text('0042'), findsNothing);
      hd.toggle();
      await t.pump(const Duration(seconds: 4));
    });

    testWidgets('a helper that cannot leaves it to the person', (t) async {
      await show(t);
      for (final no in [
        null,
        {'ok': false, 'why': 'login'}
      ]) {
        hd.toggle();
        hd.eventForTest('pin', '0042 47990 DuoDesk-1a2b3c4d');
        await t.pump();
        answer.complete(no);
        await t.pump();
        await t.pump();
        expect(find.text('0042'), findsOneWidget);
        hd.toggle();
        await t.pump();
        expect(find.text('0042'), findsNothing);
      }
    });

    testWidgets('the answer to an earlier try does not count', (t) async {
      await show(t);
      hd.toggle();
      hd.eventForTest('pin', '0042 47990 DuoDesk-1a2b3c4d');
      final first = answer;
      hd.toggle();
      hd.toggle();
      hd.eventForTest('pin', '0043 47990 DuoDesk-1a2b3c4d');
      first.complete(null);
      await t.pump();
      await t.pump();
      expect(find.text('0043'), findsNothing);
      expect(hd.pairing, true);
      hd.toggle();
    });

    testWidgets('it knows the address', (t) async {
      hd.toggle();
      hd.eventForTest('no_host', 'pc.local');
      expect(asked.single, {'cmd': 'hifi'});
      expect(hd.state, DuoHdState.starting);
      answer.complete({
        'ok': true,
        'at': ['10.0.0.5:47989', '10.0.0.6:47989']
      });
      await t.pump();
      expect(sent.last, (true, shown, '10.0.0.5:47989,10.0.0.6:47989'));
      // Not there either: asked once only.
      hd.eventForTest('no_host', '10.0.0.5:47989');
      expect(asked.length, 1);
      expect(hd.state, DuoHdState.off);
      expect(hd.tried, '10.0.0.5:47989');
    });

    testWidgets('and whether Sunshine runs', (t) async {
      hd.toggle();
      hd.eventForTest('no_host', 'pc.local');
      answer.complete({'ok': false, 'why': 'off'});
      await t.pump();
      expect(hd.state, DuoHdState.off);
      expect(hd.tried, null);
      expect(hd.problem, contains("isn't running"));
    });

    testWidgets('switched off while it looks', (t) async {
      hd.toggle();
      hd.eventForTest('no_host', 'pc.local');
      hd.toggle();
      final before = sent.length;
      answer.complete({
        'ok': true,
        'at': ['10.0.0.5:47989']
      });
      await t.pump();
      expect(sent.length, before);
      expect(hd.state, DuoHdState.off);
    });

    testWidgets('an address that was typed is not second-guessed', (t) async {
      hd.start('10.0.0.9');
      hd.eventForTest('no_host', '10.0.0.9');
      expect(asked, isEmpty);
      expect(hd.tried, '10.0.0.9');
    });
  });

  group('the question to the helper', () {
    Future<(Map<String, dynamic>?, List<dynamic>)> ask(
        List<String> features) async {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final heard = [];
      server.listen((s) {
        s
            .cast<List<int>>()
            .transform(utf8.decoder)
            .transform(const LineSplitter())
            .listen((l) {
          heard.add(jsonDecode(l));
          s.write(heard.length == 1
              ? '${jsonEncode({'type': 'hello', 'features': features})}\n'
                  '{"type":"locked","locked":false}\n'
              : '{"type":"hifi-pin","ok":true}\n');
        });
      });
      final a = await duoHifiAskAt(server.port, {'cmd': 'hifi-pin'});
      await server.close();
      return (a, heard);
    }

    test('goes to one that can', () async {
      final (a, heard) = await ask(['apps', 'hifi']);
      expect(a?['ok'], true);
      // Not as a phone, for which a Mac would be arranged.
      expect(heard, [
        {'duo': 1, 'remote': true},
        {'cmd': 'hifi-pin'}
      ]);
    });

    test('not to an older one', () async {
      final (a, heard) = await ask(['apps']);
      expect(a, null);
      expect(heard.length, 1);
    });
  });

  test('all displays at once is not for HiFi', () {
    shown = null;
    hd.toggle();
    expect(sent, isEmpty);
    expect(hd.problem, isNotEmpty);
    expect(hd.state, DuoHdState.off);
  });

  testWidgets('another size starts the picture anew, once', (t) async {
    hd.toggle();
    hd.eventForTest('on');
    await t.pump(const Duration(seconds: 11));
    shown = (display: 0, width: 1920, height: 1080);
    session.changed();
    session.changed();
    expect(sent.length, 1);
    await t.pump(const Duration(milliseconds: 600));
    expect(sent.length, 2);
    expect(sent.last, (true, shown, ''));
    session.changed();
    await t.pump(const Duration(milliseconds: 600));
    expect(sent.length, 2);
    await t.pump(const Duration(seconds: 4));
  });

  testWidgets('a screen that Sunshine changes at the start stays', (t) async {
    hd.toggle();
    hd.eventForTest('on');
    shown = (display: 0, width: 1920, height: 1200);
    session.changed();
    await t.pump(const Duration(seconds: 11));
    session.changed();
    await t.pump(const Duration(seconds: 1));
    expect(sent.length, 1);
    // Another display is the person's doing.
    hd.toggle();
    hd.toggle();
    hd.eventForTest('on');
    final before = sent.length;
    shown = (display: 1, width: 1920, height: 1200);
    session.changed();
    await t.pump(const Duration(seconds: 1));
    expect(sent.length, before + 1);
    hd.toggle();
    await t.pump(const Duration(seconds: 11));
  });

  testWidgets('Game mode starts HiFi, and ends with it', (t) async {
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: DuoGameButtons(
                hd: hd,
                button: (icon, _, __, onPressed) =>
                    IconButton(icon: icon, onPressed: onPressed)))));
    final play = find.byIcon(Icons.sports_esports);
    final mouse = find.byIcon(Icons.mouse);
    await t.tap(play);
    expect(sent.single, (true, shown, ''));
    expect(game, isEmpty);
    await t.pump();
    expect(mouse, findsNothing);
    hd.eventForTest('starting');
    hd.eventForTest('on');
    expect(game, ['game true', 'mouse true']);
    // The size changed: the mouse stays as it is.
    hd.start();
    hd.eventForTest('on');
    expect(game.length, 2);
    await t.pump();
    await t.tap(mouse);
    expect(game.last, 'mouse true');
    await t.tap(play);
    expect(game.sublist(3), ['mouse false', 'game false']);
    expect(hd.state, DuoHdState.on);
    await t.tap(play);
    hd.eventForTest('failed', 'gone');
    expect(hd.game, false);
    expect(game.sublist(5),
        ['game true', 'mouse true', 'mouse false', 'game false']);
    await t.pump(const Duration(seconds: 11));
  });

  testWidgets('says when nobody can see it', (t) async {
    const bit = Duration(milliseconds: 600);
    hd.toggle();
    hd.eventForTest('on');
    await t.pump(bit);
    await t.pump(bit);
    expect(seen, [true]);
    visible = false;
    await t.pump(bit);
    expect(seen, [true, false]);
    visible = true;
    await t.pump(bit);
    expect(seen, [true, false, true]);
    hd.inFrontTab = () => false;
    await t.pump(bit);
    expect(seen, [true, false, true, false]);
    hd.toggle();
    await t.pump(const Duration(seconds: 4));
    expect(seen.length, 4);
  });

  testWidgets('offers to pause AirDrop', (t) async {
    await t.pumpWidget(MaterialApp(home: Scaffold(body: DuoHdCard(hd: hd))));
    hd.toggle();
    hd.eventForTest('on');
    hd.eventForTest('wifi', 'ask');
    await t.pump();
    await t.tap(find.text('Not now'));
    await t.pump();
    expect(find.text('Set up'), findsNothing);
    expect(wifi, 0);
    hd.eventForTest('wifi', 'ask');
    await t.pump();
    await t.tap(find.text('Set up'));
    await t.pump();
    expect(wifi, 1);
    hd.eventForTest('wifi', 'done');
    await t.pump();
    expect(find.textContaining('AirDrop is paused'), findsOneWidget);
    await t.pump(const Duration(seconds: 11));
    hd.stopLooking();
  });

  testWidgets('cards: PIN, address, problem', (t) async {
    await t.pumpWidget(MaterialApp(home: Scaffold(body: DuoHdCard(hd: hd))));
    expect(find.byType(Material), findsOneWidget); // the page's own
    hd.toggle();
    hd.eventForTest('pin', '0412 48990');
    await t.pump();
    expect(find.text('0412'), findsOneWidget);
    expect(find.textContaining('localhost:48990/pin'), findsOneWidget);
    hd.eventForTest('no_host', 'GAMING-PC.local');
    await t.pump();
    expect(find.textContaining('GAMING-PC.local'), findsOneWidget);
    await t.enterText(find.byType(TextField), '192.168.0.23');
    await t.tap(find.text('Connect'));
    await t.pump();
    expect(sent.last, (true, shown, '192.168.0.23'));
    hd.eventForTest('failed', 'Wrong PIN');
    await t.pump();
    expect(find.text('Wrong PIN'), findsOneWidget);
    await t.tap(find.text('Close'));
    await t.pump();
    expect(find.text('Wrong PIN'), findsNothing);
  });

  test('on the phone: off while the app is away, and on again', () async {
    hd.toggle();
    hd.eventForTest('on');
    hd.appChanged(AppLifecycleState.inactive); // Control Center
    expect(hd.state, DuoHdState.on);
    hd.appChanged(AppLifecycleState.hidden);
    hd.appChanged(AppLifecycleState.paused);
    expect(hd.state, DuoHdState.off);
    expect(sent.last, (false, null, ''));
    hd.appChanged(AppLifecycleState.resumed);
    await Future.delayed(const Duration(milliseconds: 900));
    expect(hd.state, DuoHdState.starting);
    expect(sent.last, (true, shown, ''));
    // Switched off by hand, it stays off.
    hd.stop();
    final n = sent.length;
    hd.appChanged(AppLifecycleState.paused);
    hd.appChanged(AppLifecycleState.resumed);
    await Future.delayed(const Duration(milliseconds: 900));
    expect(sent.length, n);
  });

  test('on the phone: back once, not twice, when switched on by hand',
      () async {
    hd.toggle();
    hd.eventForTest('on');
    hd.appChanged(AppLifecycleState.paused);
    hd.appChanged(AppLifecycleState.resumed);
    hd.start();
    hd.eventForTest('off', 'It ended.');
    final n = sent.length;
    await Future.delayed(const Duration(milliseconds: 900));
    expect(sent.length, n);
  });

  test('on the phone: not back once another picture was picked', () async {
    for (final pick in [hd.stop, hd.stayOff]) {
      hd.toggle();
      hd.eventForTest('on');
      hd.appChanged(AppLifecycleState.paused);
      hd.appChanged(AppLifecycleState.resumed);
      pick();
      await Future.delayed(const Duration(milliseconds: 900));
      expect(hd.state, DuoHdState.off);
      expect(sent.last.$1, false);
    }
  });

  test('on the phone: a PIN stays while it is typed in another app', () {
    hd.toggle();
    hd.eventForTest('pin', '0412 48990');
    hd.appChanged(AppLifecycleState.paused);
    expect(hd.state, DuoHdState.pin);
  });

  testWidgets('on the phone: says that it starts, and that it did not',
      (t) async {
    await t.pumpWidget(MaterialApp(
        home: Scaffold(body: DuoHdCard(hd: hd, sayStarting: true))));
    hd.toggle();
    await t.pump();
    expect(find.textContaining('HiFi is starting'), findsOneWidget);
    hd.toggle();
    hd.eventForTest('off');
    await t.pump();
    expect(find.byType(Text), findsNothing);
    hd.toggle();
    hd.eventForTest('off');
    await t.pump();
    expect(find.textContaining('before the first picture'), findsOneWidget);
  });

  testWidgets('on the phone: not on a monitor', (t) async {
    final monitor = _Session();
    var there = false;
    final hd = DuoHd(
        send: (on, s, address) => sent.add((on, s, address)),
        shown: () => shown,
        setUpWifi: () {},
        sayInView: (_) {},
        session: session,
        monitor: monitor,
        onMonitor: () => there);
    await t.pumpWidget(MaterialApp(home: Scaffold(body: DuoHdCard(hd: hd))));
    hd.toggle();
    hd.eventForTest('on');
    there = true;
    monitor.changed();
    expect(hd.state, DuoHdState.off);
    expect(sent.last, (false, null, ''));
    await t.pump();
    expect(find.textContaining('not for a monitor'), findsOneWidget);
    final n = sent.length;
    hd.start();
    expect(sent.length, n);
    await t.pump(const Duration(seconds: 4));
  });

  testWidgets('on the phone: what to do about AirDrop', (t) async {
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Stack(children: [
      DuoWifiWarning(hd: hd, child: const SizedBox(width: 48, height: 48)),
      DuoHdCard(hd: hd)
    ]))));
    final card = find.textContaining('Receiving Off');
    final icon = find.byIcon(Icons.priority_high);
    hd.toggle();
    hd.eventForTest('on');
    await t.pump();
    expect(icon, findsNothing);
    hd.eventForTest('wifi', 'phone');
    await t.pump();
    expect(card, findsOneWidget);
    expect(icon, findsOneWidget);
    await t.tap(find.text('OK'));
    await t.pump();
    // The next streams, after a fold or a return, find it again. Once was enough
    // (the owner, 2026-12-27).
    for (var i = 0; i < 2; i++) {
      hd.stop();
      await t.pump();
      expect(icon, findsNothing);
      hd.start();
      hd.eventForTest('on');
      hd.eventForTest('wifi', 'phone');
      await t.pump();
      expect(card, findsNothing);
      expect(icon, findsOneWidget);
    }
    await t.tap(icon);
    await t.pump();
    expect(card, findsOneWidget);
    // AirDrop was turned off.
    hd.eventForTest('wifi', 'stays');
    await t.pump();
    expect(card, findsNothing);
    expect(icon, findsNothing);
    // The next session says it again.
    hd.forgetForTest();
    hd.start();
    hd.eventForTest('on');
    hd.eventForTest('wifi', 'phone');
    await t.pump();
    expect(card, findsOneWidget);
    hd.stopLooking();
    // DuoHd's 10 seconds after "on" have to be over too.
    await t.pump(const Duration(seconds: 11));
  });

  testWidgets("the phone's texture lies where the picture was", (t) async {
    final texture = ValueNotifier<int?>(null);
    await t.pumpWidget(MaterialApp(
        home: DuoHdPicture(
            texture: texture,
            at: const Offset(10, -20),
            size: const Size(400, 250),
            child: const Text('own'))));
    expect(find.text('own'), findsOneWidget);
    texture.value = 7;
    await t.pump();
    expect(find.text('own'), findsNothing);
    expect(t.getRect(find.byType(Texture)),
        const Rect.fromLTWH(10, -20, 400, 250));
  });
}
