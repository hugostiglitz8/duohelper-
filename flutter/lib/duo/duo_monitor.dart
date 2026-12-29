// DuoDesk: the phone plugged into a monitor (the owner, 2026-12-24).
//
// The computer's screen goes to the monitor, in the monitor's own resolution,
// and nothing is arranged for the phone any more: no rail, no dock, no windows
// filling the screen. As if the monitor were plugged into the computer. The
// phone becomes the remote (duo_remote.dart), or goes dark while both a mouse
// and a keyboard are paired with it and work.
//
// It is the session that was open already; only where its picture goes changes.
// DuoMonitor.swift draws it, reads the mouse, and says what is plugged in.
// Keys and the pointer go RustDesk's own way, so all of this also works with a
// locked Mac, Windows and Linux.

import 'dart:async';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/duo/duo_actions.dart';
import 'package:flutter_hbb/duo/duo_apps.dart';
import 'package:flutter_hbb/duo/duo_assistive.dart';
import 'package:flutter_hbb/duo/duo_gesture_engine.dart';
import 'package:flutter_hbb/duo/duo_gestures.dart';
import 'package:flutter_hbb/duo/duo_keyboard.dart';
import 'package:flutter_hbb/duo/duo_laptop.dart';
import 'package:flutter_hbb/duo/duo_landing.dart';
import 'package:flutter_hbb/duo/duo_library.dart';
import 'package:flutter_hbb/duo/duo_monitor_display.dart';
import 'package:flutter_hbb/duo/duo_mouse.dart';
import 'package:flutter_hbb/duo/duo_pad.dart';
import 'package:flutter_hbb/duo/duo_picture.dart';
import 'package:flutter_hbb/duo/duo_remote.dart';
import 'package:flutter_hbb/duo/duo_remote_link.dart';
import 'package:flutter_hbb/duo/duo_screen_fit.dart';
import 'package:flutter_hbb/duo/duo_sheet.dart';
import 'package:flutter_hbb/models/input_model.dart';
import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_hbb/models/platform_model.dart';

/// A size to ask the computer for. [sharp]: two pixels to a point (Macs only).
typedef DuoMonitorSize = ({Resolution size, bool sharp});

bool duoSameSize(Resolution a, Resolution b) =>
    a.width == b.width && a.height == b.height;

bool duoSameMonitorSize(DuoMonitorSize a, DuoMonitorSize b) =>
    a.sharp == b.sharp && duoSameSize(a.size, b.size);

/// The helpers make nothing longer.
const _longest = 4096;

/// A monitor that doesn't say what it is gets a picture of 640 x 480 or so from
/// iOS. The desktop is 1080p then, scaled to whatever is there.
Size _known(Size pixels) =>
    pixels.shortestSide < 700 ? const Size(1920, 1080) : pixels;

Resolution _within(double w, double h) {
  final k = min(1.0, _longest / max(w, h));
  int even(double v) => (v * k).round() & ~1;
  return Resolution(even(w), even(h));
}

/// A Mac's lines on a monitor with this many, in points. 4K gets 1440, as the owner
/// has their MacBook on the same monitor (2026-12-28): macOS's own 1080 is a third
/// bigger, and was too big. 5K and more get half, like macOS.
double _points(double short) => max(1440.0, short / 2);

/// So many lines that a Mac needs two pixels to a point.
bool _fine(Size z) => z.shortestSide >= 2000;

/// What to ask the computer for. A Mac counts in points: two pixels to a point
/// on a 4K monitor, and one on 1440p or 1080p. The phone makes what is more than
/// the monitor's pixels smaller, as macOS does there.
/// [canPlain]: this DuoDisplay can also do the latter. A monitor too wide for
/// the helpers gets its shape, a little smaller.
DuoMonitorSize duoMonitorTarget(String platform, Size pixels,
    {bool canPlain = true}) {
  final z = _known(pixels);
  if (platform != kPeerPlatformMacOS) {
    return (size: _within(z.width, z.height), sharp: false);
  }
  if (_fine(z)) {
    final k = _points(z.shortestSide) / z.shortestSide;
    return (size: _within(z.width * k, z.height * k), sharp: true);
  }
  return (size: _within(z.width, z.height), sharp: !canPlain);
}

/// The best size and then others of the monitor's shape, biggest first. On a 4K
/// monitor a Mac has sharp ones like in its own settings, and two with a quarter
/// of the pixels, in case the sharp ones are slow. No 4K at one pixel to a point
/// on a Mac: tiny, and the mini took too long to make it (2026-12-24).
List<DuoMonitorSize> duoMonitorChoices(String platform, Size pixels,
    {bool canPlain = true}) {
  final z = _known(pixels);
  final mac = platform == kPeerPlatformMacOS;
  final all = [duoMonitorTarget(platform, pixels, canPlain: canPlain)];
  void add(int short, bool sharp) {
    final k = short / z.shortestSide;
    if (k > 1 || z.longestSide * k > _longest) return;
    final o = (size: _within(z.width * k, z.height * k), sharp: sharp);
    if (!all.any((p) => duoSameMonitorSize(o, p))) all.add(o);
  }

  if (mac && _fine(z)) {
    for (final short in const [1692, 1440, 1296, 1080, 720]) {
      add(short, true);
    }
    for (final short in [
      if (canPlain) ...const [1440, 1080]
    ]) {
      add(short, false);
    }
    return all;
  }
  for (final short in const [2160, 1440, 1080, 720]) {
    if (mac && short / z.shortestSide <= .5) add(short, true);
    if (!mac || canPlain) add(short, false);
  }
  return all;
}

