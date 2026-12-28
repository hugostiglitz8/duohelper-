// DuoDesk: the text in the clean editor (duo_editor.dart) and how it looks:
// fonts, bold and so on, lists, undo. Knows nothing about the computer.

import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// How a letter looks on the computer. Sizes are the computer's points.
@immutable
class DuoLook {
  final String font;
  final double size;
  final bool bold, italic, under, strike;
  const DuoLook(
      {this.font = '',
      this.size = 12,
      this.bold = false,
      this.italic = false,
      this.under = false,
      this.strike = false});

  DuoLook.of(Map<String, dynamic> m)
      : font = m['f'] as String? ?? '',
        size = (m['z'] as num? ?? 12).toDouble(),
        bold = m['b'] == true,
        italic = m['i'] == true,
        under = m['u'] == true,
        strike = m['s'] == true;

  Map<String, dynamic> get json => {
        'f': font,
        'z': size,
        if (bold) 'b': true,
        if (italic) 'i': true,
        if (under) 'u': true,
        if (strike) 's': true,
      };

  DuoLook copy(
          {String? font,
          double? size,
          bool? bold,
          bool? italic,
          bool? under,
          bool? strike}) =>
      DuoLook(
          font: font ?? this.font,
          size: size ?? this.size,
          bold: bold ?? this.bold,
          italic: italic ?? this.italic,
          under: under ?? this.under,
          strike: strike ?? this.strike);

  @override
  bool operator ==(Object o) =>
      o is DuoLook &&
      font == o.font &&
      size == o.size &&
      bold == o.bold &&
      italic == o.italic &&
      under == o.under &&
      strike == o.strike;
  @override
  int get hashCode => Object.hash(font, size, bold, italic, under, strike);
}

enum DuoMark { bold, italic, under, strike }

/// Start of a line in a list, as Mac text has it: "\t•\t" or "\t1.\t".
final _marker = RegExp(r'^\t?(?:([•◦▪⁃-])|(\d{1,3})\.)[\t ]');

class _Step {
  final TextEditingValue value;
  final List<DuoLook> looks;
  const _Step(this.value, this.looks);
}

class DuoTextController extends TextEditingController {
  /// One for every UTF-16 unit; null: this field has no formatting.
  List<DuoLook>? _looks;

  /// The size most of the text has, shown as [shown].
  final DuoLook base;
  static const double shown = 17;

  /// The look was changed here, not only words.
  bool restyled = false;

  /// For what is typed next, until the cursor goes elsewhere.
  DuoLook? _next;

  final List<_Step> _undo = [], _redo = [];
  DateTime _typed = DateTime(0);

  DuoTextController._(TextEditingValue v, this._looks, this.base)
      : super.fromValue(v);

  factory DuoTextController(String text,
      {int? from, int? to, List<Map<String, dynamic>>? runs}) {
    List<DuoLook>? looks;
    var base = const DuoLook(font: 'Helvetica');
    if (runs != null) {
      looks = [
        for (final r in runs)
          ...List.filled(max(0, r['n'] as int), DuoLook.of(r))
      ];
      if (looks.length != text.length) {
        looks = null;
      } else if (looks.isNotEmpty) {
        final count = <DuoLook, int>{};
        for (final l in looks) {
          final k = DuoLook(font: l.font, size: l.size);
          count[k] = (count[k] ?? 0) + 1;
        }
        base = count.entries.reduce((a, b) => b.value > a.value ? b : a).key;
      }
    }
    final n = text.length;
    return DuoTextController._(
        TextEditingValue(
            text: text,
            selection: TextSelection(
                baseOffset: min(from ?? n, n), extentOffset: min(to ?? n, n))),
        looks,
        base);
  }

  bool get rich => _looks != null;

  /// All of [o]'s text, instead of what is here. Undo brings that back.
  void takeFrom(DuoTextController o) {
    _keep(value);
    _redo.clear();
    _typed = DateTime(0);
    if (_looks != null) {
      _looks = [...o._looks ?? List.filled(o.text.length, base)];
      restyled = true;
    }
    _cache = null;
    _next = null;
    super.value = TextEditingValue(
        text: o.text,
        selection: TextSelection.collapsed(
            offset: o.selection.isValid
                ? o.selection.extentOffset
                : o.text.length));
  }

  /// For the computer.
  List<Map<String, dynamic>> get runs => [
        for (final (a, b, l) in _runs) {'n': b - a, ...l.json}
      ];

  List<(int, int, DuoLook)>? _cache;
  List<(int, int, DuoLook)> get _runs {
    if (_cache != null) return _cache!;
    final l = _looks!, out = <(int, int, DuoLook)>[];
    for (var i = 0; i < l.length;) {
      var j = i;
      while (j < l.length && l[j] == l[i]) {
        j++;
      }
      out.add((i, j, l[i]));
      i = j;
    }
    return _cache = out;
  }

