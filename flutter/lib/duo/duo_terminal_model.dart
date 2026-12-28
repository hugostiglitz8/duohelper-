// DuoDesk: one shell on the computer, as RustDesk's TerminalModel, plus what the
// phone needs: it learns which shells were left open on the computer, and coming
// back to one doesn't write the last lines a second time.

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_hbb/models/terminal_model.dart';
import 'package:xterm/xterm.dart';

class DuoTerminalModel extends TerminalModel {
  /// Other shells that were still open on the computer, by number.
  final void Function(List<int> ids) onOthers;

  DuoTerminalModel(super.parent, super.terminalId, {required this.onOthers});

  static const _keep = 256;
  Uint8List _last = Uint8List(0); // the end of what is on the screen
  bool _replay = false;

  @override
  void handleTerminalResponse(Map<String, dynamic> evt) {
    final ours = TerminalModel.getTerminalIdFromEvt(evt) == terminalId;
    if (ours && evt['type'] == 'opened') {
      _replay = evt['replay_terminal_output'] == true;
      super.handleTerminalResponse(evt);
      final others =
          (evt['persistent_sessions'] as List? ?? []).whereType<int>().toList();
      if (others.isNotEmpty) onOthers(others);
      return;
    }
    if (ours && evt['type'] == 'data' && evt['data'] is String) {
      final Uint8List bytes;
      try {
        bytes = base64Decode(evt['data'] as String);
      } catch (_) {
        return super.handleTerminalResponse(evt); // plain text
      }
      final fresh = _replay ? duoAfter(_last, bytes) : bytes;
      _replay = false;
      final all = Uint8List.fromList([..._last, ...fresh]);
      _last = all.sublist(max(0, all.length - _keep));
      // Also when nothing is left: RustDesk's model counts this message.
      return super
          .handleTerminalResponse({...evt, 'data': base64Encode(fresh)});
    }
    super.handleTerminalResponse(evt);
  }

  static const _arrows = {
    TerminalKey.arrowUp: 'A',
    TerminalKey.arrowDown: 'B',
    TerminalKey.arrowRight: 'C',
    TerminalKey.arrowLeft: 'D',
  };

  /// An arrow or another special key, the way the program in front wants it.
  void special(TerminalKey key, {bool ctrl = false, bool alt = false}) {
    // Word by word, as shells know it.
    if (alt && !ctrl && key == TerminalKey.arrowLeft) {
      sendVirtualKey('\x1Bb');
    } else if (alt && !ctrl && key == TerminalKey.arrowRight) {
      sendVirtualKey('\x1Bf');
    } else if (!alt &&
        !ctrl &&
        terminal.cursorKeysMode &&
        _arrows[key] != null) {
      // xterm.dart looks at the number pad's mode for these, not at their own.
      sendVirtualKey('\x1BO${_arrows[key]}');
    } else {
      terminal.keyInput(key, ctrl: ctrl, alt: alt);
    }
  }
}

/// Coming back, the computer sends its last 8 KB again. What of [again] comes
/// after [seen], the end of what we already have; all of it if that isn't in it.
/// The first place counts: a line twice is better than a line lost.
Uint8List duoAfter(Uint8List seen, Uint8List again) {
  if (seen.isEmpty) return again;
  for (var i = 0; i + seen.length <= again.length; i++) {
    var j = 0;
    while (j < seen.length && again[i + j] == seen[j]) {
      j++;
    }
    if (j == seen.length) return again.sublist(i + seen.length);
  }
  return again;
}
