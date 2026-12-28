// DuoDesk: the terminal's keypad, in the place of Apple's keyboard (the owner,
// 2026-12-28). It has what is hard to reach on an iPhone's keyboard: the control
// keys that terminals use, each with a word for what it does, the signs from the
// keyboard's second and third page, and the keys to move around.

import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/duo/duo_laptop.dart' show kDuoKeyColor;
import 'package:xterm/xterm.dart' show TerminalKey;

/// Without the strip at the bottom that belongs to iOS.
const double kDuoTerminalPadHeight = 285;

class DuoTermKey {
  final String cap;
  final String? word; // what it does, under the cap
  final String? text; // is sent as it is
  final TerminalKey? key;
  final IconData? icon;
  final double x, y, w, h; // in keys
  final bool repeat;
  const DuoTermKey(this.cap, this.x, this.y,
      {this.word,
      this.text,
      this.key,
      this.icon,
      this.w = 1,
      this.h = 1,
      this.repeat = false});
}

const _signs = [
  ['~', '/', r'\', '|', '-', '_', '.', '*'],
  ['"', "'", '`', r'$', '&', ';', ':', '#'],
  ['<', '>', '(', ')', '[', ']', '{', '}'],
];

/// [windows]: PowerShell has Home and End; the shells of a Mac and Linux know
/// Control-A and Control-E for the same.
List<DuoTermKey> duoTerminalKeys({required bool windows}) => [
      const DuoTermKey('⌃C', 0, 0, word: 'stop', text: '\x03'),
      const DuoTermKey('⌃D', 1, 0, word: 'done', text: '\x04'),
      const DuoTermKey('⌃Z', 2, 0, word: 'pause', text: '\x1A'),
      const DuoTermKey('⌃L', 3, 0, word: 'clear', text: '\x0C'),
      const DuoTermKey('⌃R', 4, 0, word: 'find', text: '\x12'),
      const DuoTermKey('q', 5, 0, word: 'quit', text: 'q'),
      const DuoTermKey('y', 6, 0, word: 'yes', text: 'y'),
      const DuoTermKey('n', 7, 0, word: 'no', text: 'n'),
      for (final (y, row) in _signs.indexed)
        for (final (x, c) in row.indexed)
          DuoTermKey(c, x.toDouble(), y + 1, text: c),
      windows
          ? const DuoTermKey('Line start', 0, 4,
              icon: Icons.first_page, key: TerminalKey.home)
          : const DuoTermKey('Line start', 0, 4,
              icon: Icons.first_page, text: '\x01'),
      windows
          ? const DuoTermKey('Line end', 0, 5,
              icon: Icons.last_page, key: TerminalKey.end)
          : const DuoTermKey('Line end', 0, 5,
              icon: Icons.last_page, text: '\x05'),
      const DuoTermKey('Page up', 1, 4,
          icon: Icons.keyboard_double_arrow_up,
          key: TerminalKey.pageUp,
          repeat: true),
      const DuoTermKey('Page down', 1, 5,
          icon: Icons.keyboard_double_arrow_down,
          key: TerminalKey.pageDown,
          repeat: true),
      const DuoTermKey('Delete', 2, 4,
          icon: Icons.backspace_outlined,
          key: TerminalKey.backspace,
          repeat: true),
      const DuoTermKey('Space', 2, 5,
          icon: Icons.space_bar, text: ' ', repeat: true),
      const DuoTermKey('Up', 4, 4,
          icon: Icons.keyboard_arrow_up,
          key: TerminalKey.arrowUp,
          repeat: true),
      const DuoTermKey('Left', 3, 5,
          icon: Icons.keyboard_arrow_left,
          key: TerminalKey.arrowLeft,
          repeat: true),
      const DuoTermKey('Down', 4, 5,
          icon: Icons.keyboard_arrow_down,
          key: TerminalKey.arrowDown,
          repeat: true),
      const DuoTermKey('Right', 5, 5,
          icon: Icons.keyboard_arrow_right,
          key: TerminalKey.arrowRight,
          repeat: true),
      const DuoTermKey('Return', 6, 4,
          w: 2, h: 2, icon: Icons.keyboard_return, key: TerminalKey.enter),
    ];

class DuoTerminalPad extends StatelessWidget {
  final bool windows;
  final ValueChanged<DuoTermKey> onKey;

  /// The strip at the bottom that belongs to iOS.
  final double low;
  const DuoTerminalPad(
      {super.key,
      required this.windows,
      required this.onKey,
      required this.low});

  static const double _gap = 5; // as the other keypads

  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
        child: Container(
          color: Colors.black,
          padding: EdgeInsets.fromLTRB(12, 14, 12, low),
          alignment: Alignment.center,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 620),
            child: LayoutBuilder(builder: (_, box) {
              final keys = duoTerminalKeys(windows: windows);
              final w = (box.maxWidth + _gap) / 8;
              final h = (box.maxHeight + _gap) / 6;
              return Stack(children: [
                for (final k in keys)
                  Positioned(
                    left: k.x * w,
                    top: k.y * h,
                    width: max(0, k.w * w - _gap),
                    height: max(0, k.h * h - _gap),
                    child: _Key(k: k, send: () => onKey(k)),
                  ),
              ]);
            }),
          ),
        ),
      );
}

class _Key extends StatefulWidget {
  final DuoTermKey k;
  final VoidCallback send;
  const _Key({required this.k, required this.send});

  @override
  State<_Key> createState() => _KeyState();
}

class _KeyState extends State<_Key> {
  int? _finger;
  Timer? _repeat;

  void _down(PointerDownEvent e) {
    if (_finger != null) return;
    setState(() => _finger = e.pointer);
    HapticFeedback.lightImpact();
    widget.send();
    if (!widget.k.repeat) return;
    _repeat = Timer(const Duration(milliseconds: 400), () {
      _repeat = Timer.periodic(
          const Duration(milliseconds: 70), (_) => widget.send());
    });
  }

  void _up(PointerEvent e) {
    if (e.pointer != _finger) return;
    _repeat?.cancel();
    setState(() => _finger = null);
  }

  @override
  void dispose() {
    _repeat?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final k = widget.k;
    return Semantics(
      label: k.word == null ? k.cap : '${k.cap}, ${k.word}',
      button: true,
      excludeSemantics: true,
      onTap: widget.send,
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: _down,
        onPointerUp: _up,
        onPointerCancel: _up,
        child: AnimatedContainer(
          duration: Duration(milliseconds: _finger != null ? 0 : 120),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: _finger != null ? const Color(0xFF5A5D66) : kDuoKeyColor,
            borderRadius: BorderRadius.circular(9),
          ),
          child: k.icon != null
              ? Icon(k.icon, size: 22, color: Colors.white)
              : FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Text(k.cap,
                        textScaler: TextScaler.noScaling,
                        style: TextStyle(
                            color: Colors.white,
                            height: 1.15,
                            fontSize: k.word == null ? 20 : 16)),
                    if (k.word case final w?)
                      Text(w,
                          textScaler: TextScaler.noScaling,
                          style: const TextStyle(
                              color: Colors.white60,
                              height: 1.1,
                              fontSize: 11)),
                  ]),
                ),
        ),
      ),
    );
  }
}
