// DuoDesk: hold the space bar and slide to move the text cursor, as in iOS.
//
// iOS moves the cursor of the text field on the phone, and ours is a hidden
// one full of filler. DuoSpaceCursor in AppDelegate.swift catches that and
// sends the finger's way here (channel duo/cursor); we press the arrow keys on
// the computer for it, through the helper if it can (feature "arrows"). So it
// works in any app and on any computer, and nothing in the field is read.
//
// Up and down only where they move the cursor: in an address bar they would
// pick suggestions, in a terminal older commands.

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_hbb/duo/duo_apps.dart';
import 'package:flutter_hbb/duo/duo_hidden_field.dart';
import 'package:flutter_hbb/duo/duo_keyboard.dart';
import 'package:flutter_hbb/duo/duo_library.dart';
import 'package:flutter_hbb/models/model.dart';

/// Turns the cursor's way, as iOS reports it, into arrow key presses. iOS has
/// sped it up already: 1.6 times the finger's way when slow, 3 when quicker
/// (measured in the simulator, iOS 27.3).
class DuoCaretSteps {
  static const double across = 10; // points per character
  static const double down = 30; // points per line
  static const int most = 24; // presses for one move of the finger

  /// Off: only left and right.
  bool lines;
  DuoCaretSteps({this.lines = true});

  double _x = 0, _y = 0;

  /// It moved by [d]: characters to the right and lines down (negative: left,
  /// up).
  (int, int) move(Offset d) {
    _x += d.dx;
    _y = lines ? _y + d.dy : 0;
    final x = (_x / across).truncate().clamp(-most, most);
    if (x != 0) _x = _x.remainder(across);
    // A slide along the line is never quite level.
    if (d.dx.abs() > d.dy.abs() * 1.5) _y *= 0.8;
    final y = (_y / down).truncate().clamp(-most, most);
    if (y != 0) _y = _y.remainder(down);
    return (x, y);
  }
}

/// Apps where up and down mean something else than a line.
const _terminals = {
  'com.apple.Terminal',
  'com.googlecode.iterm2',
  'com.mitchellh.ghostty',
  'dev.warp.Warp-Stable',
  'net.kovidgoyal.kitty',
  'org.alacritty',
  'com.github.wez.wezterm',
};

class DuoSpaceCursor {
  static final DuoSpaceCursor instance = DuoSpaceCursor._();
  DuoSpaceCursor._();

  static const _channel = MethodChannel('duo/cursor');

  /// UI preview: what would be pressed.
  void Function(int across, int down)? sample;

  FFI? _ffi;
  DuoCaretSteps _steps = DuoCaretSteps();
  int _hold = 0;
  Offset _at = Offset.zero;

  void listen(FFI ffi) {
    _ffi = ffi;
    _channel.setMethodCallHandler((c) async {
      final a = (c.arguments as List?)?.cast<num>();
      final p =
          a == null ? Offset.zero : Offset(a[0].toDouble(), a[1].toDouble());
      if (c.method == 'start') _start(p);
      if (c.method == 'move') _move(p);
      if (c.method == 'end') {
        _hold++;
        _stop();
        duoCaretToEnd();
      }
    });
  }

  void _start(Offset p) {
    final hold = ++_hold;
    _at = p;
    final terminal = _terminals.contains(DuoAppsLink.instance.front);
    // Until the helper has said what kind of field it is, only along the line.
    final asked = !terminal &&
        duoAskOneLine((line) {
          if (hold == _hold) _steps.lines = !line;
        });
    _steps = DuoCaretSteps(lines: !terminal && !asked);
  }

  void _move(Offset p) {
    final d = p - _at;
    _at = p;
    final (x, y) = _steps.move(d);
    if (x == 0 && y == 0) return;
    if (sample != null) return sample!(x, y);
    final m = _ffi?.inputModel;
    if (m == null || !m.keyboardInputAllowed) return;
    final lib = DuoLibrary.instance;
    if (lib.send != null && lib.features.contains('arrows')) {
      // Shift from the ⌘ row counts: then it selects.
      lib.send!({
        'cmd': 'arrows',
        'x': x,
        'y': y,
        'held': [
          if (m.shift) 'shift',
          if (m.alt) 'alt',
          if (m.ctrl) 'ctrl',
          if (m.command) 'cmd',
        ],
      });
      return;
    }
    _x += x;
    _y += y;
    _pace ??= Timer.periodic(const Duration(milliseconds: 26), (_) => _press());
  }

  // Without the helper, through RustDesk: a Mac takes 24 ms for each press, and
  // what is sent faster holds up every other key.
  int _x = 0, _y = 0;
  Timer? _pace;

  void _press() {
    final m = _ffi?.inputModel;
    if (m == null || (_x == 0 && _y == 0)) {
      _stop();
    } else if (_y != 0) {
      m.inputKey(_y > 0 ? 'VK_DOWN' : 'VK_UP');
      _y -= _y.sign;
    } else {
      m.inputKey(_x > 0 ? 'VK_RIGHT' : 'VK_LEFT');
      _x -= _x.sign;
    }
  }

  /// The finger is up: it stays where it is.
  void _stop() {
    _pace?.cancel();
    _pace = null;
    _x = _y = 0;
  }
}