/// Up to five of them, from the biggest text to the most room, like the row in a
/// Mac's Displays settings. Without the ones that only save pixels.
List<DuoMonitorSize> duoMonitorSteps(String platform, Size pixels,
    {bool canPlain = true}) {
  final z = _known(pixels);
  final mac = platform == kPeerPlatformMacOS, fine = mac && _fine(z);
  final all = [duoMonitorTarget(platform, pixels, canPlain: canPlain)];
  for (final short in fine
      ? const [900, 1080, 1296, 1692]
      : const [720, 900, 1080, 1440, 1800, 2160]) {
    final k = short / z.shortestSide;
    if (k > 1 || z.longestSide * k > _longest) continue;
    final size = _within(z.width * k, z.height * k);
    if (all.any((p) => duoSameSize(p.size, size))) continue;
    all.add((size: size, sharp: mac && (fine || k <= .5 || !canPlain)));
  }
  all.sort((a, b) => a.size.height - b.size.height);
  return all.sublist(max(0, all.length - 5));
}

class DuoMonitor extends ChangeNotifier {
  static final DuoMonitor instance = DuoMonitor._();
  DuoMonitor._();

  static const _channel = MethodChannel('duo/monitor');

  /// The monitor's, in pixels.
  Size? size;
  Size? _lastSize; // unplugged, and maybe back in a moment
  bool mouse = false, keyboard = false;

  /// iOS lists a paired mouse without passing on what it does, as long as
  /// AssistiveTouch is off (the owner's MX Master 3, 2026-12-28).
  bool assistive = false;

  /// iOS sends the monitor HDR; null: it didn't say.
  bool? hdr;

  /// So only one that has moved counts.
  bool mouseWorks = false;

  FFI? _ffi;
  bool _enabled = false, _was = false;

  /// Another size than the monitor's own, picked in the remote's settings or on
  /// the computer.
  DuoMonitorSize? choice;

  /// The computer couldn't make that size: 1080p.
  bool _fellBack = false;

  bool get _onMac => _ffi != null && duoIsMac(_ffi!);

  String get _option =>
      'duo-monitor-${size!.width.round()}x${size!.height.round()}'
      '${_onMac ? '-mac' : ''}';

  /// What the computer's screen should be.
  DuoMonitorSize wanted(String platform, {bool canPlain = true}) {
    if (_fellBack) {
      return duoMonitorTarget(platform, const Size(1920, 1080),
          canPlain: canPlain);
    }
    final c = choice;
    if (c == null) return duoMonitorTarget(platform, size!, canPlain: canPlain);
    return (size: c.size, sharp: c.sharp || _onMac && !canPlain);
  }

  /// Normal or HD for this monitor, and what the session had before it.
  String get _pictureOption => '$_option-picture';
  DuoPictureMode? _pictureBefore;
  VoidCallback? _pictureWaits;

  Future<void> choosePicture(DuoPictureMode m) async {
    final p = _ffi == null ? null : DuoPictureQuality.of(_ffi!);
    if (p == null || size == null) return;
    if (p.mode == DuoPictureMode.hifi || m == DuoPictureMode.hifi) {
      return p.pick(m);
    }
    _pictureBefore ??= p.mode;
    bind.mainSetLocalOption(key: _pictureOption, value: m.name);
    await p.forNow(m);
  }

  void _monitorPicture(FFI ffi) {
    final p = DuoPictureQuality.of(ffi);
    if (p == null) return;
    if (_pictureWaits != null) p.changes.removeListener(_pictureWaits!);
    _pictureWaits = null;
    final before = _pictureBefore;
    if (!active) {
      _pictureBefore = null;
      if (before != null && p.mode != DuoPictureMode.hifi) p.forNow(before);
      return;
    }
    final kept = DuoPictureMode.values
        .asNameMap()[bind.mainGetLocalOption(key: _pictureOption)];
    if (kept == null) return;
    Future<void> set() async {
      if (p.mode == DuoPictureMode.hifi || p.mode == kept) return;
      // HD asks first there (duo_picture_pick.dart).
      if (kept == DuoPictureMode.hd &&
          await duoMobileData().catchError((_) => false)) return;
      if (!active || !identical(ffi, _ffi)) return;
      _pictureBefore ??= p.mode;
      await p.forNow(kept);
    }

    if (p.mode != null) {
      set();
      return;
    }
    // Plugged in from the start: RustDesk's own comes first.
    void waits() {
      p.changes.removeListener(waits);
      _pictureWaits = null;
      set();
    }

    _pictureWaits = waits;
    p.changes.addListener(waits);
  }

