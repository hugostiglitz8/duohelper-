// DuoDesk: the Yosei-style app switcher.
//
// Tap Apps in the rail (or the key bar) and the rail turns into one tall
// capsule with the Mac's open apps, most recent first, a dot under the one in
// front. Tap an app to bring it forward. While you scroll, the capsule grows a
// little and gets lighter. Swipe up for iOS-style cards instead
// (duo_cards.dart). The button at the bottom opens the App Library
// (duo_library.dart), or Spotlight's Apps if the helper doesn't offer one.
//
// Where the list comes from: our helper on the computer serves it on the
// computer's own 127.0.0.1. That is DuoDisplay on a Mac (host-helper-mac) and
// DuoHelper on Windows and Linux (host-helper; server.rs has the protocol). We
// reach it through a second RustDesk connection of the "TCP tunneling" kind,
// signed in with the session's own token, so no password prompt and nothing
// open on the network. Without a helper Apps shows the shortcut menu.
//
// The same link tells the auto keyboard whether a tap landed in a text field
// (duo_keyboard.dart) and sizes Windows and Linux screens (duo_screen_fit.dart).

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart' show isTest, showToast;
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/duo/duo_actions.dart';
import 'package:flutter_hbb/duo/duo_cards.dart';
import 'package:flutter_hbb/duo/duo_dock.dart';
import 'package:flutter_hbb/duo/duo_hifi_helper.dart';
import 'package:flutter_hbb/duo/duo_library.dart';
import 'package:flutter_hbb/duo/duo_lights.dart' show DuoMove;
import 'package:flutter_hbb/duo/duo_questions.dart';
import 'package:flutter_hbb/duo/duo_mic.dart';
import 'package:flutter_hbb/duo/duo_monitor.dart';
import 'package:flutter_hbb/duo/duo_mouse.dart';
import 'package:flutter_hbb/duo/duo_one_device.dart';
import 'package:flutter_hbb/duo/duo_rail.dart';
import 'package:flutter_hbb/duo/duo_refusal.dart';
import 'package:flutter_hbb/duo/duo_screen_fit.dart';
import 'package:flutter_hbb/duo/duo_shots.dart';
import 'package:flutter_hbb/duo/duo_window.dart';
import 'package:flutter_hbb/generated_bridge.dart';
import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:uuid/uuid.dart';

/// Never quits.
const String kDuoFinder = 'com.apple.finder';

/// Port the helpers listen on, and ours for the tunnel.
const int kDuoHelperPort = 47653;
const int kDuoTunnelPort = 47654;

class DuoApp {
  final String id;
  final String name;
  const DuoApp(this.id, this.name);
}

/// The link to the helper, and the live list of the computer's open apps.
class DuoAppsLink extends ChangeNotifier {
  static final DuoAppsLink instance = DuoAppsLink._();
  DuoAppsLink._();

  List<DuoApp> apps = [];
  final Map<String, Uint8List> icons = {};
  String front = '';

  /// What the helper can do: apps, focus, fit. Empty for the first DuoDisplay
  /// versions, which only do apps. Can change while connected.
  Set<String> features = {};
  bool supports(String feature) =>
      (_socket != null || isTest) && features.contains(feature);

  /// The helper's answer to [fit]: the size we got, or null if it couldn't.
  void Function(Resolution?)? onFit;

  /// For DuoSoundKeeper, only with a helper that can keep its screen: null as a
  /// size is asked for, then whether the screen was kept.
  void Function(bool? kept)? onSizing;

  /// Taps we are waiting to hear about; answers come in the same order.
  final _focusAsked = DuoQuestions();

  /// What HiFi is waiting to hear: duo_hifi_helper.dart.
  Completer<Map<String, dynamic>?>? _hifi;

  FFI? _ffi;
  DuoTurn? _turn; // null in the UI preview
  UuidValue? _tunnel;
  StreamSubscription? _tunnelEvents;
  final _refusal = DuoRefusal();
  Socket? _socket;
  Timer? _retry;
  bool _connecting = false;
  bool _direct = false; // UI preview: talk to a helper on this same Mac
  int _failures = 0;
  int _run = 0; // bumped by stop(), so late replies are ignored

  bool get ready => apps.isNotEmpty;

  /// The UI preview, which talks to the Mac it runs on (or to nobody).
  bool get isPreview => _direct;
  bool get iconsHaveMargin =>
      _direct || _ffi?.ffiModel.pi.platform == kPeerPlatformMacOS;

