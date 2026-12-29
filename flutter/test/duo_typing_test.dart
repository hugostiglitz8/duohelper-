import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_hbb/duo/duo_hidden_field.dart';
import 'package:flutter_hbb/duo/duo_keybar.dart';
import 'package:flutter_hbb/duo/duo_keyboard.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TextEditingValue at(String t, int i) =>
      TextEditingValue(text: t, selection: TextSelection.collapsed(offset: i));
  String typed(TextEditingValue was, TextEditingValue now) =>
      DuoAtEnd().formatEditUpdate(was, now).text;

  test('typing and deleting in the middle count as at the end', () {
    expect(typed(at('1111', 2), at('11x11', 3)), '1111x');
    expect(typed(at('1111', 2), at('111', 1)), '111');
    expect(typed(at('1111', 4), at('1111a', 5)), '1111a');
    expect(typed(at('1111', 4), at('111', 3)), '111');
  });

  test('a held delete keeps its pace', () {
    var now = const Duration(hours: 1);
    DuoAtEnd.clock = () => now;
    addTearDown(() => DuoAtEnd.clock = null);
    DuoAtEnd.press = (_) {};
    void wait(int ms) => now += Duration(milliseconds: ms);
    final ones = '1' * 1024;
    // Held for [ms], iOS takes the whole run for one word every [step].
    int held(int ms, int step) {
      wait(5000);
      var t = ones;
      for (var i = 0; i < ms; i += step) {
        final next = typed(at(t, t.length), at('', 0));
        expect(t.length - next.length, lessThanOrEqualTo(DuoAtEnd.most));
        t = next;
        wait(step);
      }
      return 1024 - t.length;
    }

    for (final step in [30, 50, 90, 160]) {
      // First about 20 a second, then at most 30.
      expect(held(700, step), inInclusiveRange(11, 18), reason: '$step');
      expect(held(3000, step) - held(1000, step), inInclusiveRange(54, 66),
          reason: '$step');
    }
    // And the helper's on top: none while it is slow, together 40 a second and
    // then 60. When iOS stops asking, they stop.
    var more = 0;
    DuoAtEnd.press = (n) {
      expect(n, inInclusiveRange(1, DuoAtEnd.mostMore));
      more += n;
    };
    addTearDown(() => DuoAtEnd.press = duoDeleteMore);
    int all(int ms, int step) {
      more = 0;
      final n = held(ms, step);
      return n + more;
    }

    for (final step in [30, 50, 90, 160]) {
      all(690, step);
      expect(more, 0, reason: '$step');
      expect(all(3500, step) - all(2000, step), inInclusiveRange(80, 100),
          reason: '$step');
      expect(all(1450, step) - all(750, step), inInclusiveRange(20, 38),
          reason: '$step');
    }
    // However seldom iOS asks, not slower than single ones (10 a second).
    expect(held(3000, 250), greaterThan(50));
    // What was typed goes as iOS says, with the ones before it if it wants.
    wait(5000);
    expect(typed(at('${ones}hello there', 1035), at('${ones}hello ', 1030)),
        '${ones}hello ');
    wait(5000);
    expect(typed(at('${ones}hello', 1029), at('', 0)), ones);
    // One at a time always goes.
    for (var i = 0; i < 9; i++) {
      expect(typed(at(ones, 1024), at('1' * 1023, 1023)).length, 1023);
    }
  });

  test('held in what was just typed: nothing piles up', () {
    var now = const Duration(hours: 2);
    DuoAtEnd.clock = () => now;
    addTearDown(() => DuoAtEnd.clock = null);
    final ones = '1' * 1024;
    for (final step in [60, 100, 200]) {
      now += const Duration(seconds: 5);
      var t = ones + 'some words 👍🏽 and on '.trimRight().padRight(22) * 15;
      final all = t.characters.length;
      var macFree = now;
      for (var ms = 0; ms < 4000; ms += step) {
        // iOS takes the last word, with the space after it.
        final to = t.trimRight().lastIndexOf(' ') + 1;
        final next = typed(at(t, t.length), at(t.substring(0, to), to));
        expect(t, startsWith(next));
        final keys = t.characters.length - next.characters.length;
        if (macFree < now) macFree = now;
        macFree += DuoAtEnd.perKey * keys;
        t = next;
        // Let go now: this much would still come. The first word goes whole.
        if (ms > 500) {
          expect((macFree - now).inMilliseconds, lessThanOrEqualTo(150),
              reason: '$step, $ms');
        }
        now += Duration(milliseconds: step);
      }
      // Never slower than one by one, 10 a second, nor faster than 30.
      expect(all - t.characters.length, inInclusiveRange(40, 120));
    }
    // One swiped word that iOS takes back, and one it corrects: at once.
    now += const Duration(seconds: 5);
    expect(
        typed(at('${ones}a swiped', 1032), at('${ones}a ', 1026)), '${ones}a ');
    expect(typed(at('${ones}teh', 1027), at('${ones}the', 1027)), '${ones}the');
  });

  testWidgets('held on past the first words typed here: ones from there',
      (t) async {
    var now = const Duration(hours: 3), over = 0;
    DuoAtEnd.clock = () => now;
    DuoAtEnd.press = (_) => fail('not while it is known text');
    DuoKeyboardHooks.startOver = () => over++;
    addTearDown(() {
      DuoAtEnd.clock = null;
      DuoAtEnd.press = duoDeleteMore;
      DuoKeyboardHooks.startOver = null;
    });
    var text = '1' * 1024 + 'word ' * 20;
    for (var i = 0; i < 12 && over == 0; i++) {
      final to = text.trimRight().lastIndexOf(' ') + 1;
      text = typed(at(text, text.length), at(text.substring(0, to), to));
      await t.pump();
      now += const Duration(milliseconds: 100);
    }
    expect(over, 1);
    expect(
        now - const Duration(hours: 3), greaterThanOrEqualTo(DuoAtEnd.slowFor));
  });

  test('a latched key goes off after one key, a held one when let go', () {
    final l = DuoLatch(), t = DateTime(2026);
    Duration ms(int n) => Duration(milliseconds: n);
    final m = DuoMod.ctrl;
    l
      ..down(m, t)
      ..up(m, t.add(ms(100)));
    expect(l.on(m), true);
    l.typed();
    expect(l.on(m), false);
    l
      ..down(m, t)
      ..typed()
      ..typed();
    expect(l.on(m), true);
    l.up(m, t.add(ms(100)));
    expect(l.on(m), false);
  });

  // Our line in RustDesk's file: an update could lose it without an error.
  test('RustDesk deletes an emoji with one key', () {
    final page = File('lib/mobile/pages/remote_page.dart').readAsStringSync();
    expect(
        page,
        matches(RegExp(r'i < subOldValue\.substring\(common\)'
            r'\.characters\.length; \+\+i\) \{\s*'
            r"inputModel\.inputKey\('VK_BACK'\)")));
    for (final e in ['b', '😀', '👍🏽', '👨‍👩‍👧']) {
      expect(e.characters.length, 1);
    }
  });
}
