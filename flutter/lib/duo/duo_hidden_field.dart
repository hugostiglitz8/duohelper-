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
//  - that pace is as much as RustDesk's own keys can do, and the owner wanted it
//    faster still (build 128). So once it is fast, our helper presses as many
//    again ([DuoAtEnd.press]): it needs a millisecond for each, nothing piles up

import 'dart:async';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_hbb/common.dart' show gFFI;
import 'package:flutter_hbb/duo/duo_actions.dart' show duoKeyElsewhere;
import 'package:flutter_hbb/duo/duo_keyboard.dart';
import 'package:flutter_hbb/duo/duo_library.dart';

/// A change somewhere among the ones, moved to the end.
class DuoAtEnd extends TextInputFormatter {
  /// The most that a delete of many ones at once may leave the computer to do.
  /// More only if iOS asks so seldom that [pace] can't be kept with them: with 3
  /// each time the fast part was slower than the single ones before it (the owner,
  /// build 126). Even [most] are done in 150 ms.
  static const ahead = 3, most = 5;

  /// So long for each one: 30 a second. As fast as the Mac could was too fast to
  /// stop in time, 20 too slow (the owner). Not under [perKey], or they pile up.
  static const pace = Duration(milliseconds: 33);

  /// It begins slower, 20 a second, for so long.
  static const slowPace = Duration(milliseconds: 50),
      slowFor = Duration(milliseconds: 700);

  /// What a Mac needs for one key press: down and up, 12 ms each, and some more.
  static const perKey = Duration(milliseconds: 30);

  /// With the helper's: 40 a second, and from [fastFrom] on 60. Not more than
  /// [mostMore] of them at once, however seldom iOS asks.
  static const faster = Duration(milliseconds: 25),
      fastest = Duration(microseconds: 16667),
      fastFrom = Duration(milliseconds: 1500);
  static const mostMore = 10;

  /// Delete, so many times, past RustDesk.
  @visibleForTesting
  static void Function(int n) press = duoDeleteMore;

  // Not the time of day, which can be set back.
  static final _watch = Stopwatch()..start();
  @visibleForTesting
  static Duration Function()? clock;

  /// When there is time for the next one.
  static Duration _free = Duration.zero;

  /// iOS takes words: since when, and the last time.
  static Duration _words = Duration.zero, _word = -const Duration(hours: 1);

  /// What there was time for by now, less what went.
  static double _owed = 0;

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
    final since = now - _word;
    final first = since > const Duration(seconds: 1);
    if (first) _words = now;
    _word = now;
    if (first) _owed = 0;
    if (first && typed > 0) {
      _free += perKey * typed;
      return typed;
    }
    final slow = now - _words < slowFor;
    final each = slow ? slowPace : pace;
    final waiting = ((_free - now).inMilliseconds / each.inMilliseconds).ceil();
    final int goes = first
        ? ahead
        : (since.inMilliseconds / each.inMilliseconds)
            .ceil()
            .clamp(ahead, most);
    final int n = min(wanted, max(0, goes - waiting));
    _free += each * n;
    if (!first && !slow) _more(n, wanted, typed, since, now - _words);
    return n;
  }

  /// [n] go RustDesk's way: the rest of what there was time for goes the helper's.
  static void _more(
      int n, int wanted, int typed, Duration since, Duration held) {
    // Only among the ones, where nobody has to know how many went. What was typed
    // here becomes ones too, if it is still held.
    if (typed > 0) {
      scheduleMicrotask(() => DuoKeyboardHooks.startOver?.call());
      return;
    }
    final each = held < fastFrom ? faster : fastest;
    _owed += since.inMicroseconds / each.inMicroseconds - n;
    final int more = _owed.floor().clamp(0, min(mostMore, wanted));
    _owed = (_owed - more).clamp(-most.toDouble(), 1.0);
    if (more > 0) press(more);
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

/// Mac, Windows or Linux, if our helper is there and nothing is held: else it is
/// RustDesk's pace.
void duoDeleteMore(int n) {
  final lib = DuoLibrary.instance, m = gFFI.inputModel;
  if (duoKeyElsewhere != null || !lib.features.contains('remote')) return;
  if (!m.keyboardPerm || m.command || m.ctrl || m.alt || m.shift) return;
  for (var i = 0; i < n; i++) {
    lib.send?.call({'cmd': 'input', 'k': 'key', 'key': 'VK_BACK'});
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
