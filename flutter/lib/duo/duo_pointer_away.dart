// DuoDesk: the pointer is hidden while the iPhone's keyboard is up, as a Mac
// hides it while you type: it can lie over the text (the owner, 2026-12-27). In
// mouse mode it is back as soon as a finger moves it, until the next key. The
// phone's trackpad in the keyboard's place needs it, so there it stays.
//
// It also goes when it has been still for a while, over a video for one (the owner,
// 2026-12-28): sooner in touch mode, where it only shows where a finger was.
// Moved, or clicked with, it is back.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart' show gFFI;
import 'package:flutter_hbb/duo/duo_hidden_field.dart' show duoTyped;
import 'package:flutter_hbb/duo/duo_keyboard.dart';
import 'package:flutter_hbb/duo/duo_keypad.dart';

class DuoPointerAway {
  static final _moved = ValueNotifier<int>(0);

  /// A finger moves the pointer (not: touches the desktop directly).
  static void moved() {
    _pushed = true;
    used();
    _moved.value++;
  }

  static const stillTouch = Duration(seconds: 1),
      stillMouse = Duration(seconds: 3);

  /// It has been still for so long. The same for all that draw it.
  static final still = ValueNotifier<bool>(false);
  static bool _pushed = false;
  static Offset? _at;
  static Timer? _timer;
  static int _shown = 0; // how many draw it

  /// It does something here.
  static void used() {
    if (_shown == 0) return;
    still.value = false;
    _timer?.cancel();
    final touch = gFFI.ffiModel.touchMode && !_pushed;
    _timer = Timer(touch ? stillTouch : stillMouse, () {
      _pushed = false;
      still.value = true;
    });
  }

  static void _look() {
    final at = Offset(gFFI.cursorModel.x, gFFI.cursorModel.y);
    if (at == _at) return;
    _at = at;
    used();
  }

  static void _begin() {
    if (_shown++ > 0) return;
    gFFI.cursorModel.addListener(_look);
    used();
  }

  static void _end() {
    if (--_shown > 0) return;
    gFFI.cursorModel.removeListener(_look);
    _timer?.cancel();
    _pushed = still.value = false;
  }
}

/// Around what draws the pointer.
class DuoPointerWhileTyping extends StatefulWidget {
  final Widget child;
  const DuoPointerWhileTyping({super.key, required this.child});

  @override
  State<DuoPointerWhileTyping> createState() => _DuoPointerWhileTypingState();
}

class _DuoPointerWhileTypingState extends State<DuoPointerWhileTyping>
    with WidgetsBindingObserver {
  bool _up = false, _away = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    duoTyped.addListener(_typed);
    duoKeypad.addListener(_look);
    DuoPointerAway._moved.addListener(_moved);
    DuoPointerAway._begin();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _up = _away = _keyboard;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    duoTyped.removeListener(_typed);
    duoKeypad.removeListener(_look);
    DuoPointerAway._moved.removeListener(_moved);
    DuoPointerAway._end();
    super.dispose();
  }

  bool get _keyboard => duoKeypad.value == null && duoKeyboardUp(context);

  @override
  void didChangeMetrics() => _look();

  void _look() {
    if (!mounted) return;
    final up = _keyboard;
    if (up == _up) return;
    _up = up;
    _set(up);
  }

  void _typed() {
    if (_up) _set(true);
  }

  void _moved() => _set(false);

  void _set(bool away) {
    if (away != _away && mounted) setState(() => _away = away);
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
      valueListenable: DuoPointerAway.still,
      builder: (_, still, child) =>
          Visibility.maintain(visible: !_away && !still, child: child!),
      child: widget.child);
}
