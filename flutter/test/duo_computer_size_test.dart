import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/duo/duo_computer_size.dart';
import 'package:flutter_test/flutter_test.dart';

const DuoScreen macBook = (width: 1800, height: 1130, scale: 2);

/// A helper on the other computer.
class Helper {
  final ServerSocket server;
  final List<String> features;
  final heard = <Map<String, dynamic>>[];
  final clients = <Socket>[];
  int closed = 0;
  bool fits = true;

  Helper._(this.server, this.features) {
    server.listen((s) {
      clients.add(s);
      s.done.catchError((_) {});
      s
          .cast<List<int>>()
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen((l) {
        final m = jsonDecode(l) as Map<String, dynamic>;
        heard.add(m);
        if (m['duo'] == 1) s.write('${jsonEncode({'type': 'hello', 'features': features})}\n');
        if (m['cmd'] == 'fit') s.write('${jsonEncode({'type': 'fit', 'ok': fits})}\n');
      }, onError: (_) {});
    });
  }

  static Future<Helper> start(List<String> features) async =>
      Helper._(await ServerSocket.bind('127.0.0.1', 0), features);

  DuoSizeLink link(String platform,
          {DuoScreen Function()? screen, void Function()? onRefused}) =>
      DuoSizeLink(
          platform: platform,
          open: () async => server.port,
          close: () => closed++,
          screen: () async => screen?.call() ?? macBook,
          onRefused: onRefused);
}

Future<void> until(bool Function() ok) async {
  for (var i = 0; i < 100 && !ok(); i++) {
    await Future.delayed(const Duration(milliseconds: 20));
  }
  expect(ok(), isTrue);
}

void main() {
  test('a Mac gets our points and sharpness, a PC only the points', () {
    expect(duoSizeFor(kPeerPlatformMacOS, macBook),
        (width: 1800, height: 1130, sharp: true));
    expect(duoSizeFor(kPeerPlatformMacOS, (width: 1920, height: 1080, scale: 1)),
        (width: 1920, height: 1080, sharp: false));
    expect(duoSizeFor(kPeerPlatformWindows, macBook),
        (width: 1800, height: 1130, sharp: null));
  });

  test('wider than the helpers can: the same shape', () {
    expect(duoSizeFor(kPeerPlatformMacOS, (width: 5120, height: 1440, scale: 1)),
        (width: 4096, height: 1152, sharp: false));
  });

  test('starts at our size, the button goes to its own and back', () async {
    final h = await Helper.start(['fit', 'monitor']);
    final l = h.link(kPeerPlatformMacOS)..connect();
    await until(() => h.heard.length == 2);
    // "monitor": DuoDisplay must not treat us as a phone.
    expect(h.heard[0], {'duo': 1, 'monitor': true});
    expect(h.heard[1], {'cmd': 'fit', 'w': 1800, 'h': 1130, 'sharp': true});
    expect(l.ours && l.ready, isTrue);

    l.toggle();
    await until(() => h.heard.length == 3);
    expect(h.heard[2], {'cmd': 'unfit'});
    expect(l.ours, isFalse);
    l.screenMayHaveChanged(); // its own size stays

    l.toggle();
    await until(() => h.heard.length == 4);
    expect(h.heard[3]['cmd'], 'fit');
    l.stop();
    expect(h.closed, 1);
  });

  test('asks again only when our screen has another size', () async {
    final h = await Helper.start(['fit']);
    var s = macBook;
    final l = h.link(kPeerPlatformWindows, screen: () => s)..connect();
    await until(() => h.heard.length == 2);
    l.screenMayHaveChanged();
    await Future.delayed(const Duration(milliseconds: 100));
    expect(h.heard.length, 2);
    s = (width: 2560, height: 1440, scale: 1);
    l.screenMayHaveChanged();
    await until(() => h.heard.length == 3);
    expect(h.heard[2], {'cmd': 'fit', 'w': 2560, 'h': 1440});
    l.stop();
  });

  test('refused: the button says the size is its own', () async {
    final h = await Helper.start(['fit'])..fits = false;
    var refused = 0;
    final l = h.link(kPeerPlatformWindows, onRefused: () => refused++)
      ..connect();
    await until(() => !l.ours);
    expect(refused, 0); // nobody pressed anything
    l.toggle();
    await until(() => refused == 1);
    expect(l.ours, isFalse);
    l.stop();
  });

  test('a DuoDisplay without "monitor" is left alone', () async {
    final h = await Helper.start(['fit', 'apps']);
    final l = h.link(kPeerPlatformMacOS)..connect();
    await until(() => h.heard.isNotEmpty);
    await Future.delayed(const Duration(milliseconds: 100));
    expect(l.ready, isFalse);
    expect(h.heard.length, 1);
    l.stop();
  });

  test('a lost connection comes back at the size that was picked', () async {
    final h = await Helper.start(['fit', 'monitor']);
    final l = h.link(kPeerPlatformMacOS)..connect();
    await until(() => h.heard.length == 2);
    l.toggle();
    await until(() => h.heard.length == 3);
    h.clients.first.destroy();
    await until(() => !l.ready);
    await Future.delayed(const Duration(seconds: 3));
    await until(() => h.heard.length == 5);
    expect(h.heard[4], {'cmd': 'unfit'});
    l.stop();
  });
}