  /// In the settings, kept for this monitor. Null: its own.
  void choose(DuoMonitorSize? c) {
    if (size == null) return;
    choice = c;
    _fellBack = false;
    bind.mainSetLocalOption(
        key: _option,
        value: c == null
            ? ''
            : '${c.size.width}x${c.size.height}${c.sharp ? '@2' : ''}');
    DuoScreenFit.current?.refit();
    if (_sample && active) _drawSample().catchError((e) => debugPrint('$e'));
    notifyListeners();
  }

  /// Someone changed it on the computer: so be it, also when the connection
  /// comes back. Not kept for the next session.
  void chosenThere(DuoMonitorSize c) {
    choice = c;
    _fellBack = false;
    notifyListeners();
  }

  /// False: 1080p didn't work either.
  bool fallBack() {
    if (_fellBack) return false;
    return _fellBack = true;
  }

  void _readChoice() {
    choice = null;
    _fellBack = false;
    if (size == null) return;
    final m = RegExp(r'^(\d+)x(\d+)(@2)?$')
        .firstMatch(bind.mainGetLocalOption(key: _option));
    if (m == null) return;
    choice = (
      size: Resolution(int.parse(m[1]!), int.parse(m[2]!)),
      sharp: m[3] != null
    );
  }

  bool get active => size != null && _enabled;

  /// Nothing for the phone to do.
  bool get paired => mouseWorks && keyboard;

  /// [ffi]'s session is on the screen.
  void start(FFI ffi) {
    if (!isIOS) return;
    _ffi = ffi;
    _channel.setMethodCallHandler(_heard);
    ffi.ffiModel.addListener(_sessionChanged);
    ffi.cursorModel.addListener(_pointerChanged);
    DuoAssistive.instance.again();
    _sessionChanged();
  }

  void stop(FFI ffi) {
    if (!identical(ffi, _ffi)) return;
    ffi.ffiModel.removeListener(_sessionChanged);
    ffi.cursorModel.removeListener(_pointerChanged);
    _ffi = null;
    _sample = false;
    _mouse = null;
    _shape = null;
    size = _lastSize = null;
    choice = null;
    hdr = null;
    _pictureBefore = null;
    _pictureWaits = null;
    _was = false;
    if (_enabled) _tell('enable', false);
    _enabled = false;
    DuoAssistive.instance.heard();
  }

  Future<void> _tell(String what, [Object? arguments]) =>
      _channel.invokeMethod(what, arguments).catchError((e) {
        debugPrint('Duo monitor: $e');
      });

  /// Not before there is a picture: until then the monitor shows the phone, with
  /// RustDesk's questions.
  void _sessionChanged() {
    final ffi = _ffi;
    if (_enabled || ffi == null || !ffi.ffiModel.pi.isSet.value) return;
    _enabled = true;
    _tell('enable', true);
  }

  Future<dynamic> _heard(MethodCall call) async {
    final a = call.arguments;
    switch (call.method) {
      case 'assistive':
        DuoAssistive.instance.answered(a as String);
      case 'state':
        changed(
            size: a['w'] == null
                ? null
                : Size((a['w'] as int).toDouble(), (a['h'] as int).toDouble()),
            mouse: a['mouse'] == true,
            keyboard: a['keyboard'] == true,
            assistive: a['assistive'] == true,
            hdr: a['hdr'] as bool?);
      case 'mouse':
        mouseUsed();
        _mouse?.move(Offset(a[0] as double, a[1] as double), a[2] as double);
      case 'wheel':
        mouseUsed();
        _mouse?.wheel(Offset(a[0] as double, a[1] as double));
      case 'button':
        lastButton = DateTime.now();
        clicks.value++;
        mouseUsed();
        _mouse?.button(a[0] as int, a[1] == 1);
    }
  }

  DuoMonitorMouse? _mouse;

  /// AssistiveTouch's page in the iPhone's Settings.
  Future<void> openAssistive() async {
    bool ok = false;
    try {
      ok = await _channel.invokeMethod('assistive') == true;
    } catch (e) {
      debugPrint('Duo monitor: $e');
    }
    if (!ok) showToast('Open Settings, Accessibility, Touch, AssistiveTouch');
  }

  /// Counts the mouse's moves: the phone goes dark again once it is in use.
  final lastMouse = ValueNotifier<int>(0);
  DateTime lastButton = DateTime(0);

  /// Counts what its buttons do.
  final clicks = ValueNotifier<int>(0);

  /// The iPhone's Settings. Apps can't open a page of the system's own there.
  void openSettings() => _tell('settings');

  @visibleForTesting
  void mouseUsed() {
    lastMouse.value++;
    if (mouseWorks) return;
    mouseWorks = true;
    _tellAssistive();
    notifyListeners();
  }

