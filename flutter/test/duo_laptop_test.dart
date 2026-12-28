import 'dart:ui';

import 'package:flutter_hbb/duo/duo_cards.dart';
import 'package:flutter_hbb/duo/duo_laptop.dart';
import 'package:flutter_hbb/duo/duo_library.dart';
import 'package:flutter_hbb/duo/duo_menus.dart';
import 'package:flutter_hbb/duo/duo_status.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const open = Size(669, 951);
  DuoKey key(String cap) =>
      duoLaptopRows.expand((r) => r).firstWhere((k) => k.cap == cap);

  test('laptop mode only on the open phone, upright', () {
    expect(duoLaptopSplit(open, null, false), null);
    expect(duoLaptopSplit(open, null, true), const DuoLaptopSplit(455, 496));
    expect(duoLaptopSplit(const Size(951, 669), null, true), null);
    expect(duoLaptopSplit(const Size(466, 678), null, true), null);
  });

  test('half folded, the desktop keeps the size it has flat', () {
    const fold = Rect.fromLTWH(0, 455.5, 669, 40);
    expect(duoLaptopSplit(open, fold, true), duoLaptopSplit(open, null, true));
  });

  test('the buttons stay above the camera when the phone lies on its side', () {
    expect(duoRailSpan(169, 2, 383, 466), (8, 383)); // on its side
    expect(duoRailSpan(169, 174, 644, 678), (180, 678)); // upright
    expect(duoRailSpan(12, 0, 0, 951), (12, 951)); // open
  });

  test('every row is as wide as the others', () {
    for (final r in duoLaptopRows) {
      expect(r.fold(0.0, (w, k) => w + k.width), 14.5);
    }
  });

  test('characters, and key names for shortcuts', () {
    expect(duoKeyToSend(key('A')), ('a', true));
    expect(duoKeyToSend(key('A'), shift: true), ('A', true));
    expect(duoKeyToSend(key('A'), caps: true), ('A', true));
    expect(duoKeyToSend(key('A'), caps: true, shift: true), ('a', true));
    expect(duoKeyToSend(key('A'), shortcut: true), ('VK_A', false));
    expect(duoKeyToSend(key('2')), ('2', true));
    expect(duoKeyToSend(key('2'), caps: true), ('2', true));
    expect(duoKeyToSend(key('2'), shift: true), ('@', true));
    expect(duoKeyToSend(key('2'), fn: true), ('VK_F2', false));
    expect(duoKeyToSend(key('esc'), fn: true), ('`', true));
    expect(duoKeyToSend(key('space')), ('VK_SPACE', false));
    expect(duoKeyToSend(key('up'), shift: true), ('VK_UP', false));
  });

  test('cards: newer to the right, older piled up on the left', () {
    expect(duoCardX(0), 0);
    expect(duoCardX(-1), greaterThan(1));
    final left = [for (var d = 1; d < 5; d++) duoCardX(d.toDouble())];
    for (var i = 1; i < left.length; i++) {
      expect(left[i], lessThan(left[i - 1]));
    }
    expect(left.last, greaterThan(-1.2));
  });

  test('menus are asked for and matched by path', () async {
    final sent = <Map<String, dynamic>>[];
    DuoLibrary.instance.send = sent.add;
    final top = DuoMenus.instance.read(const []);
    final file = DuoMenus.instance.read(const [2], pid: 7);
    expect(sent, [
      {'cmd': 'menu', 'path': []},
      {
        'cmd': 'menu',
        'path': [2],
        'pid': 7
      },
    ]);
    // Out of order.
    DuoMenus.instance.handle({
      'type': 'menu',
      'ok': true,
      'pid': 7,
      'app': 'Safari',
      'path': [2],
      'items': [
        {'i': 0, 't': 'Save', 'on': true, 'key': '⌘S'},
        {'i': 1, 'sep': true},
      ]
    });
    final page = (await file)!;
    expect(page.items.first.keys, '⌘S');
    expect(page.items.last.line, true);
    DuoMenus.instance
        .handle({'type': 'menu', 'ok': false, 'path': [], 'items': []});
    expect(await top, null);
    DuoLibrary.instance.send = null;
  });

  test('the keys come and go by themselves unless they were asked for', () {
    final t = DuoLaptopTyping();
    expect(t.shown, false); // the trackpad first
    t.auto(true);
    expect(t.shown, true);
    t.auto(false, busy: true); // a ⌘-click beside the text
    expect(t.shown, true);
    t.auto(false);
    expect(t.shown, false);
    t.switchTo(true);
    t.auto(false);
    expect(t.shown, true);
    t.switchTo(false);
    t.auto(true); // and the rules are back
    expect(t.shown, true);
  });
}