  // ------------------------------------------------------------------ typing

  @override
  set value(TextEditingValue v) {
    final was = value;
    if (v.text == was.text) {
      if (v.selection != was.selection) _next = null;
      super.value = v;
      return;
    }
    final (a, z) = _same(was.text, v.text, v.selection.extentOffset);
    // Typing goes back in pieces, not letter by letter.
    final now = DateTime.now();
    final letter = (v.text.length - was.text.length).abs() <= 1;
    final space = v.text.length > a && ' \n'.contains(v.text[a]);
    if (!letter ||
        space ||
        _undo.isEmpty ||
        now.difference(_typed).inMilliseconds > 1500) {
      _keep(was);
    }
    _typed = now;
    _redo.clear();
    final l = _looks;
    if (l != null) {
      final added = v.text.length - a - z;
      _looks = [
        ...l.take(a),
        ...List.filled(added, _next ?? _at(a)),
        ...l.skip(l.length - z)
      ];
      _cache = null;
    }
    super.value = v;
  }

  /// How much is the same at the start and at the end. What is after the
  /// [cursor] goes first: "e" typed before "exact" is the first of the two.
  static (int, int) _same(String a, String b, int cursor) {
    var i = 0, z = 0;
    final n = min(a.length, b.length);
    final after = cursor < 0 ? 0 : min(n, b.length - cursor);
    while (z < after &&
        a.codeUnitAt(a.length - 1 - z) == b.codeUnitAt(b.length - 1 - z)) {
      z++;
    }
    while (i < n - z && a.codeUnitAt(i) == b.codeUnitAt(i)) {
      i++;
    }
    while (z < n - i &&
        a.codeUnitAt(a.length - 1 - z) == b.codeUnitAt(b.length - 1 - z)) {
      z++;
    }
    return (i, z);
  }

  /// What is typed at [i] looks like the letter before it.
  DuoLook _at(int i) {
    final l = _looks;
    if (l == null || l.isEmpty) return base;
    return i > 0 ? l[min(i, l.length) - 1] : l.first;
  }

  // -------------------------------------------------------------------- undo

  bool get canUndo => _undo.isNotEmpty;
  bool get canRedo => _redo.isNotEmpty;

  void _keep(TextEditingValue v) {
    _undo.add(_Step(v, _looks ?? const []));
    if (_undo.length > 200) _undo.removeAt(0);
  }

  void undo() => _go(_undo, _redo);
  void redo() => _go(_redo, _undo);

  void _go(List<_Step> from, List<_Step> to) {
    if (from.isEmpty) return;
    to.add(_Step(value, _looks ?? const []));
    final s = from.removeLast();
    if (_looks != null) _looks = s.looks;
    _cache = null;
    _next = null;
    _typed = DateTime(0);
    super.value = s.value.copyWith(composing: TextRange.empty);
  }

  // -------------------------------------------------------------- formatting

  /// Of the selection, or of what would be typed.
  DuoLook get look {
    final s = selection;
    if (_looks == null || !s.isValid) return base;
    if (s.isCollapsed) return _next ?? _at(s.start);
    return _looks![min(s.start, _looks!.length - 1)];
  }

  static bool _has(DuoLook l, DuoMark m) => switch (m) {
        DuoMark.bold => l.bold,
        DuoMark.italic => l.italic,
        DuoMark.under => l.under,
        DuoMark.strike => l.strike,
      };

  /// All of the selection has it.
  bool has(DuoMark m) {
    final s = selection;
    if (_looks == null || !s.isValid || s.isCollapsed) return _has(look, m);
    return _looks!.getRange(s.start, s.end).every((l) => _has(l, m));
  }

  void toggle(DuoMark m) {
    final on = !has(m);
    change((l) => switch (m) {
          DuoMark.bold => l.copy(bold: on),
          DuoMark.italic => l.copy(italic: on),
          DuoMark.under => l.copy(under: on),
          DuoMark.strike => l.copy(strike: on),
        });
  }

  /// The selection, or without one what is typed next; [lines]: whole lines.
  void change(DuoLook Function(DuoLook) f, {bool lines = false}) {
    final l = _looks;
    if (l == null || !selection.isValid) return;
    var a = selection.start, b = selection.end;
    if (lines) (a, b) = _lines(a, b);
    final next = f(look);
    if (a < b) {
      _keep(value);
      _redo.clear();
      _typed = DateTime(0);
      _looks = [
        ...l.take(a),
        ...l.getRange(a, b).map(f),
        ...l.skip(b),
      ];
      _cache = null;
      restyled = true;
    }
    if (selection.isCollapsed) {
      _next = next;
      restyled = true;
    }
    notifyListeners();
  }

  (int, int) _lines(int a, int b) {
    final s = a > 0 ? text.lastIndexOf('\n', a - 1) + 1 : 0;
    final e = text.indexOf('\n', b);
    return (s, e < 0 ? text.length : e);
  }

