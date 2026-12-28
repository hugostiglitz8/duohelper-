// DuoDesk: no new connection while the app isn't in front.
//
// RustDesk connects again by itself after a lost connection, also while iOS lets
// the app run for a moment in the background. Nobody sees that, and the computer
// drops the session after a minute (seen in the mini's log, 2026-12-27). So it
// waits here, and connects at once when the app is back in front.
//
// A short look at the notifications (inactive) isn't away. On a USB-C monitor the
// phone may be dark all the while.

import 'package:flutter/widgets.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/duo/duo_monitor.dart';
import 'package:flutter_hbb/models/model.dart';

class DuoReconnect with WidgetsBindingObserver {
  static final instance = DuoReconnect._();
  DuoReconnect._();

  @visibleForTesting
  static bool forTest = false;

  /// What to do once the app is back, for each session: a terminal can have
  /// several computers. Only the last one of a session counts.
  final _later = <SessionID, VoidCallback>{};

  static bool _away(AppLifecycleState? s) =>
      s == AppLifecycleState.hidden || s == AppLifecycleState.paused;

  /// True: not now. [connect] comes when the app is in front, unless the session
  /// was ended by then.
  bool waits(FFI? ffi, VoidCallback connect) {
    final binding = WidgetsBinding.instance;
    if (!(isIOS || forTest) ||
        ffi == null ||
        DuoMonitor.instance.active ||
        !_away(binding.lifecycleState)) {
      return false;
    }
    if (_later.isEmpty) binding.addObserver(this);
    final id = ffi.sessionId;
    _later[id] = () {
      if (!ffi.closed && ffi.sessionId == id) connect();
    };
    return true;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    final later = _later.values.toList();
    _later.clear();
    WidgetsBinding.instance.removeObserver(this);
    for (final connect in later) {
      connect();
    }
  }
}
