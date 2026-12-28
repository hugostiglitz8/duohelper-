import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/duo/duo_editor_text.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  DuoTextController rich() => DuoTextController('one two three', runs: [
        {'n': 4, 'f': 'Helvetica', 'z': 12},
        {'n': 3, 'f': 'Helvetica', 'z': 12, 'b': true},
        {'n': 6, 'f': 'Helvetica', 'z': 12},
      ]);
  void type(DuoTextController c, int at, String s) =>
      c.value = TextEditingValue(
          text: c.text.replaceRange(at, at, s),
          selection: TextSelection.collapsed(offset: at + s.length));
  List<int> lengths(DuoTextController c) =>
      [for (final r in c.runs) r['n'] as int];

  test('typing keeps the looks, and is no change of them', () {
    final c = rich();
    type(c, 7, 'X');
    expect(c.text, 'one twoX three');
    expect(lengths(c), [4, 4, 6]);
    expect(c.restyled, false);
    c.value = const TextEditingValue(text: 'one three');
    expect(c.runs.fold<int>(0, (a, r) => a + (r['n'] as int)), 9);
  });

  test('a letter in front of the same letter in bold is not bold', () {
    final c = rich();
    type(c, 4, 'to');
    type(c, 6, 't');
    expect(c.text, 'one tottwo three');
    expect(lengths(c), [7, 3, 6]);
  });

  test('bold on a selection and off again', () {
    final c = rich();
    c.selection = const TextSelection(baseOffset: 0, extentOffset: 13);
    expect(c.has(DuoMark.bold), false);
    c.toggle(DuoMark.bold);
    expect(c.has(DuoMark.bold), true);
    expect(lengths(c), [13]);
    c.toggle(DuoMark.bold);
    expect(c.has(DuoMark.bold), false);
    expect(c.restyled, true);
    c.undo();
    c.undo();
    expect(lengths(c), [4, 3, 6]);
  });

  test('without a selection: for what is typed next', () {
    final c = rich();
    c.selection = const TextSelection.collapsed(offset: 13);
    c.toggle(DuoMark.italic);
    type(c, 13, 'a');
    type(c, 14, 'b');
    expect(c.runs.last, {'n': 2, 'f': 'Helvetica', 'z': 12.0, 'i': true});
  });

  test('undo and redo', () {
    final c = DuoTextController('');
    expect(c.canUndo, false);
    for (final (i, l) in 'ab c'.split('').indexed) {
      type(c, i, l);
    }
    expect(c.text, 'ab c');
    c.undo();
    expect(c.text, 'ab');
    c.undo();
    expect(c.text, '');
    expect(c.canUndo, false);
    c.redo();
    c.redo();
    expect(c.text, 'ab c');
    expect(c.canRedo, false);
  });

  test('lists on and off keep the looks of the words', () {
    final c = rich();
    c.selection = const TextSelection.collapsed(offset: 5);
    c.toggleList(numbers: false);
    expect(c.text, '\t•\tone two three');
    expect(lengths(c), [7, 3, 6]);
    expect(c.list, false);
    c.toggleList(numbers: true);
    expect(c.text, '\t1.\tone two three');
    c.toggleList(numbers: true);
    expect(c.text, 'one two three');
    expect(lengths(c), [4, 3, 6]);
  });

  test('return goes on with a list and ends it on an empty line', () {
    final f = DuoListTyping();
    TextEditingValue at(String t, [int? i]) => TextEditingValue(
        text: t, selection: TextSelection.collapsed(offset: i ?? t.length));
    var v = f.formatEditUpdate(at('\t1.\ta'), at('\t1.\ta\n'));
    expect(v.text, '\t1.\ta\n\t2.\t');
    v = f.formatEditUpdate(v, at('${v.text}\n'));
    expect(v.text, '\t1.\ta\n');
    expect(f.formatEditUpdate(at('a'), at('a\n')).text, 'a\n');
  });

  test('a text whose looks do not fit stays plain', () {
    final c = DuoTextController('abc', runs: [
      {'n': 2, 'f': '', 'z': 12}
    ]);
    expect(c.rich, false);
  });
}