  /// Looks and works like Windows there: the dock (duo_taskbar.dart), the
  /// window's buttons (duo_lights.dart).
  bool get onWindows =>
      windowsSample || _ffi?.ffiModel.pi.platform == kPeerPlatformWindows;

  /// Set by the UI preview and the tests.
  bool windowsSample = false;

  /// Follow [ffi]'s session.
  void start(FFI ffi) {
    stop();
    _ffi = ffi;
    _turn = DuoTurn(duoThisDevice());
    ffi.ffiModel.addListener(_sessionChanged);
    _sessionChanged();
  }

  void stop() {
    DuoMic.instance.leave(this);
    _run++;
    _ffi?.ffiModel.removeListener(_sessionChanged);
    _ffi = null;
    _turn = null;
    _direct = false;
    _retry?.cancel();
    _drop();
    _connecting = false;
    _failures = 0;
    apps = [];
    icons.clear();
    DuoShots.instance.clear();
    DuoPhoneDock.instance.clear();
    front = '';
    features = {};
    _refusal.heard();
  }

  /// UI preview: the helper on this Mac if there is one, else sample apps.
  /// [offline]: always the samples, so nothing on this Mac is touched.
  Future<void> startPreview({bool offline = false}) async {
    stop();
    _direct = true;
    if (!offline) await _connect();
    if (!_direct || _socket != null) return;
    apps = [
      for (final n in const [
        'Claude', 'Preview', 'Obsidian', 'Messages', 'Terminal', 'Finder', //
        'Safari', 'Xcode', 'RustDesk', 'Music', 'Notes', 'Calendar'
      ])
        DuoApp(n, n)
    ];
    front = 'Claude';
    DuoPhoneDock.instance.pinned = [
      for (final n in const ['Safari', 'Mail', 'Photos', 'System Settings'])
        DuoLibraryApp(n, n)
    ];
    notifyListeners();
  }

  void _sessionChanged() {
    final ffi = _ffi;
    if (ffi == null || !ffi.ffiModel.pi.isSet.value) return;
    if (_socket != null || _connecting || (_retry?.isActive ?? false)) return;
    if (_failures == 0) _connect();
  }

  /// Why there is no list, for someone who asks for it: null if there is one, or
  /// if we haven't failed yet.
  String? get trouble => _ffi == null || _failures == 0 || features.isNotEmpty
      ? null
      : _refusal.why ?? 'no answer';

  /// Someone wants the list now; try again if we had given up.
  void poke() {
    if (_ffi == null || _socket != null || _connecting) return;
    _retry?.cancel();
    _connect();
  }

