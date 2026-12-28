import 'package:flutter/material.dart';
import 'package:flutter_hbb/duo/duo_pill.dart';
import 'package:flutter_hbb/models/input_model.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('modifiers go down before the mouse button and come up after it', () {
    final log = <String>[];
    final h = DuoPillHold((p, d) => log.add('$p $d'));
    final b = DuoPillButton(
        mods: [kDuoCmd, kDuoShift], keys: [0x2C], mouse: MouseButtons.right);
    h.press(b);
    expect(h.mouse, true);
    h.release(b);
    expect(log, [
      '$kDuoShift true', '$kDuoCmd true', '44 true', //
      'MouseButtons.right true', 'MouseButtons.right false',
      '44 false', '$kDuoCmd false', '$kDuoShift false',
    ]);
    expect(h.mouse, false);
  });

  test('a key two buttons share stays down until both are up', () {
    final log = <String>[];
    final h = DuoPillHold((p, d) => log.add('$p $d'));
    final shift = DuoPillButton(mods: [kDuoShift]);
    final turn = DuoPillButton(mods: [kDuoShift], mouse: MouseButtons.right);
    h
      ..press(shift)
      ..press(turn)
      ..release(shift);
    expect(log, ['$kDuoShift true', 'MouseButtons.right true']);
    h
      ..release(turn)
      ..release(turn);
    expect(log.length, 4);
    expect(h.isDown(kDuoShift), false);
  });

  test('a tap keeps a key down only if it stays; leaving lets go', () async {
    final pill = DuoPill.instance;
    final log = <String>[];
    pill.sample = log.add;
    final shift = DuoPillButton(mods: [kDuoShift], stays: true);
    final right = DuoPillButton(mouse: MouseButtons.right);
    pill
      ..touch(shift)
      ..lift(shift);
    expect((pill.isLocked(shift), log.join(',')), (true, '⇧ down'));
    pill
      ..touch(right)
      ..lift(right);
    expect(pill.isDown(right), false);
    pill
      ..touch(shift)
      ..lift(shift);
    expect(log.last, '⇧ up');

    // Held for longer: up with the finger.
    pill.touch(shift);
    await Future.delayed(const Duration(milliseconds: 350));
    pill.lift(shift);
    expect((pill.isDown(shift), log.last), (false, '⇧ up'));

    pill
      ..touch(shift)
      ..lift(shift)
      ..touch(right);
    pill.didChangeAppLifecycleState(AppLifecycleState.inactive);
    expect((pill.isDown(shift), pill.holdsMouse), (false, false));
    pill.lift(right); // the finger was still on it
    expect(log.where((l) => l.endsWith('down')).length,
        log.where((l) => l.endsWith('up')).length);
  });

  test('settings come back as they were, bad ones are left alone', () {
    final pill = DuoPill.instance;
    pill.sets['org.blender'] = [
      DuoPillButton(mods: [kDuoShift], keys: [0x04], mouse: MouseButtons.wheel)
    ];
    pill.names['org.blender'] = 'Blender';
    pill.when = DuoPillWhen.always;
    final w = pill.written;
    pill
      ..sets = {}
      ..names = {}
      ..when = DuoPillWhen.off
      ..read(w);
    expect(pill.written, w);
    expect(pill.keyFor('org.blender'), 'org.blender');
    expect(pill.keyFor('com.apple.finder'), '');
    pill.read('{"sets": 3}');
    expect(pill.written, w);
  });

  test('every key is there once and has a name', () {
    final all = [
      for (final r in kDuoPillKeys)
        for (final (k, _) in r) k
    ];
    expect(all.toSet().length, all.length);
    // Letters and digits.
    expect([for (var k = 0x04; k <= 0x27; k++) k].every(all.contains), true);
    expect(DuoPillButton(mods: [kDuoCtrl], mouse: MouseButtons.right).text(),
        'Control + right button');
    expect(duoKeyName(kDuoCmd, mac: false), '⊞');
  });
}