  // ------------------------------------------------------------------- lists

  /// null, false (bullets) or true (numbers): the line with the cursor.
  bool? get list {
    if (!selection.isValid) return null;
    final (a, b) = _lines(selection.start, selection.start);
    final m = _marker.firstMatch(text.substring(a, b));
    return m == null ? null : m.group(2) != null;
  }

  void toggleList({required bool numbers}) {
    if (!selection.isValid) return;
    final off = list == numbers;
    final (a, b) = _lines(selection.start, selection.end);
    var i = 0;
    final out = text.substring(a, b).split('\n').map((l) {
      final bare = l.replaceFirst(_marker, '');
      if (off) return bare;
      return '\t${numbers ? '${++i}.' : '•'}\t$bare';
    }).join('\n');
    final t = text.replaceRange(a, b, out);
    final end = selection.end + t.length - text.length;
    // In place: a whole new text would lose how its words look.
    _replaceLines(a, b, out, end);
  }

  void _replaceLines(int a, int b, String out, int cursor) {
    final l = _looks;
    final t = text.replaceRange(a, b, out);
    _keep(value);
    _redo.clear();
    _typed = DateTime(0);
    if (l != null) {
      final was = text.substring(a, b).split('\n'), now = out.split('\n');
      final looks = <DuoLook>[...l.take(a)];
      var p = a;
      for (var i = 0; i < now.length; i++) {
        final keep = now[i].replaceFirst(_marker, '').length;
        final first = _at(p + was[i].length - keep + (keep > 0 ? 1 : 0));
        looks.addAll(List.filled(
            now[i].length - keep,
            first.copy(
                bold: false, italic: false, under: false, strike: false)));
        looks.addAll(l.getRange(p + was[i].length - keep, p + was[i].length));
        p += was[i].length;
        if (i < now.length - 1) looks.add(l[p++]);
      }
      _looks = [...looks, ...l.skip(b)];
      _cache = null;
    }
    restyled = true;
    super.value = TextEditingValue(
        text: t,
        selection:
            TextSelection.collapsed(offset: cursor.clamp(a, a + out.length)));
  }

  // ----------------------------------------------------------------- drawing

  @override
  TextSpan buildTextSpan(
      {required BuildContext context,
      TextStyle? style,
      required bool withComposing}) {
    if (_looks == null) {
      return super.buildTextSpan(
          context: context, style: style, withComposing: withComposing);
    }
    final k = shown / max(base.size, 1);
    final c = withComposing && value.isComposingRangeValid
        ? value.composing
        : TextRange.empty;
    TextSpan span(int a, int b, DuoLook l) {
      final composing = c.isValid && a >= c.start && b <= c.end;
      return TextSpan(
          text: text.substring(a, b),
          style: TextStyle(
              fontFamily:
                  l.font.isEmpty || l.font.startsWith('.') ? null : l.font,
              fontSize: (l.size * k).clamp(11.0, 60.0),
              fontWeight: l.bold ? FontWeight.bold : FontWeight.normal,
              fontStyle: l.italic ? FontStyle.italic : FontStyle.normal,
              decoration: TextDecoration.combine([
                if (l.under || composing) TextDecoration.underline,
                if (l.strike) TextDecoration.lineThrough,
              ])));
    }

    return TextSpan(style: style, children: [
      for (final (a, b, l) in _runs) ...[
        if (!c.isValid || c.end <= a || c.start >= b)
          span(a, b, l)
        else ...[
          if (c.start > a) span(a, c.start, l),
          span(max(a, c.start), min(b, c.end), l),
          if (c.end < b) span(c.end, b, l),
        ]
      ]
    ]);
  }
}

/// Return in a list: the next line is in it too. On an empty one the list ends.
class DuoListTyping extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(TextEditingValue was, TextEditingValue v) {
    final at = v.selection.baseOffset;
    if (!v.selection.isCollapsed ||
        v.text.length != was.text.length + 1 ||
        at < 1 ||
        v.text[at - 1] != '\n' ||
        !was.selection.isCollapsed ||
        was.selection.baseOffset != at - 1) return v;
    final a = at > 1 ? v.text.lastIndexOf('\n', at - 2) + 1 : 0;
    final line = v.text.substring(a, at - 1);
    final m = _marker.firstMatch(line);
    if (m == null) return v;
    if (m.end == line.length) {
      return TextEditingValue(
          text: v.text.replaceRange(a, at, ''),
          selection: TextSelection.collapsed(offset: a));
    }
    final n = m.group(2);
    final next = n == null
        ? m.group(0)!
        : m.group(0)!.replaceFirst(n, '${int.parse(n) + 1}');
    return TextEditingValue(
        text: v.text.replaceRange(at, at, next),
        selection: TextSelection.collapsed(offset: at + next.length));
  }
}