  Future<void> _connect() async {
    final run = _run;
    final ffi = _ffi;
    if (!_direct &&
        (ffi == null ||
            !const [
              kPeerPlatformMacOS,
              kPeerPlatformWindows,
              kPeerPlatformLinux
            ].contains(ffi.ffiModel.pi.platform))) {
      return;
    }
    _connecting = true;
    try {
      if (!_direct && !await _openTunnel(ffi!)) throw 'no session token';
      if (run != _run) return;
      Socket? s;
      // The tunnel's local end takes a moment to come up.
      for (var i = 0; s == null; i++) {
        try {
          s = await Socket.connect(
              '127.0.0.1',
              // Preview: a test build of the helper first, if one runs.
              !_direct ? kDuoTunnelPort : (i == 0 ? 47699 : kDuoHelperPort),
              timeout: const Duration(seconds: 2));
        } catch (_) {
          if (i >= (_direct ? 1 : 14)) rethrow;
          await Future.delayed(const Duration(milliseconds: 200));
        }
        if (run != _run) {
          s?.destroy();
          return;
        }
      }
      _socket = s;
      // Writes can fail long after the call; the read side reports the end.
      s.done.catchError((_) {});
      _toldMonitor = DuoMonitor.instance.active;
      s.write('${jsonEncode({
            'duo': 1,
            if (_toldMonitor) 'monitor': true,
            ...?_turn?.hello
          })}\n');
      DuoLibrary.instance
        ..iconsHaveMargin =
            _direct || ffi?.ffiModel.pi.platform == kPeerPlatformMacOS
        ..send = _send;
      s
          .cast<List<int>>()
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen((l) => run == _run ? _line(l) : null,
              onError: (_) => _lost(run, s!),
              onDone: () => _lost(run, s!),
              cancelOnError: true);
    } catch (e) {
      debugPrint('Duo apps: $e');
      if (run == _run) _failed();
    } finally {
      if (run == _run) _connecting = false;
    }
  }

  Future<bool> _openTunnel(FFI ffi) async {
    _closeTunnel();
    final token = bind.sessionGetConnToken(sessionId: ffi.sessionId);
    if (token == null) return false;
    final id = const Uuid().v4obj();
    final err = bind.sessionAddSync(
      sessionId: id,
      id: ffi.id,
      isFileTransfer: false,
      isViewCamera: false,
      isPortForward: true,
      isRdp: false,
      isTerminal: false,
      switchUuid: '',
      forceRelay: false,
      password: '',
      isSharedPassword: false,
      connToken: token,
      loginMethod: '',
    );
    if (err.isNotEmpty) throw err;
    _tunnel = id;
    // Before the start: the session opens the ports saved for this computer.
    await bind.sessionAddPortForward(
        sessionId: id,
        localPort: kDuoTunnelPort,
        remoteHost: '127.0.0.1',
        remotePort: kDuoHelperPort);
    if (_tunnel != id) return false;
    _tunnelEvents = bind.sessionStart(sessionId: id, id: ffi.id).listen((e) {
      if (e is! EventToUI_Event || _tunnel != id) return;
      if (ready || features.isNotEmpty) return;
      _refusal.event(e.field0, () {
        debugPrint('Duo apps: tunnel refused');
        _socket?.destroy();
      });
    });
    return true;
  }

  void _closeTunnel() {
    _refusal.over();
    final id = _tunnel;
    _tunnel = null;
    _tunnelEvents?.cancel();
    _tunnelEvents = null;
    if (id != null) bind.sessionClose(sessionId: id);
  }

  void _drop() {
    final s = _socket;
    _socket = null;
    _focusAsked.reset();
    _hifiAnswer(null);
    DuoLibrary.instance.reset();
    s?.destroy();
    _closeTunnel();
  }

  void _lost(int run, Socket s) {
    if (run != _run || !identical(s, _socket)) return;
    if (ready || features.isNotEmpty)
      _failures = 0; // it worked: keep trying to get it back
    _failed();
  }

  void _failed() {
    _drop();
    final had = ready || features.isNotEmpty;
    apps = [];
    features = {};
    if (had) notifyListeners();
    if (_direct) return;
    // No helper on that computer: stop after a few tries (until poke()).
    if (++_failures > 3) return;
    _retry = Timer(Duration(seconds: 3 * _failures), _connect);
  }

  void _line(String line) {
    try {
      final m = jsonDecode(line) as Map<String, dynamic>;
      if (DuoLibrary.instance.handle(m)) return;
      switch (m['type']) {
        case 'taken':
          final ffi = _ffi;
          stop();
          if (ffi != null) duoPhoneTaken('${m['by']}', ffi, id: ffi.id);
          return;
        case 'hello':
          _refusal.heard();
          _turn?.heard();
          final could = features.contains('fit');
          features = (m['features'] as List).cast<String>().toSet();
          _failures = 0;
          DuoMouse.instance.heard(m['mouse']);
          DuoMic.instance.connected(this);
          if (!features.contains('apps')) apps = [];
          // Also after a reconnect: the helper puts the computer's own screens
          // back when we have been away.
          if (features.contains('fit') && !could) DuoScreenFit.current?.refit();
          break;
        case 'focus':
          _focusAsked.answered(m);
          return;
        case 'hifi':
        case 'hifi-pin':
          _hifiAnswer(m);
          return;
        case 'fit':
          if (supports('keep-screen')) onSizing?.call(m['kept'] == true);
          onFit?.call(m['ok'] == true
              ? Resolution(m['w'] as int, m['h'] as int)
              : null);
          return;
        case 'apps':
          apps = [
            for (final a in m['apps'] as List)
              DuoApp(a['id'] as String, a['name'] as String)
          ];
          front = m['front'] as String;
          // On Windows none is while the desktop shows.
          if (front.isNotEmpty) DuoPhoneDock.instance.appsHeard();
          _failures = 0;
          break;
        case 'icon':
          icons[m['id'] as String] = base64Decode(m['png'] as String);
          break;
        default:
          return;
      }
      notifyListeners();
    } catch (e) {
      debugPrint('Duo apps: bad line: $e');
    }
  }

  void _send(Map<String, dynamic> m) => _socket?.write('${jsonEncode(m)}\n');

  void activate(DuoApp a) {
    DuoMove.instance.unsnap();
    _send({'cmd': 'activate', 'id': a.id});
    pickedApp(a);
  }

  /// It is on its way to the front.
  void pickedApp(DuoApp a) {
    DuoPhoneDock.instance.leftDesktop();
    front = a.id;
    notifyListeners();
  }

  bool get canQuit => features.contains('quit') || (_direct && _socket == null);

  /// Ask it to quit, like ⌘Q. Only the newer helpers can.
  void quit(DuoApp a) {
    _send({'cmd': 'quit', 'id': a.id});
    if (_direct && _socket == null) {
      apps = [
        for (final b in apps)
          if (b.id != a.id) b
      ];
      notifyListeners();
    }
  }

  bool get canHide => features.contains('hide') || (_direct && _socket == null);

  /// Its windows go away, as with ⌘H. The next app comes to the front.
  void hide(DuoApp a) => _send({'cmd': 'hide', 'id': a.id});

  void toggleMic() =>
      DuoMic.instance.toggle(this, can: () => supports('mic'), send: _send);

  void openLauncher() => _send({'cmd': 'launcher'});

  /// After a tap: "text" (it landed in a text field), "none" (nothing to type
  /// in) or "keep" (can't tell, or a field kept the focus).
  void askFocus(void Function(String) answer) {
    _send(
        _focusAsked.ask({'cmd': 'focus'}, (m) => answer(m['state'] as String)));
  }

  /// One question at a time; a new one ends the wait for the last.
  Future<Map<String, dynamic>?> askHifi(Map<String, dynamic> command) {
    _hifiAnswer(null);
    if (!supports('hifi')) return Future.value(null);
    final answer = _hifi = Completer();
    _send(command);
    return answer.future.timeout(duoHifiAnswerWithin, onTimeout: () => null);
  }

  void _hifiAnswer(Map<String, dynamic>? m) {
    final waiting = _hifi;
    _hifi = null;
    if (waiting != null && !waiting.isCompleted) waiting.complete(m);
  }

  bool _toldMonitor = false;

  /// On a monitor DuoDisplay leaves the Mac's windows, menu bar and
  /// notifications as they are.
  void tellMonitor() {
    final on = DuoMonitor.instance.active;
    if (_socket == null || on == _toldMonitor) return;
    _toldMonitor = on;
    _send({'cmd': 'monitor', 'on': on});
  }

  /// Make the computer's screen this size; [onFit] gets the answer. [sharp]:
  /// two pixels to a point or one, else DuoDisplay's own setting.
  void fit(Resolution r, {bool? sharp}) {
    if (supports('keep-screen')) onSizing?.call(null);
    _send({
      'cmd': 'fit',
      'w': r.width,
      'h': r.height,
      if (sharp != null) 'sharp': sharp
    });
  }

  /// Back to the computer's own screens. Also happens when we disconnect.
  void unfit() => _send({'cmd': 'unfit'});
}

