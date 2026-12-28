import 'package:flutter/widgets.dart';
import 'package:flutter_hbb/duo/duo_keybar.dart';
import 'package:flutter_hbb/duo/duo_keypad.dart';
import 'package:flutter_hbb/duo/duo_rail.dart';
import 'package:flutter_hbb/duo/duo_actions.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final t = DateTime(2026);
  DateTime ms(int n) => t.add(Duration(milliseconds: n));

  test('a tap latches a key, the next one lets it go', () {
    final l = DuoLatch();
    l.down(DuoMod.shift, ms(0));
    expect(l.on(DuoMod.shift), true);
    l.up(DuoMod.shift, ms(90));
    expect(l.on(DuoMod.shift), true);
    l.down(DuoMod.shift, ms(900));
    expect(l.on(DuoMod.shift), true);
    l.up(DuoMod.shift, ms(990));
    expect(l.on(DuoMod.shift), false);
  });

  test('held, it is on until the finger leaves', () {
    final l = DuoLatch();
    l.down(DuoMod.cmd, ms(0));
    l.down(DuoMod.alt, ms(50));
    l.up(DuoMod.alt, ms(100));
    l.up(DuoMod.cmd, ms(800));
    expect(l.on(DuoMod.cmd), false);
    expect(l.on(DuoMod.alt), true);
  });

  test('groups keep apart and on the screen', () {
    expect(duoRailFit([148, 290], [102, 164], 8, 670), [148, 290]);
    expect(duoRailFit([148, 290], [48, 164], 250, 670), [250, 308]);
    expect(duoRailFit([100, 600], [48, 102], 8, 650), [100, 548]);
    expect(duoRailFit([0, 0], [100, 100], 0, 150), null);
  });

  test('sliding to a keypad', () {
    final p = DuoKeypadPlace(const Rect.fromLTWH(394, 402, 48, 48));
    expect(p.at(const Offset(418, 426)), null);
    expect(p.at(p.centers[0]), 0);
    expect(p.at(p.centers[2] + const Offset(5, 40)), 2);
    expect(p.at(const Offset(40, 426)), null);
  });

  test('no two keys overlap', () {
    for (final keys in [duoArrowKeys, duoNumberKeys]) {
      final r = [for (final k in keys) Rect.fromLTWH(k.x, k.y, k.w, k.h)];
      for (var i = 0; i < r.length; i++) {
        for (var j = 0; j < i; j++) {
          expect(r[i].deflate(0.01).overlaps(r[j]), false);
        }
      }
    }
  });

  test('only Control and an arrow goes through DuoDisplay', () {
    String? k(String key, {bool cmd = false, bool ctrl = true}) =>
        duoSpacesKey(key, cmd: cmd, ctrl: ctrl, alt: false, shift: false);
    expect(k('VK_UP'), 'mission');
    expect(k('VK_LEFT'), 'left');
    expect(k('VK_UP', cmd: true), null);
    expect(k('VK_UP', ctrl: false), null);
    expect(k('VK_A'), null);
  });
}
