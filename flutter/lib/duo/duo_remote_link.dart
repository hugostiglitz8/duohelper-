// DuoDesk: the phone as a trackpad and keyboard for the computer in front of
// you, without its picture. This is the connection and what goes over it; the
// screen is duo_remote.dart.
//
// It is a RustDesk connection of the "TCP tunneling" kind and nothing else, to
// DuoDisplay on the Mac (RemoteInput.swift), which presses the keys and moves
// the pointer there. So RustDesk's own part is unchanged, no video is sent and
// the Mac's screen stays as it is. Unlike the tunnel in duo_apps.dart there is no
// session beside it, so it signs in itself: with the saved password, or
// RustDesk's own question for it. gFFI is that session, as on RustDesk's pages.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/duo/duo_actions.dart';
import 'package:flutter_hbb/duo/duo_apps.dart';
import 'package:flutter_hbb/duo/duo_gesture_engine.dart';
import 'package:flutter_hbb/duo/duo_gestures.dart';
import 'package:flutter_hbb/duo/duo_laptop.dart';
import 'package:flutter_hbb/duo/duo_mic.dart';
import 'package:flutter_hbb/duo/duo_one_device.dart';
import 'package:flutter_hbb/generated_bridge.dart';
import 'package:flutter_hbb/models/input_model.dart';
import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_hbb/models/platform_model.dart';

enum DuoRemoteState {
  connecting,
  ready,
  failed, // see [DuoRemoteLink.problem]; it goes on trying
  helper, // connected, but DuoDisplay is missing, too old or not allowed to
}

/// What is held now, as DuoDisplay wants it.
List<String> duoHeld(InputModel m) => [
      if (m.shift) 'shift',
      if (m.ctrl) 'ctrl',
      if (m.alt) 'alt',
      if (m.command) 'cmd',
    ];

/// What was typed: (how many to delete, what comes instead). Both texts begin
/// with the hidden field's ones.
(int, String) duoTypedChange(String was, String now) {
  final a = was.characters.toList(), b = now.characters.toList();
  var same = 0;
  while (same < a.length && same < b.length && a[same] == b[same]) {
    same++;
  }
  return (a.length - same, b.skip(same).join());
}

/// How much further the pointer goes than the finger, at [speed] points per
/// second: slowly for aiming, quickly across a big screen.
double duoRemoteGain(double speed) =>
    1 + 2.5 * pow(((speed - 60) / 1400).clamp(0.0, 1.0), 0.8);

class DuoRemoteLink extends ChangeNotifier {
  final String id;
  final String? connToken; // of the session we come from
  final bool forceRelay;

  /// UI preview: a DuoDisplay on this same Mac, or 0 for none at all.
  final int? directPort;
  DuoRemoteLink(this.id,
      {this.connToken, this.forceRelay = false, this.directPort});

  DuoRemoteState state = DuoRemoteState.connecting;
  String problem = '';
  bool locked = false; // the Mac's lock screen is up: it takes nothing

  late final _turn = directPort == null ? DuoTurn(duoThisDevice()) : null;
  bool _canMic = false;
  Socket? _socket;
  Timer? _retry;
  StreamSubscription? _events;
  bool _connecting = false, _stopped = false, _heard = false;
  int _failures = 0;

  void _set(DuoRemoteState s, [String why = '']) {
    if (_stopped || (s == state && why == problem)) return;
    state = s;
    problem = why;
    notifyListeners();
  }

  // ------------------------------------------------------------ connecting

  Future<void> start() async {
    duoKeyElsewhere = _key;
    if (directPort == 0) return _set(DuoRemoteState.ready);
    if (directPort == null) {
      try {
        await _openSession();
      } catch (e) {
        return _set(DuoRemoteState.failed, '$e');
      }
    }
    _connect();
  }

