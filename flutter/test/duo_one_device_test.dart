import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/duo/duo_computer_size.dart';
import 'package:flutter_hbb/duo/duo_one_device.dart';
import 'package:flutter_test/flutter_test.dart';

const DuoDevice mac = (id: 'a-1', name: 'Robins MacBook Pro');

Future<void> until(bool Function() ok) async {
  for (var i = 0; i < 250 && !ok(); i++) {
    await Future.delayed(const Duration(milliseconds: 20));
  }
  expect(ok(), isTrue);
}

void main() {
  test('says who it is, and takes over only at the start', () {
    final t = DuoTurn(mac);
    expect(t.hello, {
      'device': {'id': 'a-1', 'name': 'Robins MacBook Pro'},
      'takes': true
    });
    expect(t.hello['takes'], isTrue,
        reason: 'nobody has heard it yet: it still has to');
    t.heard();
    expect(t.hello.containsKey('takes'), isFalse);
  });

  test("a computer's network name", () {
    expect(duoDeviceName('Robins-MacBook-Pro.local'), 'Robins MacBook Pro');
    expect(duoDeviceName('macmini.home'), 'macmini');
    expect(duoDeviceName(''), 'Another computer');
  });

  test('the link: comes back without taking over, and passes on "taken"',
      () async {
    final first = <Map<String, dynamic>>[];
    Socket? last;
    final server = await ServerSocket.bind('127.0.0.1', 0);
    server.listen((s) {
      last = s;
      s.done.catchError((_) {});
      s
          .cast<List<int>>()
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen((l) {
        final m = jsonDecode(l) as Map<String, dynamic>;
        if (m['duo'] != 1) return;
        first.add(m);
        s.write('{"type":"hello","features":["fit","monitor"]}\n');
      }, onError: (_) {});
    });
    String? by;
    final l = DuoSizeLink(
        platform: kPeerPlatformMacOS,
        open: () async => server.port,
        close: () {},
        screen: () async => (width: 1800.0, height: 1130.0, scale: 2.0),
        device: mac,
        onTaken: (b) => by = b);
    l.connect();
    await until(() => l.ready);
    expect(first.single['takes'], isTrue);
    expect(first.single['monitor'], isTrue);
    last!.destroy(); // a hiccup
    await until(() => first.length == 2);
    expect(first.last['device'], {'id': mac.id, 'name': mac.name});
    expect(first.last.containsKey('takes'), isFalse);
    last!.write('{"type":"taken","by":"iPhone"}\n');
    await until(() => by != null);
    expect(by, 'iPhone');
    l.stop();
    await server.close();
  });

  for (final size in const [
    Size(466, 678), // the Duo, closed
    Size(678, 466),
    Size(1003, 713), // open
    Size(320, 568), // the smallest iPhone
    Size(844, 390), // a regular one on its side
  ]) {
    testWidgets('the page fits on $size, and its buttons work', (t) async {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final did = <String>[];
      await t.pumpWidget(MaterialApp(
          home: DuoTakenPage(
              by: 'Robins MacBook Pro with quite a long name',
              computer: 'macmini',
              onBack: () => did.add('back'),
              onDone: () => did.add('done'))));
      expect(find.text('Robins MacBook Pro with quite a long name took over'),
          findsOneWidget);
      expect(find.text('Only one device at a time can use macmini.'),
          findsOneWidget);
      await t.tap(find.text('Take back'));
      await t.tap(find.text('Done'));
      expect(did, ['back', 'done']);
    });
  }
}