  void _tellAssistive() => DuoAssistive.instance
      .heard(monitor: active, mouse: mouse, works: mouseWorks);

  /// UI preview and tests: as if [ffi]'s session were on, with a drawing for
  /// its picture.
  bool _sample = false;
  void preview(FFI ffi) {
    _ffi = ffi;
    _sample = true;
    _channel.setMethodCallHandler(_heard);
    _enabled = true;
    _tell('enable', true);
  }

  Future<void> _drawSample() async {
    // As big as the computer's screen would be, the monitor scales it.
    final o = wanted(_ffi!.ffiModel.pi.platform,
        canPlain: DuoAppsLink.instance.supports('monitor'));
    final z = Size(o.size.width.toDouble(), o.size.height.toDouble()) *
        (o.sharp ? 2 : 1);
    await _channel.invokeMethod('frame', {
      'id': 'sample',
      'display': 0,
      'w': z.width.round(),
      'h': z.height.round()
    });
    _tell('pointer', [z.width / 2, z.height / 2]);
  }

  @visibleForTesting
  void changed(
      {Size? size,
      bool mouse = false,
      bool keyboard = false,
      bool assistive = false,
      bool? hdr}) {
    if (_ffi == null) return;
    final other = size != this.size;
    this.size = size;
    this.mouse = mouse;
    this.keyboard = keyboard;
    this.assistive = assistive;
    this.hdr = hdr;
    // Unplugged, AssistiveTouch goes off, and iOS goes on listing the mouse.
    if (!mouse || size == null) mouseWorks = false;
    _tellAssistive();
    final ffi = _ffi!;
    if (size != null && size != _lastSize) {
      _lastSize = size;
      _readChoice();
    }
    if (active != _was) {
      _was = active;
      _mouse = active ? DuoMonitorMouse(ffi) : null;
      _shape = null;
      DuoAppsLink.instance.tellMonitor();
      // Keys held on the one screen would stay down on the other.
      ffi.inputModel.resetModifiers();
      if (active) _pointerChanged();
      if (!_sample) _again(ffi);
      _monitorPicture(ffi);
      final helper = DuoAppsLink.instance;
      if (!active && !duoAutoFitEnabled && helper.supports('fit')) {
        helper.unfit(); // the phone itself wants no size
      }
    }
    if (_sample && active) _drawSample().catchError((e) => debugPrint('$e'));
    if (other) DuoScreenFit.current?.refit();
    notifyListeners();
  }

  /// A computer only sends what changes: have it send everything once.
  Future<void> _again(FFI ffi) async {
    await Future.delayed(const Duration(milliseconds: 300));
    if (!identical(ffi, _ffi)) return;
    await sessionRefreshVideo(ffi.sessionId, ffi.ffiModel.pi);
  }

  // ------------------------------------------------------------ the picture

  /// A new picture is waiting in RustDesk's buffer. True: the monitor has it, and
  /// the phone needn't make one of it too, which takes as long again.
  Future<bool> frame(FFI ffi, int display, int bytes) async {
    if (!active || !identical(ffi, _ffi)) return false;
    final pi = ffi.ffiModel.pi;
    if (display != pi.currentDisplay) return false;
    final r = pi.getDisplayRect(display);
    if (r == null) return false;
    final w = r.width.toInt(), h = r.height.toInt();
    // While the size changes: neither can be made of it.
    if (bytes != w * h * 4) return true;
    try {
      if (await _channel.invokeMethod('frame', {
            'id': ffi.sessionId.toString(),
            'display': display,
            'w': w,
            'h': h
          }) !=
          true) return false;
    } catch (e) {
      debugPrint('Duo monitor: $e');
      return false;
    }
    // The phone's own picture is still asked how big the screen is.
    final image = ffi.imageModel.image;
    return image != null && image.width == w && image.height == h;
  }

  // ------------------------------------------------------------ the pointer

  Offset? _at;
  ui.Image? _shape;

  void _pointerChanged() {
    final c = _ffi?.cursorModel;
    if (c == null || !active) return;
    final image = c.image ?? preDefaultCursor.image;
    if (image != null && !identical(image, _shape)) {
      _shape = image;
      final own = c.image != null;
      _sendShape(image, own ? c.hotx : image.width / 2,
          own ? c.hoty : image.height / 2);
    }
    final at = Offset(c.x, c.y);
    if (at == _at) return;
    _at = at;
    _tell('pointer', [at.dx, at.dy]);
  }

  Future<void> _sendShape(ui.Image image, double x, double y) async {
    try {
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      if (png == null || !identical(image, _shape)) return;
      await _tell('shape', {'png': png.buffer.asUint8List(), 'x': x, 'y': y});
      _at = null;
      _pointerChanged();
    } catch (e) {
      debugPrint('Duo monitor: $e'); // let go meanwhile: the next one comes
    }
  }
}

// ---------------------------------------------------------------- the mouse

