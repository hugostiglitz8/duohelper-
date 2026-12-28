// DuoDesk: RustDesk's hidden text field, which takes what the iPhone keyboard
// types. It is full of ones, and RustDesk compares its text before and after,
// counting on the cursor being at the end. Sliding on the space bar moves that
// cursor in between the ones: then a letter arrived as "1", with the last word
// after it, and delete did nothing (the owner, build 103). So:
//  - after a slide the field starts over, with the cursor at the end
//  - whatever still happens further up counts as done at the end ([DuoAtEnd])
//  - delete held down goes on word by word after a while, and to iOS all those
//    ones are one word: it took up to a thousand of them at once, and each was a
//    key press that the computer still had to work off when the finger had long
//    let go (the owner, build 118: "got stuck"). Five at a time still ran on for a
//    beat (build 120): RustDesk on a Mac takes 24 ms or more for each, and iOS
//    may ask for the next word before that. It was too fast to control, too. So
//    we set the pace.

import 'dart:async';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_hbb/duo/duo_keyboard.dart';

/// A change somewhere among the ones, moved to the end.
class DuoAtEnd extends TextInputFormatter {
  /// The most that a delete of many ones at once may leave the computer to do.
  static const ahead = 3;

  /// So long for each one: 30 a second. As fast as the Mac could was too fast to
  /// stop in time, 20 too slow (the owner). Not under [perKey], or they pile up.
  static const pace = Duration(milliseconds: 33);

  /// It begins half as fast, for so long.
  static const slowPace = Duration(milliseconds: 66),
      slowFor = Duration(milliseconds: 1000);

  /// What a Mac needs for one key press: down and up, 12 ms each, and some more.
  static const perKey = Duration(milliseconds: 30);

  // Not the time of day, which can be set back.
  static final _watch = Stopwatch()..start();
  @visibleForTesting
  static Duration Function()? clock;

  /// When there is time for the next one.
  static Duration _free = Duration.zero;

  /// iOS takes words: since when, and the last time.
  static Duration _words = Duration.zero, _word = -const Duration(hours: 1);

  /// How many of [wanted] go now: always one for a single delete. [typed] of them
  /// aren't ones, but were typed here: a word that iOS takes back once goes whole,
  /// only one after the other is a held delete.
  static int _room(int wanted, int typed) {
    if (wanted < 1) return 0;
    final now = clock?.call() ?? _watch.elapsed;
    if (_free < now) _free = now;
    if (wanted == 1) {
      _free += pace;
      return 1;
    }
    final first = now - _word > const Duration(seconds: 1);
    if (first) _words = now;
    _word = now;
    if (first && typed > 0) {
      _free += perKey * typed;
      return typed;
    }
    final slow = now - _words < slowFor;
    final each = slow ? slowPace : pace;
    final waiting = ((_free - now).inMilliseconds / each.inMilliseconds).ceil();
    final int n = min(wanted, max(0, (slow ? 2 : ahead) - waiting));
    _free += each * n;
    return n;
  }

  /// [newValue] is [was] with something cut off its end.
  static TextEditingValue _cut(String was, TextEditingValue newValue) {
    final now = newValue.text;
    var ones = now.length;
    while (ones < was.length && was[ones] == '1') {
      ones++;
    }
    // Whole characters: an emoji is several of the text's units.
    final gone = was.substring(now.length).characters;
    final n = _room(gone.length, was.substring(ones).characters.length);
    if (n == gone.length) return newValue;
    final text = now + gone.skipLast(n).string;
    return TextEditingValue(
        text: text, selection: TextSelection.collapsed(offset: text.length));
  }

  @override
  TextEditingValue formatEditUpdate(
      TextEditingValue oldValue, TextEditingValue newValue) {
    final was = oldValue.text, now = newValue.text, at = newValue.selection;
    if (newValue.isComposingRangeValid || was.isEmpty || !at.isValid)
      return newValue;
    if (at.extentOffset >= now.length) {
      return was.startsWith(now) ? _cut(was, newValue) : newValue;
    }
    // The new text ends where the cursor is now, and all after it is unchanged.
    final after = now.length - at.extentOffset;
    if (after > was.length ||
        was.substring(was.length - after) != now.substring(at.extentOffset)) {
      return newValue;
    }
    var from = 0;
    final most = was.length - after < at.extentOffset
        ? was.length - after
        : at.extentOffset;
    while (from < most && was[from] == now[from]) {
      from++;
    }
    final typed = now.substring(from, at.extentOffset);
    final gone = was.length - after - from;
    // A selection of ones is nothing on the computer: one key press.
    final text = typed.isEmpty && gone > 0
        ? was.substring(0, was.length - 1)
        : was + typed;
    return TextEditingValue(
        text: text, selection: TextSelection.collapsed(offset: text.length));
  }
}

/// Something was typed: the keys latched above the keyboard let go (the owner).
final duoTyped = ValueNotifier<int>(0);

/// After RustDesk has sent it, so ⌘ still counts for this one.
void duoKeyTyped() => duoTyped.value++;

Timer? _again;

/// The slide on the space bar is over. A moment later, as iOS puts its cursor
/// down first.
void duoCaretToEnd() {
  _again?.cancel();
  DuoKeyboardHooks.startOver?.call();
  _again = Timer(const Duration(milliseconds: 60),
      () => DuoKeyboardHooks.startOver?.call());
}
