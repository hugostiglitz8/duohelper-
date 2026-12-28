// The microphone button (duo_mic.dart). iOS's side is a stand-in.
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_hbb/duo/duo_mic.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const ios = MethodChannel('duo/mic');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final mic = DuoMic.instance;
  final asked = <String>[], sent = <Map<String, dynamic>>[];
  var connected = true;
  Future<void> tap(Object link) =>
      mic.toggle(link, can: () => connected, send: sent.add);
  Future<void> fromIos(String method, dynamic v) =>
      messenger.handlePlatformMessage('duo/mic',
          ios.codec.encodeMethodCall(MethodCall(method, v)), (_) {});

  setUp(() {
    messenger.setMockMethodCallHandler(ios, (c) async {
      asked.add(c.method);
      return c.method == 'start' ? 'on' : null;
    });
    asked.clear();
    sent.clear();
    connected = true;
  });

  test('on, sound, off', () async {
    await tap('a');
    expect(mic.on, true);
    await fromIos('pcm', Uint8List.fromList([1, 2, 3, 4]));
    await tap('a');
    expect(mic.on, false);
    expect(asked, ['start', 'stop']);
    expect(sent, [
      {'cmd': 'mic', 'on': true},
      {'cmd': 'mic', 'pcm': base64Encode([1, 2, 3, 4])},
      {'cmd': 'mic', 'on': false},
    ]);
    // Late sound goes nowhere.
    await fromIos('pcm', Uint8List(4));
    expect(sent.length, 3);
  });

  test('says so again after a hiccup, and ends with its connection', () async {
    await tap('a');
    sent.clear();
    mic.connected('b');
    expect(sent, isEmpty);
    mic.connected('a');
    expect(sent.single, {'cmd': 'mic', 'on': true});
    mic.leave('b');
    expect(mic.on, true);
    mic.leave('a');
    expect(mic.on, false);
    expect(asked.last, 'stop');
  });

  test('disconnected while iOS asks: it does not stay on', () async {
    final going = tap('a');
    mic.leave('a');
    await going;
    expect(mic.on, false);
    expect(asked, ['start', 'stop']);
  });

  test('iOS ended it', () async {
    await tap('a');
    await fromIos('stopped', 'background');
    expect(mic.on, false);
    expect(sent.last, {'cmd': 'mic', 'on': false});
  });
}