/// Puts the pointer [by] further, in the picture's pixels, and says where.
Offset duoPointerBy(Offset at, Offset by, Rect screen) => Offset(
    (at.dx + by.dx).clamp(screen.left, max(screen.left, screen.right - 1)),
    (at.dy + by.dy).clamp(screen.top, max(screen.top, screen.bottom - 1)));

/// How many of the picture's pixels a point has.
double duoPixelsPerPoint(FFI ffi) => duoIsMac(ffi)
    ? max(1.0, ffi.ffiModel.pi.tryGetDisplay()?.scale ?? 1.0)
    : 1.0;

Future<void> duoMovePointer(FFI ffi, Offset by) async {
  final screen = ffi.ffiModel.rect;
  if (screen == null) return;
  final c = ffi.cursorModel;
  final to = duoPointerBy(c.offset, by, screen);
  c.duoMoveTo(to); // on the monitor at once, not when the computer answers
  await ffi.inputModel.moveMouse(to.dx, to.dy);
  DuoLanding.moved();
}

/// A mouse paired with the phone.
class DuoMonitorMouse {
  final FFI ffi;
  DuoMonitorMouse(this.ffi);

  // One after the other: a click must not overtake the move before it.
  Future<void> _line = Future.value();
  Offset _by = Offset.zero;
  bool _waiting = false;

  void _do(Future<void> Function() job) {
    _line = _line.then((_) => job()).catchError((e) {
      debugPrint('Duo mouse: $e');
    });
  }

  /// [ms]: how long the mouse took for it.
  void move(Offset by, double ms) {
    _by += DuoMouse.instance.points(by, ms) * duoPixelsPerPoint(ffi);
    if (_waiting) return;
    _waiting = true;
    _do(() {
      final by = _by;
      _by = Offset.zero;
      _waiting = false;
      return duoMovePointer(ffi, by);
    });
  }

  void button(int n, bool down) {
    if (n < 0 || n > 2) return;
    final b =
        const [MouseButtons.left, MouseButtons.right, MouseButtons.wheel][n];
    _do(() async {
      await DuoLanding.beforeButton(ffi);
      await ffi.inputModel.sendMouse(down ? 'down' : 'up', b);
      // In a text field, and no keyboard but the phone's.
      if (n == 0 && !down && !DuoMonitor.instance.keyboard) duoAfterClick(ffi);
    });
  }

  Offset _rolled = Offset.zero;

  void wheel(Offset by) {
    final input = ffi.inputModel;
    if (!input.keyboardPerm || input.isViewCamera) return;
    final platform = ffi.ffiModel.pi.platform;
    // A notch is about 6: 40 points on a Mac.
    var k = DuoMouse.instance.scrolling * 6.7;
    if (!DuoMouse.instance.natural) k = -k;
    if (platform == kPeerPlatformWindows) k *= 2.5;
    if (platform == kPeerPlatformLinux) k *= 0.06;
    _rolled += by * k;
    final x = _rolled.dx.truncate(), y = _rolled.dy.truncate();
    if (x == 0 && y == 0) return;
    _rolled -= Offset(x.toDouble(), y.toDouble());
    _do(() => bind.sessionSendMouse(
        sessionId: ffi.sessionId,
        msg: '{"type": "trackpad", "x": "$x", "y": "$y"}'));
  }
}

// ---------------------------------------------------------------- the phone

/// The remote for the session that is on the monitor.
class DuoMonitorLink extends DuoRemoteLink {
  final FFI ffi;

  /// The page takes its keyboard back.
  final VoidCallback typed;
  DuoMonitorLink(this.ffi, {required this.typed}) : super(ffi.id) {
    state = DuoRemoteState.ready;
  }

  @override
  Future<void> start() async {}
  @override
  Future<void> stop() async {} // the session goes on
  @override
  void poke() {}

  @override
  DuoGestureSink sink() => duoMonitorSink(ffi);
  @override
  void fieldClosed() => typed();
  @override
  bool get opensKeyboard => !DuoMonitor.instance.keyboard;
  @override
  bool get isMonitor => true;

  @override
  bool get hasMedia =>
      duoIsMac(ffi) && DuoLibrary.instance.features.contains('remote');
  @override
  void media(String key) => DuoLibrary.instance.send
      ?.call({'cmd': 'input', 'k': 'media', 'key': key});
  @override
  void missionControl() => duoMissionControl(ffi);
  @override
  void search() => duoIsMac(ffi)
      ? duoSend(ffi, 'VK_SPACE', cmd: true)
      : duoSend(ffi, 'VK_S', cmd: true);
  @override
  void toggleMic() => DuoAppsLink.instance.toggleMic();
  @override
  Widget bar({required bool small}) => DuoMonitorBar(ffi: ffi, small: small);

  @override
  void type(String text) {
    if (text.isEmpty) return;
    final all = text.characters;
    if (all.length > 1 && duoHeld(ffi.inputModel).isEmpty) {
      bind.sessionInputString(sessionId: ffi.sessionId, value: text);
      return;
    }
    for (final c in all) {
      duoInputKey(
          ffi, switch (c) { '\n' => 'VK_RETURN', ' ' => 'VK_SPACE', _ => c });
    }
  }
}