  Future<void> _openSession() async {
    final ffi = gFFI, session = gFFI.sessionId;
    // As FFI.start does, but the port has to be known before it begins.
    ffi.closed = false;
    ffi.mobileReset();
    ffi.connType = ConnType.portForward;
    final err = bind.sessionAddSync(
      sessionId: session,
      id: id,
      isFileTransfer: false,
      isViewCamera: false,
      isPortForward: true,
      isRdp: false,
      isTerminal: false,
      switchUuid: '',
      forceRelay: forceRelay,
      password: '',
      isSharedPassword: false,
      connToken: connToken,
      loginMethod: '',
    );
    if (err.isNotEmpty) throw err;
    ffi.id = id;
    await bind.sessionAddPortForward(
        sessionId: session,
        localPort: kDuoTunnelPort,
        remoteHost: '127.0.0.1',
        remotePort: kDuoHelperPort);
    if (_stopped) return;
    final rustDesk = ffi.ffiModel.startEventListener(session, id);
    _events = bind.sessionStart(sessionId: session, id: id).listen((m) {
      if (_stopped || m is! EventToUI_Event || m.field0 == 'close') return;
      try {
        final e = json.decode(m.field0) as Map<String, dynamic>;
        if (!_isError(e)) rustDesk(e);
      } catch (e) {
        debugPrint('Duo remote: $e');
      }
    });
  }

  /// Errors are shown on our screen, and we try again ourselves. Questions
  /// (password, code) stay RustDesk's.
  bool _isError(Map<String, dynamic> e) {
    if (e['name'] != 'msgbox') return false;
    final type = '${e['type']}', text = '${e['text']}';
    if (type.startsWith('relay-hint')) return false;
    if (type != 'error' && e['title'] != 'Connection Error') return false;
    if (text.contains('Failed to access remote')) {
      _set(DuoRemoteState.helper, "DuoDisplay isn't running on this computer.");
    } else {
      _set(DuoRemoteState.failed, translate(text));
    }
    return true;
  }

  /// Now, not when the next try is due: tapped, or back from another app.
  void poke() {
    if (_stopped || _socket != null || _connecting || directPort == 0) return;
    _retry?.cancel();
    _connect();
  }

  Future<void> _connect() async {
    _connecting = true;
    _heard = false;
    Socket? s;
    try {
      // The tunnel's own end takes a moment to come up.
      for (var i = 0; s == null; i++) {
        try {
          s = await Socket.connect('127.0.0.1', directPort ?? kDuoTunnelPort,
              timeout: const Duration(seconds: 2));
        } catch (_) {
          if (i >= 14 || _stopped) rethrow;
          await Future.delayed(const Duration(milliseconds: 200));
        }
      }
      if (_stopped) return s.destroy();
      _socket = s;
      s.setOption(SocketOption.tcpNoDelay, true);
      s.done.catchError((_) {});
      s.write('${jsonEncode({'duo': 1, 'remote': true, ...?_turn?.hello})}\n');
      s
          .cast<List<int>>()
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen(_line,
              onError: (_) => _lost(s!),
              onDone: () => _lost(s!),
              cancelOnError: true);
    } catch (e) {
      debugPrint('Duo remote: $e');
      _again();
    } finally {
      _connecting = false;
    }
  }

  void _lost(Socket s) {
    if (!identical(s, _socket)) return;
    _socket = null;
    s.destroy();
    if (_heard) _failures = 0;
    if (state == DuoRemoteState.ready) _set(DuoRemoteState.connecting);
    _again();
  }

  void _again() {
    if (_stopped) return;
    _retry?.cancel();
    _retry = Timer(
        Duration(seconds: const [1, 2, 4, 8, 15][min(_failures++, 4)]), () {
      if (_socket == null && !_connecting) _connect();
    });
  }

  void _line(String line) {
    try {
      final m = json.decode(line) as Map<String, dynamic>;
      switch (m['type']) {
        case 'taken':
          _hangUp('');
          duoPhoneTaken('${m['by']}', gFFI, id: id, remote: true);
        case 'hello':
          _heard = true;
          _turn?.heard();
          final can = (m['features'] as List).cast<String>();
          _canMic = can.contains('mic');
          if (can.contains('remote')) {
            _set(DuoRemoteState.ready);
            DuoMic.instance.connected(this);
          } else if (can.contains('gesture')) {
            _hangUp('DuoDisplay on this Mac is too old.');
          } else if (gFFI.ffiModel.pi.platform != kPeerPlatformMacOS &&
              directPort == null) {
            _hangUp('Only Macs can be used this way yet.');
          } else {
            _set(
                DuoRemoteState.helper,
                'Allow DuoDisplay under Accessibility in the '
                "Mac's Privacy & Security settings.");
          }
        case 'locked':
          locked = m['locked'] == true;
          notifyListeners();
      }
    } catch (e) {
      debugPrint('Duo remote: bad line: $e');
    }
  }

