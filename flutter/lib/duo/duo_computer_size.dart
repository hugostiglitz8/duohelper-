// DuoDesk for Mac: how big the screen of the computer we connect to is.
//
// A session starts at this Mac's size, as if the computer were plugged into the
// MacBook's own screen. The button in the session's toolbar switches to the
// computer's own screen, with black bars where the shape differs, and back.
// (the owner, 2026-12-25)
//
// The computer runs stock RustDesk with our helper beside it, as for the phone:
// DuoDisplay on a Mac, DuoHelper on Windows and Linux. We talk to the helper in
// the same way as duo_apps.dart does, through a second RustDesk connection of
// the "TCP tunneling" kind signed in with the session's token. To DuoDisplay we
// say "monitor": it then changes only the screen's size and leaves the Dock,
// the menu bar and the windows alone, unlike for a phone.
//
// Without a helper there is no button and the computer stays as it is.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/duo/duo_hd.dart';
import 'package:flutter_hbb/duo/duo_one_device.dart';
import 'package:flutter_hbb/duo/duo_tunnel.dart';
import 'package:flutter_hbb/models/model.dart';

/// The helpers make nothing longer.
const _longest = 4096;

/// This Mac's screen in points, without the strip beside the camera, and how
/// many pixels a point has.
typedef DuoScreen = ({double width, double height, double scale});

typedef DuoSizeAsk = ({int width, int height, bool? sharp});

/// What to ask the helper for. Points everywhere, so that things look as big as
/// on this Mac; a Mac can also give each point as many pixels as we have.
DuoSizeAsk duoSizeFor(String platform, DuoScreen s) {
  final k = min(1.0, _longest / max(s.width, s.height));
  int even(double v) => (v * k).round() & ~1;
  return (
    width: even(s.width),
    height: even(s.height),
    sharp: platform == kPeerPlatformMacOS ? s.scale > 1.5 : null
  );
}

/// The conversation with the helper, whatever carries it.
class DuoSizeLink extends ChangeNotifier {
  final String platform;

  /// Opens a way to the helper and gives the local port it starts at.
  final Future<int?> Function() open;
  final void Function() close;
  final Future<DuoScreen?> Function() screen;

  /// The computer couldn't do what the button asked for.
  final void Function()? onRefused;

  /// The computer is being asked for another size.
  final void Function()? onAsk;

  /// Who we are, for [DuoTurn], and what to do when another device took over.
  final DuoDevice? device;
  final void Function(String by)? onTaken;

  DuoSizeLink(
      {required this.platform,
      required this.open,
      required this.close,
      required this.screen,
      this.onRefused,
      this.onAsk,
      this.device,
      this.onTaken});

  /// True: this Mac's size. False: the computer's own.
  bool get ours => _ours;
  bool _ours = true;

  /// A helper that can change the size is there.
  bool get ready => _ready;
  bool _ready = false;

  late final _turn = device == null ? null : DuoTurn(device!);
  Socket? _socket;
  Timer? _retry;
  DuoSizeAsk? _asked;
  bool _pressed = false;
  int _failures = 0;
  bool _stopped = false;

  Future<void> connect() async {
    if (_stopped || _socket != null) return;
    try {
      final port = await open();
      if (port == null) throw 'no way to the helper';
      Socket? s;
      // The tunnel's local end takes a moment to come up.
      for (var i = 0; s == null && !_stopped; i++) {
        try {
          s = await Socket.connect('127.0.0.1', port,
              timeout: const Duration(seconds: 2));
        } catch (_) {
          if (i >= 14) rethrow;
          await Future.delayed(const Duration(milliseconds: 200));
        }
      }
      if (s == null) return;
      if (_stopped) return s.destroy();
      final socket = _socket = s;
      // Writes can fail long after the call; the read side reports the end.
      socket.done.catchError((_) {});
      socket.write(
          '${jsonEncode({'duo': 1, 'monitor': true, ...?_turn?.hello})}\n');
      socket
          .cast<List<int>>()
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen(_line,
              onError: (_) => _lost(socket),
              onDone: () => _lost(socket),
              cancelOnError: true);
    } catch (e) {
      debugPrint('Duo size: $e');
      _failed();
    }
  }

  void _lost(Socket s) {
    if (!identical(s, _socket)) return;
    _socket = null;
    s.destroy();
    _failed();
  }

  void _failed() {
    if (_stopped) return;
    if (_ready) _failures = 0; // it worked: keep trying to get it back
    _set(ready: false);
    _asked = null;
    close();
    // No helper there: stop after a few tries.
    if (++_failures > 3) return;
    _retry?.cancel();
    _retry = Timer(Duration(seconds: 3 * _failures), connect);
  }

  /// The session is gone.
  void stop() {
    if (_stopped) return;
    _stopped = true;
    _retry?.cancel();
    _socket?.destroy();
    _socket = null;
    close();
    dispose();
  }

  void _set({bool? ready, bool? ours}) {
    if ((ready ?? _ready) == _ready && (ours ?? _ours) == _ours) return;
    _ready = ready ?? _ready;
    _ours = ours ?? _ours;
    notifyListeners();
  }