Widget _note(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Text(text,
            style: const TextStyle(color: Colors.white54, fontSize: 15)),
      ),
    );

const _assistiveHelp = 'An iPhone only passes a mouse on to apps while '
    'AssistiveTouch is on. Turn it on in the Settings app: Accessibility, '
    'Touch, AssistiveTouch.';

class _AssistiveButton extends StatelessWidget {
  const _AssistiveButton();

  @override
  Widget build(BuildContext context) => TextButton(
        style: TextButton.styleFrom(
            foregroundColor: const Color(0xFF0A84FF),
            padding: const EdgeInsets.symmetric(horizontal: 8),
            minimumSize: const Size(0, 44)),
        onPressed: DuoMonitor.instance.openAssistive,
        child: const Text('Open AssistiveTouch settings',
            style: TextStyle(fontSize: 16)),
      );
}

class _MouseHelp extends StatelessWidget {
  const _MouseHelp();

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: DuoAssistive.instance,
        builder: (_, __) => Text(
            DuoAssistive.instance.isOn
                ? 'A mouse is paired. Move it to start. If nothing happens, '
                    'AssistiveTouch is off again.'
                : 'A mouse is paired. $_assistiveHelp',
            style: const TextStyle(color: Colors.white, fontSize: 15)),
      );
}

/// The shortcut that switches AssistiveTouch: set it up, or run it by hand when
/// that didn't happen by itself.
class _MouseButton extends StatelessWidget {
  const _MouseButton();

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: DuoAssistive.instance,
        builder: (context, _) {
          final a = DuoAssistive.instance;
          if (!a.offered) return const SizedBox.shrink();
          return TextButton(
            style: TextButton.styleFrom(
                foregroundColor: const Color(0xFF0A84FF),
                padding: const EdgeInsets.symmetric(horizontal: 8),
                minimumSize: const Size(0, 44)),
            onPressed: a.busy
                ? null
                : () => a.auto
                    ? a.run(true)
                    : showDuoAssistiveSetup(context,
                        settings: DuoMonitor.instance.openAssistive),
            child: Text(a.auto ? 'Turn it on now' : 'Let DuoDesk turn it on',
                style: const TextStyle(fontSize: 16)),
          );
        },
      );
}

/// What a mouse needs, below its settings.
class DuoMonitorMouseMore extends StatelessWidget {
  const DuoMonitorMouseMore({super.key});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: DuoMonitor.instance,
        builder: (_, __) {
          final m = DuoMonitor.instance;
          return Column(mainAxisSize: MainAxisSize.min, children: [
            if (!m.mouseWorks && !m.assistive && !duoOnPad) ...[
              _note(_assistiveHelp),
              const Align(
                alignment: Alignment.centerLeft,
                child: Padding(
                  padding: EdgeInsets.only(left: 12),
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [_MouseButton(), _AssistiveButton()]),
                ),
              ),
            ],
            DuoAssistiveSwitch(settings: m.openAssistive),
          ]);
        },
      );
}

/// The two that are always at hand while a monitor is plugged in (the owner,
/// 2026-12-28): above the trackpad, and on the dark page.
class DuoMonitorBar extends StatelessWidget {
  final FFI ffi;

  /// Only the icons, where there is no room.
  final bool small;
  const DuoMonitorBar({super.key, required this.ffi, this.small = false});

  void _open(BuildContext context, String title, Widget child) {
    // With AssistiveTouch a click of the mouse is a tap here too.
    if (DateTime.now().difference(DuoMonitor.instance.lastButton) <
        const Duration(milliseconds: 500)) return;
    showDuoSheet(context, title, child);
  }

  Widget _button(IconData icon, String label, VoidCallback onTap) => Semantics(
        label: '$label settings',
        button: true,
        excludeSemantics: true,
        child: TextButton(
          style: TextButton.styleFrom(
              foregroundColor: Colors.white,
              backgroundColor: kDuoKeyColor,
              padding: EdgeInsets.zero,
              minimumSize: Size(small ? 52 : 0, small ? 44 : 56),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(small ? 9 : 14))),
          onPressed: onTap,
          child: small
              ? Icon(icon, size: 21)
              : Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  Icon(icon, size: 24),
                  const SizedBox(width: 9),
                  Flexible(
                      child: Text(label,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 17, fontWeight: FontWeight.w600))),
                ]),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final display = _button(Icons.desktop_windows_outlined, 'Display',
        () => _open(context, 'Display', DuoMonitorDisplay(ffi: ffi)));
    final mouse = _button(
        Icons.mouse_outlined,
        'Mouse',
        () => _open(context, 'Mouse',
            const DuoMouseSettings(more: DuoMonitorMouseMore())));
    return Row(
        mainAxisSize: small ? MainAxisSize.min : MainAxisSize.max,
        children: [
          small ? display : Expanded(child: display),
          SizedBox(width: small ? 5 : 8),
          small ? mouse : Expanded(child: mouse),
        ]);
  }
}