  /// This one takes us for a phone that shows its screen, and would arrange the
  /// windows for it. No more tries until someone asks for one.
  void _hangUp(String why) {
    _set(DuoRemoteState.helper, why);
    final s = _socket;
    _socket = null;
    s?.destroy();
  }

  Future<void> stop() async {
    DuoMic.instance.leave(this);
    _stopped = true;
    duoKeyElsewhere = null;
    _retry?.cancel();
    _events?.cancel();
    _socket?.destroy();
    _socket = null;
    if (directPort != null) return;
    gFFI.dialogManager.dismissAll();
    unawaited(bind.sessionClose(sessionId: gFFI.sessionId));
    await gFFI.close();
  }

  // ------------------------------------------------------------ sending

  /// UI preview and tests: what would be sent.
  void Function(Map<String, dynamic>)? sent;

  void send(Map<String, dynamic> m) {
    if (state != DuoRemoteState.ready) return;
    sent?.call(m);
    _socket?.write('${jsonEncode(m)}\n');
  }

  void input(String kind, [Map<String, dynamic> more = const {}]) {
    final held = duoHeld(gFFI.inputModel);
    send({
      'cmd': 'input',
      'k': kind,
      if (held.isNotEmpty) 'held': held,
      ...more,
    });
  }

  void gesture(Map<String, dynamic> m) => send({'cmd': 'gesture', ...m});

  void toggleMic() => DuoMic.instance.toggle(this,
      can: () =>
          state == DuoRemoteState.ready && (_canMic || directPort == 0),
      send: send);

  void media(String key) => input('media', {'key': key});

  void missionControl() => gesture({'k': 'mission'});

  void search() => input('key', const {
        'key': 'VK_SPACE',
        'held': ['cmd']
      });

  // Different when the computer's screen is on a monitor (duo_monitor.dart).
  DuoGestureSink sink() => DuoRemoteSink(this);
  bool get hasMedia => true;

  /// Buttons above the trackpad. [small]: there is only room in the top row.
  Widget? bar({required bool small}) => null;
  bool get isMonitor => false;

  /// May the iPhone's keyboard come up by itself, after a click in a text field?
  bool get opensKeyboard => true;

  /// The iPhone's keyboard is no longer ours.
  void fieldClosed() {}

  /// Every key of the bars, the keypads and laptop mode's keyboard ends here.
  void _key(String key) {
    final m = gFFI.inputModel;
    final k = duoSpacesKey(key,
        cmd: m.command, ctrl: m.ctrl, alt: m.alt, shift: m.shift);
    k != null ? gesture({'k': k}) : input('key', {'key': key});
  }

  /// From the iPhone's keyboard.
  void type(String text) {
    if (text.isEmpty) return;
    if (text == '\n') return _key('VK_RETURN');
    if (duoHeld(gFFI.inputModel).isEmpty) return input('text', {'text': text});
    text.characters.forEach(_key); // ⌘C and the like
  }
}

// ---------------------------------------------------------------- the trackpad

class DuoRemoteSink extends DuoGestureSink {
  final DuoRemoteLink link;
  DuoRemoteSink(this.link);

  final _clock = Stopwatch()..start();
  int _movedAt = 0;
  bool _pressed = false;

  static double _round(double v) => (v * 100).roundToDouble() / 100;

  @override
  void moveBy(Offset d) {
    final now = _clock.elapsedMicroseconds;
    // After a pause the first bit is slow, however long the pause was.
    final dt = ((now - _movedAt) / 1e6).clamp(0.004, 0.05);
    _movedAt = now;
    d *= duoRemoteGain(d.distance / dt) * DuoGestureSettings.tracking;
    link.input('move', {'x': _round(d.dx), 'y': _round(d.dy)});
  }

  @override
  void moveTo(Offset p) {} // only where a finger touches the picture

  void _click(int b) {
    HapticFeedback.lightImpact();
    link.input('click', {'b': b});
    duoLaptopKeys.clicked(gFFI); // ⌘-click uses up the ⌘
  }

  @override
  void click() => _click(0);