// ---------------------------------------------------------------- opening it

/// The Apps button on the keyboard's bar: the app switcher, or the shortcut menu
/// when the other computer can't tell us its apps.
void duoOpenApps(BuildContext context, GlobalKey anchor, FFI ffi) {
  if (duoOpenCards(context, ffi)) return;
  DuoAppsLink.instance.poke();
  duoShortcutMenu(context, anchor, ffi, duoAppShortcuts(ffi));
}

/// The rail's Dock button: our dock, or the computer's own if it can't tell us
/// its apps. The first DuoHelper versions can't say what is in the taskbar: that
/// itself.
void duoDockButton(BuildContext context, GlobalKey anchor, FFI ffi) {
  final dock = DuoPhoneDock.instance;
  final trouble = DuoAppsLink.instance.trouble;
  if (trouble != null &&
      !dock.usable &&
      ffi.ffiModel.pi.platform != kPeerPlatformMacOS) {
    // A Mac's own Dock can come up without the helper, a PC's taskbar can't.
    DuoAppsLink.instance.poke();
    showToast("Can't reach DuoDesk on the computer ($trouble). Trying again.");
    return;
  }
  if (!dock.usable ||
      ffi.ffiModel.pi.platform == kPeerPlatformWindows &&
          !DuoLibrary.instance.features.contains('pinned')) {
    return duoShowDock(ffi);
  }
  final last = dock.closedBy;
  dock.closedBy = null;
  final box = anchor.currentContext?.findRenderObject() as RenderBox?;
  if (last != null &&
      box != null &&
      DateTime.now().difference(last.$1).inMilliseconds < 650 &&
      (box.localToGlobal(Offset.zero) & box.size).contains(last.$2)) {
    return duoShowDesktop(ffi);
  }
  dock.isOpen ? dock.dismiss() : dock.showOver();
}