// ---------------------------------------------------------------- the keyboard

/// iOS never tells an app about ⌘Tab and ⌘Space. For a Mac, ⌥Tab and ⌥Space
/// become those, and ⌘ stays down until ⌥ is let go, so that ⌥ with Tab again
/// goes on through the Mac's apps. Windows and Linux use Alt+Tab as it is.
class DuoMonitorKeys {
  /// The ⌥ that is ⌘ on the Mac for now.
  PhysicalKeyboardKey? _swapped;

  static LogicalKeyboardKey _alt(PhysicalKeyboardKey k) =>
      k == PhysicalKeyboardKey.altLeft
          ? LogicalKeyboardKey.altLeft
          : LogicalKeyboardKey.altRight;

  /// What the computer gets for [e].
  List<KeyEvent> events(KeyEvent e,
      {required bool mac, required Set<PhysicalKeyboardKey> held}) {
    final key = e.physicalKey;
    KeyEvent command(bool down) => down
        ? KeyDownEvent(
            physicalKey: PhysicalKeyboardKey.metaLeft,
            logicalKey: LogicalKeyboardKey.metaLeft,
            timeStamp: e.timeStamp)
        : KeyUpEvent(
            physicalKey: PhysicalKeyboardKey.metaLeft,
            logicalKey: LogicalKeyboardKey.metaLeft,
            timeStamp: e.timeStamp);
    if (key == _swapped) {
      if (e is! KeyUpEvent) return const [];
      _swapped = null;
      return [command(false)];
    }
    if (!mac || _swapped != null || e is! KeyDownEvent) return [e];
    if (key != PhysicalKeyboardKey.tab && key != PhysicalKeyboardKey.space) {
      return [e];
    }
    final alts = [
      for (final k in const [
        PhysicalKeyboardKey.altLeft,
        PhysicalKeyboardKey.altRight
      ])
        if (held.contains(k)) k
    ];
    // With ⌘ or ⌃ as well it is another shortcut.
    final other = const [
      PhysicalKeyboardKey.metaLeft,
      PhysicalKeyboardKey.metaRight,
      PhysicalKeyboardKey.controlLeft,
      PhysicalKeyboardKey.controlRight
    ].any(held.contains);
    if (alts.length != 1 || other) return [e];
    _swapped = alts.first;
    return [
      KeyUpEvent(
          physicalKey: alts.first,
          logicalKey: _alt(alts.first),
          timeStamp: e.timeStamp),
      command(true),
      // Without the character that ⌥ made of it.
      KeyDownEvent(
          physicalKey: key, logicalKey: e.logicalKey, timeStamp: e.timeStamp),
    ];
  }

  /// The keys go somewhere else before ⌥ is let go (unplugged, another page): ⌘
  /// must not stay down on the Mac, or every click there is a ⌘-click.
  KeyEvent? release() {
    if (_swapped == null) return null;
    _swapped = null;
    return const KeyUpEvent(
        physicalKey: PhysicalKeyboardKey.metaLeft,
        logicalKey: LogicalKeyboardKey.metaLeft,
        timeStamp: Duration.zero);
  }
}

/// RustDesk's RawKeyFocusScope, with [DuoMonitorKeys] in between.
class DuoMonitorKeyScope extends StatefulWidget {
  final FFI ffi;
  final FocusNode focusNode;
  final Widget child;
  const DuoMonitorKeyScope(
      {super.key,
      required this.ffi,
      required this.focusNode,
      required this.child});

  @override
  State<DuoMonitorKeyScope> createState() => _DuoMonitorKeyScopeState();
}

class _DuoMonitorKeyScopeState extends State<DuoMonitorKeyScope> {
  final _keys = DuoMonitorKeys();

  void _release() {
    final k = _keys.release();
    if (k != null) widget.ffi.inputModel.handleKeyEvent(k);
  }

  @override
  void dispose() {
    _release();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FocusScope(
        autofocus: true,
        child: Focus(
          autofocus: true,
          canRequestFocus: true,
          focusNode: widget.focusNode,
          onFocusChange: (on) {
            if (!on) _release();
          },
          onKeyEvent: (_, e) {
            var result = KeyEventResult.handled;
            for (final k in _keys.events(e,
                mac: duoIsMac(widget.ffi),
                held: HardwareKeyboard.instance.physicalKeysPressed)) {
              result = widget.ffi.inputModel.handleKeyEvent(k);
            }
            return result;
          },
          child: widget.child,
        ),
      );
}

/// What the phone shows meanwhile, in the place of the desktop.
class DuoMonitorPhone extends StatefulWidget {
  final FFI ffi;
  final VoidCallback typed;
  const DuoMonitorPhone({super.key, required this.ffi, required this.typed});

