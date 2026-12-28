import 'dart:io';

import 'package:flutter_hbb/duo/duo_keypad.dart';
import 'package:flutter_hbb/duo/duo_laptop.dart';
import 'package:flutter_hbb/duo/duo_remote_link.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('what the iPhone keyboard typed', () {
    expect(duoTypedChange('111', '111a'), (0, 'a'));
    expect(duoTypedChange('111', '11'), (1, ''));
    // A suggestion replaces the word.
    expect(duoTypedChange('111teh', '111the '), (2, 'he '));
    expect(duoTypedChange('111', '111'), (0, ''));
    // One delete takes a whole emoji.
    expect(duoTypedChange('111👍🏽', '111'), (1, ''));
    expect(duoTypedChange('111👍', '111👍🏽'), (1, '👍🏽'));
  });

  test('the pointer: exact when slow, far when fast', () {
    expect(duoRemoteGain(20), 1);
    expect(duoRemoteGain(5000), 3.5);
    var last = 0.0;
    for (var v = 0.0; v < 2000; v += 50) {
      expect(duoRemoteGain(v), greaterThanOrEqualTo(last));
      last = duoRemoteGain(v);
    }
  });

  test('DuoDisplay knows every key we send', () {
    final swift =
        File('../host-helper-mac/Sources/DuoDisplay/RemoteInput.swift')
            .readAsStringSync();
    final letters = RegExp(r'\("(\w)", \d+\)')
        .allMatches(swift)
        .map((m) => 'VK_${m[1]!.toUpperCase()}');
    final known = {
      for (final m in RegExp(r'"([^"]+)": \d+').allMatches(swift)) m[1]!,
      ...letters,
      for (var i = 0; i < 10; i++) 'VK_NUMPAD$i',
      for (var i = 1; i < 13; i++) 'VK_F$i',
    };
    final ours = {
      for (final k in [...duoArrowKeys, ...duoNumberKeys])
        if (!k.shift) k.key,
      for (final r in duoLaptopRows)
        for (final k in r)
          if (k.mod == null) ...[k.key, if (k.fnKey != null) k.fnKey!],
      'VK_ESCAPE', 'VK_TAB', 'VK_BACK', 'VK_SPACE', 'VK_V', 'VK_F11', //
    };
    expect(ours.difference(known), isEmpty);
  });
}