/// An app's icon, or its first letter until the icon is here.
class DuoAppIcon extends StatelessWidget {
  final String id, name;
  final double size;
  const DuoAppIcon(
      {super.key, required this.id, required this.name, required this.size});

  @override
  Widget build(BuildContext context) {
    final link = DuoAppsLink.instance;
    final png = link.icons[id];
    if (png == null) {
      return Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
            color: HSLColor.fromAHSL(
                    1, (name.hashCode % 360).toDouble(), 0.45, 0.45)
                .toColor(),
            borderRadius: BorderRadius.circular(size * 0.23)),
        child: Text(name.isEmpty ? '' : name.characters.first,
            style: TextStyle(color: Colors.white, fontSize: size * 0.5)),
      );
    }
    // Mac icons carry a margin around the tile, others don't.
    final s = link.iconsHaveMargin ? size * 1.2 : size;
    return SizedBox.square(
      dimension: size,
      child: OverflowBox(
        maxWidth: s,
        maxHeight: s,
        child: Image.memory(png,
            width: s,
            height: s,
            gaplessPlayback: true,
            filterQuality: FilterQuality.medium),
      ),
    );
  }
}

/// The App Library's icon, in the colour of the buttons around it.
class DuoLauncherIcon extends StatelessWidget {
  final double size;
  const DuoLauncherIcon({super.key, required this.size});

  @override
  Widget build(BuildContext context) => CustomPaint(
      size: Size.square(size),
      painter: _LauncherPainter(IconTheme.of(context).color ?? Colors.white));
}

/// The A of macOS's Applications folder: a pencil and a brush over a ruler
/// (the owner).
class _LauncherPainter extends CustomPainter {
  final Color color;
  _LauncherPainter(this.color);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 24, size.height / 24);
    final line = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 1.5;
    final clear = Paint()..blendMode = BlendMode.clear;
    canvas.saveLayer(const Rect.fromLTRB(-2, -2, 26, 26), Paint());
    // Each one covers what is behind it, with a little room around it.
    void part(Path p) {
      canvas.drawPath(p, clear);
      canvas.drawPath(
          p,
          Paint()
            ..blendMode = BlendMode.clear
            ..style = PaintingStyle.stroke
            ..strokeJoin = StrokeJoin.round
            ..strokeWidth = 3.6);
      canvas.drawPath(p, line);
    }

    // The ruler.
    part(Path()
      ..addRRect(RRect.fromLTRBR(1, 14, 23, 18.4, const Radius.circular(1))));
    for (final x in const [4.0, 20.0, 12.0]) {
      canvas.drawLine(Offset(x, 14), Offset(x, 16), line..strokeWidth = 1.2);
    }
    line.strokeWidth = 1.5;
    // From their tips at the bottom up to the top of the A.
    void leg(double x, double lean, Path p) {
      canvas.save();
      canvas.translate(x, 22.6);
      canvas.rotate(lean);
      part(p);
      canvas.restore();
    }

    // The brush, with its round tuft.
    leg(
        20.6,
        -0.46,
        Path()
          ..moveTo(-1.5, -6.6)
          ..lineTo(-1.1, -21.2)
          ..quadraticBezierTo(0, -23, 1.1, -21.2)
          ..lineTo(1.5, -6.6)
          ..quadraticBezierTo(3.4, -2.6, 0, 0)
          ..quadraticBezierTo(-3.4, -2.6, -1.5, -6.6)
          ..close());
    // The pencil, with its point.
    leg(
        3.4,
        0.46,
        Path()
          ..moveTo(0, 0)
          ..lineTo(-1.9, -4.2)
          ..lineTo(-1.9, -21)
          ..quadraticBezierTo(0, -23.4, 1.9, -21)
          ..lineTo(1.9, -4.2)
          ..close());
    canvas.restore();
    canvas.restore();
  }

  @override
  bool shouldRepaint(_LauncherPainter old) => old.color != color;
}