  @override
  State<DuoMonitorPhone> createState() => _DuoMonitorPhoneState();
}

class _DuoMonitorPhoneState extends State<DuoMonitorPhone> {
  late final _link = DuoMonitorLink(widget.ffi, typed: widget.typed);
  final _monitor = DuoMonitor.instance;
  bool _asked = false; // for the remote, though a mouse and keyboard are there
  DateTime _touched = DateTime.now();
  double _up = 0;

  /// With AssistiveTouch a click is also a touch on the phone, wherever its own
  /// pointer is: on the remote's keys, say. While the mouse is in use they get
  /// none, but for the two buttons above the trackpad. The first touch that
  /// isn't a click only ends that.
  bool _byMouse = false;
  bool _hint = true;

  bool get _clicked =>
      DateTime.now().difference(_monitor.lastButton) <
      const Duration(milliseconds: 500);

  /// Touches that have just begun. One that turns out to be a click is taken
  /// back, wherever it went: in the settings it would pick something, or close
  /// them. The mouse's own word comes just before the touch or just after it.
  final _new = <int, DateTime>{};
  static const _together = Duration(milliseconds: 200);

  void _pointer(PointerEvent e) {
    if (e is PointerUpEvent || e is PointerCancelEvent) _new.remove(e.pointer);
    if (e is! PointerDownEvent) return;
    final now = DateTime.now();
    if (now.difference(_monitor.lastButton) < _together) {
      GestureBinding.instance.cancelPointer(e.pointer);
    } else {
      _new[e.pointer] = now;
    }
  }

  void _clickedNow() {
    final now = DateTime.now();
    for (final p in [..._new.keys]) {
      if (now.difference(_new[p]!) < _together) {
        GestureBinding.instance.cancelPointer(p);
      }
    }
  }

  void _touch() {
    _touched = DateTime.now();
    if (!_byMouse) return;
    // The mouse's own word can come just after the touch.
    Timer(const Duration(milliseconds: 150), () {
      if (mounted && _byMouse && !_clicked) setState(() => _byMouse = false);
    });
  }

  @override
  void initState() {
    super.initState();
    _monitor.addListener(_changed);
    _monitor.lastMouse.addListener(_mouseMoved);
    _monitor.clicks.addListener(_clickedNow);
    GestureBinding.instance.pointerRouter.addGlobalRoute(_pointer);
  }

  @override
  void dispose() {
    _monitor.removeListener(_changed);
    _monitor.lastMouse.removeListener(_mouseMoved);
    _monitor.clicks.removeListener(_clickedNow);
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_pointer);
    _link.dispose();
    super.dispose();
  }

  void _changed() {
    if (!mounted) return;
    setState(() {
      if (!_monitor.paired) _asked = false;
      if (!_monitor.mouseWorks) _byMouse = false;
    });
  }

  void _mouseMoved() {
    if (!mounted) return;
    if (!_byMouse) setState(() => _byMouse = true);
    if (!_asked) return;
    if (DateTime.now().difference(_touched) < const Duration(seconds: 3)) {
      return;
    }
    setState(() => _asked = false);
  }

  @override
  Widget build(BuildContext context) {
    if (_monitor.paired && !_asked) {
      // A swipe and not a tap: the mouse can also click on the phone's screen.
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onVerticalDragStart: (_) => _up = 0,
        onVerticalDragUpdate: (d) {
          if (_clicked) _up = 0; // the mouse is dragging something
          _up -= d.delta.dy;
          if (_up < 60 || _asked) return;
          HapticFeedback.selectionClick();
          _touched = DateTime.now();
          setState(() {
            _asked = true;
            _byMouse = false;
          });
        },
        child: ColoredBox(
          color: Colors.black,
          child: SizedBox.expand(
            child:
                Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              const Text('On the monitor.\nSwipe up for the trackpad.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.white38, fontSize: 17)),
              const SizedBox(height: 28),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 420),
                    child: DuoMonitorBar(ffi: widget.ffi)),
              ),
            ]),
          ),
        ),
      );
    }
    final silent = _monitor.mouse && !_monitor.mouseWorks;
    return Listener(
      onPointerDown: (_) => _touch(),
      onPointerMove: (_) => _touched = DateTime.now(),
      child: Stack(children: [
        Positioned.fill(child: DuoRemotePage(link: _link, shut: _byMouse)),
        if (silent && !_monitor.assistive && !duoOnPad && _hint)
          Positioned(
            left: 20,
            right: 20,
            top:
                MediaQueryData.fromView(View.of(context)).viewPadding.top + 120,
            child: _mouseHint(),
          ),
      ]),
    );
  }

  Widget _mouseHint() => Material(
        color: const Color(0xFF2C2C2E),
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 4, 12),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Expanded(
              child: Padding(
                padding: EdgeInsets.only(top: 8),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _MouseHelp(),
                      _MouseButton(),
                      _AssistiveButton(),
                    ]),
              ),
            ),
            IconButton(
                tooltip: 'Close',
                icon: const Icon(Icons.close, color: Colors.white54),
                onPressed: () => setState(() => _hint = false)),
          ]),
        ),
      );
}