  /// The Mac shows its own menu: the phone can't show one of its things.
  @override
  // ignore: must_call_super
  void rightClick() => _click(1);

  @override
  void middleClick() => _click(2);

  @override
  void press() {
    _pressed = true;
    HapticFeedback.selectionClick();
    link.input('down', {'b': 0});
  }

  @override
  void release() {
    if (!_pressed) return;
    _pressed = false;
    link.input('up', {'b': 0});
  }

  @override
  void lifted() => HapticFeedback.mediumImpact();

  // ------------------------------------------------------------ scrolling

  Offset _unsent = Offset.zero;
  Ticker? _glide;
  bool _scrolling = false, _gliding = false;

  @override
  void touched() {
    if (_gliding) {
      _gliding = false;
      link.gesture({'k': 'scroll', 'glide': true, 'done': true});
    }
    _glide?.dispose();
    _glide = null;
    _unsent = Offset.zero;
  }

  @override
  void scroll(Offset d) {
    // Mostly up-down or mostly sideways: keep to that axis, like a trackpad.
    if (d.dy.abs() >= d.dx.abs() * 1.6) {
      d = Offset(0, d.dy);
    } else if (d.dx.abs() >= d.dy.abs() * 1.6) {
      d = Offset(d.dx, 0);
    }
    final k = 1.8 * DuoGestureSettings.scrolling;
    _unsent += d * (DuoGestureSettings.natural ? k : -k);
    final x = _unsent.dx.truncate(), y = _unsent.dy.truncate();
    if (x == 0 && y == 0) return;
    _unsent -= Offset(x.toDouble(), y.toDouble());
    final glide = _glide != null;
    glide ? _gliding = true : _scrolling = true;
    link.gesture({'k': 'scroll', 'x': x, 'y': y, if (glide) 'glide': true});
  }

  @override
  void scrollEnd(Offset v) {
    if (_scrolling) {
      _scrolling = false;
      link.gesture({'k': 'scroll', 'done': true});
    }
    if (v.distance < 120) return;
    var last = Duration.zero;
    var speed = v;
    // As in duo_gestures.dart: iOS's own slow-down.
    _glide = Ticker((t) {
      final dt = (t - last).inMicroseconds / 1e6;
      last = t;
      if (dt <= 0) return;
      scroll(speed * dt);
      speed *= exp(-dt / 0.325);
      if (speed.distance < 15) touched();
    })
      ..start();
  }

  // ------------------------------------------------------------ the others

  @override
  void pinch(double factor, Offset focal) =>
      link.gesture({'k': 'pinch', 'v': factor - 1});
  @override
  void pinchEnd() => link.gesture({'k': 'pinch', 'done': true});

  // A Mac counts degrees, the other way round.
  @override
  void rotate(double r) => link.gesture({'k': 'rotate', 'v': -r * 180 / pi});
  @override
  void rotateEnd() => link.gesture({'k': 'rotate', 'done': true});

  @override
  void swipe(int fingers, DuoSwipe d) {
    HapticFeedback.selectionClick();
    if (fingers >= 4 && (d == DuoSwipe.left || d == DuoSwipe.right)) {
      return link.input('key', {
        'key': 'VK_TAB',
        'held': ['cmd']
      });
    }
    link.gesture({
      'k': switch (d) {
        DuoSwipe.up => 'mission',
        DuoSwipe.down => 'windows',
        // Swiping left brings in what is on the right.
        DuoSwipe.left => 'right',
        DuoSwipe.right => 'left',
      }
    });
  }

  @override
  void padGesture(DuoPadGesture g) {
    HapticFeedback.selectionClick();
    switch (g) {
      case DuoPadGesture.smartZoom:
        link.gesture({'k': 'smart'});
      case DuoPadGesture.notifications:
        link.gesture({'k': 'notifications'});
      case DuoPadGesture.lookUp:
        link.input('key', {
          'key': 'VK_D',
          'held': ['ctrl', 'cmd']
        });
      case DuoPadGesture.apps:
        link.send({'cmd': 'launcher'});
      case DuoPadGesture.desktop:
        link.input('key', {'key': 'VK_F11'}); // as on a Mac's keyboard
    }
  }

  @override
  void zoomPicture(Offset focal) {} // there is none
  @override
  void sessionControls() {}
}