  void _line(String line) {
    if (_stopped) return;
    try {
      final m = jsonDecode(line) as Map<String, dynamic>;
      switch (m['type']) {
        case 'taken':
          onTaken?.call('${m['by']}');
          return;
        case 'hello':
          _turn?.heard();
          final can = (m['features'] as List).cast<String>();
          final was = _ready;
          // A DuoDisplay that doesn't know "monitor" takes us for a phone.
          _set(
              ready: can.contains('fit') &&
                  (platform != kPeerPlatformMacOS || can.contains('monitor')));
          if (_ready && !was) _ask();
          break;
        case 'fit':
          if (m['ok'] == true || !_ours) return;
          _asked = null;
          _set(ours: false);
          if (_pressed) onRefused?.call();
          break;
      }
    } catch (e) {
      debugPrint('Duo size: bad line: $e');
    }
  }

  void toggle() {
    if (!_ready) return;
    _pressed = true;
    _set(ours: !_ours);
    _ask();
  }

  /// The window may be on another screen now, or the screen has another size.
  void screenMayHaveChanged() {
    if (_ready && _ours) _ask();
  }

  Future<void> _ask() async {
    if (!_ours) {
      _asked = null;
      onAsk?.call();
      _send({'cmd': 'unfit'});
      return;
    }
    final s = await screen();
    if (s == null || _stopped || !_ready || !_ours) return;
    final a = duoSizeFor(platform, s);
    if (a == _asked) return;
    _asked = a;
    onAsk?.call();
    _send({
      'cmd': 'fit',
      'w': a.width,
      'h': a.height,
      if (a.sharp != null) 'sharp': a.sharp
    });
  }

  void _send(Map<String, dynamic> m) => _socket?.write('${jsonEncode(m)}\n');
}

/// The link of one session, for as long as its page is there.
class DuoComputerSize with MultiWindowListener, WidgetsBindingObserver {
  static final _all = Expando<DuoComputerSize>();

  static void start(FFI ffi) {
    if (!isMacOS || _all[ffi] != null) return;
    _all[ffi] = DuoComputerSize._(ffi).._start();
  }

  static void stop(FFI ffi) {
    _all[ffi]?._stop();
    _all[ffi] = null;
  }

  final FFI _ffi;
  final link = ValueNotifier<DuoSizeLink?>(null);
  Timer? _moved;
  late final _tunnel = DuoTunnel(_ffi);

  DuoComputerSize._(this._ffi);

  void _start() {
    _ffi.ffiModel.addListener(_sessionChanged);
    DesktopMultiWindow.addListener(this);
    WidgetsBinding.instance.addObserver(this);
  }

  void _stop() {
    _ffi.ffiModel.removeListener(_sessionChanged);
    DesktopMultiWindow.removeListener(this);
    WidgetsBinding.instance.removeObserver(this);
    _moved?.cancel();
    final l = link.value;
    link.value = null;
    l?.stop();
  }

  void _sessionChanged() {
    final m = _ffi.ffiModel;
    if (_over || link.value != null || !m.pi.isSet.value) return;
    if (_ffi.connType != ConnType.defaultConn) return;
    if (!const [kPeerPlatformMacOS, kPeerPlatformWindows, kPeerPlatformLinux]
        .contains(m.pi.platform)) return;
    link.value = DuoSizeLink(
        platform: m.pi.platform,
        open: _tunnel.open,
        close: _tunnel.close,
        screen: _screen,
        onRefused: () => showToast("This computer can't take this Mac's size."),
        // The size that comes is this Mac's doing, not Sunshine's.
        onAsk: () => DuoHd.askedFor(_ffi),
        device: duoThisDevice(),
        onTaken: _taken)
      ..connect();
  }

  /// The tab only says so from now on.
  void _taken(String by) {
    final l = link.value;
    link.value = null;
    l?.stop();
    DuoHd.leave(_ffi);
    _over = true;
    duoComputerTaken(by, _ffi);
  }

  bool _over = false;

  static Future<DuoScreen?> _screen() async {
    final s = await kMacOSPermChannel.invokeListMethod<double>('duoScreen');
    if (s == null || s.length != 3) return null;
    return (width: s[0], height: s[1], scale: s[2]);
  }

  // Another screen, or another size for this one. Wait until it has settled.
  void _soon() {
    _moved?.cancel();
    _moved = Timer(const Duration(milliseconds: 800),
        () => link.value?.screenMayHaveChanged());
  }

  @override
  void onWindowMove() => _soon();
  @override
  void didChangeMetrics() => _soon();
}

/// Builds the toolbar's own kind of button.
typedef DuoSizeButtonBuilder = Widget Function(
    Widget icon, String tooltip, bool on, VoidCallback onPressed);

/// Blue: this Mac's size. Gray: the computer's own. Not there without a helper.
class DuoSizeButton extends StatelessWidget {
  final FFI ffi;
  final DuoSizeButtonBuilder button;
  const DuoSizeButton({super.key, required this.ffi, required this.button});

  @override
  Widget build(BuildContext context) {
    final size = DuoComputerSize._all[ffi];
    if (size == null) return const SizedBox.shrink();
    return ValueListenableBuilder<DuoSizeLink?>(
      valueListenable: size.link,
      builder: (_, link, __) => link == null
          ? const SizedBox.shrink()
          : ListenableBuilder(
              listenable: link,
              builder: (_, __) => !link.ready
                  ? const SizedBox.shrink()
                  : button(
                      const Icon(Icons.laptop_mac,
                          size: 18, color: Colors.white),
                      link.ours
                          ? "Fits this Mac. Click for the computer's own size"
                          : "The computer's own size. Click to fit this Mac",
                      link.ours,
                      link.toggle)),
    );
  }
}
