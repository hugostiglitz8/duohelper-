import 'package:flutter/material.dart';
import 'package:flutter_hbb/duo/duo_keyboard.dart';
import 'package:flutter_hbb/duo/duo_library.dart';
import 'package:flutter_test/flutter_test.dart';

// Each answer goes to the question it belongs to, also from older helpers,
// which don't send its number back.
void main() {
  final library = DuoLibrary.instance;
  final sent = <String>[], numbers = <Object?>[];
  void connect() {
    library.features = {'caret', 'enter', 'escape'};
    library.send = (m) {
      sent.add(m['cmd'] as String);
      numbers.add(m['n']);
    };
  }

  setUp(() {
    sent.clear();
    numbers.clear();
    connect();
  });
  tearDown(() {
    library.reset();
    DuoKeyboardHooks.isOpen = null;
    DuoKeyboardHooks.close = null;
  });

  void caret(double y, [int? to]) {
    expect(
        library.handle({
          'type': 'caret',
          'ok': true,
          'at': [0.1, y, 0.1, 0.05],
          if (to != null) 'n': numbers[to]
        }),
        isTrue);
  }

  testWidgets('a reply is delivered once and the timer cannot repeat it',
      (t) async {
    final results = <Rect?>[];
    duoAskCaret(results.add);
    caret(0.2);
    await t.pump(const Duration(milliseconds: 601));
    expect(results, [const Rect.fromLTWH(0.1, 0.2, 0.1, 0.05)]);
  });

  testWidgets('an old caret reply does not answer the newer question',
      (t) async {
    final first = <Rect?>[], second = <Rect?>[];
    duoAskCaret(first.add);
    await t.pump(const Duration(milliseconds: 601));
    expect(first, [null]);
    duoAskCaret(second.add);
    caret(0.2);
    caret(0.8);
    await t.pump(const Duration(milliseconds: 601));
    expect(sent, ['caret', 'caret']);
    expect(second, [const Rect.fromLTWH(0.1, 0.8, 0.1, 0.05)]);
  });

  testWidgets(
      'overlapping caret requests each get their own answer, in any order',
      (t) async {
    final first = <Rect?>[], second = <Rect?>[];
    duoAskCaret(first.add);
    duoAskCaret(second.add);
    caret(0.8, 1);
    caret(0.2, 0);
    await t.pump(const Duration(milliseconds: 601));
    expect(first, [const Rect.fromLTWH(0.1, 0.2, 0.1, 0.05)]);
    expect(second, [const Rect.fromLTWH(0.1, 0.8, 0.1, 0.05)]);
  });

  testWidgets('one-line replies work in order on a single connection',
      (t) async {
    final results = <bool>[];
    duoAskOneLine(results.add);
    duoAskOneLine(results.add);
    library.handle({'type': 'enter', 'done': false});
    library.handle({'type': 'enter', 'done': true});
    expect(results, [false, true]);
  });

  testWidgets('a reconnect forgets the old line question', (t) async {
    final first = <bool>[], second = <bool>[];
    duoAskOneLine(first.add);
    library.reset();
    connect();
    duoAskOneLine(second.add);
    library.handle({'type': 'enter', 'done': true});
    expect(first, isEmpty);
    expect(second, [true]);
  });

  testWidgets('an old Escape does not swallow the new reply after reconnect',
      (t) async {
    var closes = 0;
    DuoKeyboardHooks.isOpen = () => true;
    DuoKeyboardHooks.close = () => closes++;
    duoBeforeEscape();
    expect(sent, ['escape']);
    library.reset();
    connect();
    // Escape uses DateTime.now, not the Flutter test clock. Past the two
    // seconds after which an answer counts as late.
    await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 2100)));
    duoBeforeEscape();
    expect(sent, ['escape', 'escape']);
    library.handle({'type': 'escape', 'done': true});
    expect(closes, 1);
  });
}
