// HiFi, one of the three pictures in duo_picture.dart. It was called HD until
// 2026-12-26, and still is in the code, the settings file and the log; HD on the
// screen is now RustDesk's better picture.
//
// DuoDesk's HD mode: picture and sound of a session through Moonlight, from the
// Sunshine on the computer, and everything else through RustDesk as before.
// The work is in src/duo_hd.rs; here are the button and what it has to say.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/duo/duo_hd_still.dart';
import 'package:flutter_hbb/duo/duo_hifi_helper.dart';
import 'package:flutter_hbb/duo/duo_monitor.dart';
import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_hbb/models/platform_model.dart';

enum DuoHdState { off, starting, pin, on }

typedef DuoHdShown = ({int display, int width, int height});

/// What Sunshine is asked for, and why it isn't the most that this device shows:
/// src/duo_hd/auto.rs.
enum DuoHdWhy { best, slow, lossy }

typedef DuoHdPlan = ({int width, int height, int fps, int kbps, DuoHdWhy why});

/// On a Mac the window draws HD's pictures without RustDesk's help, from a
/// texture of our own: src/duo_vt.rs. It takes the place that RustDesk has for
/// a texture from the graphics memory, which it only fills on Windows.
class _MacTexture {
  static final _all = Expando<_MacTexture>();

  final int id;
  final int address;
  _MacTexture(this.id, this.address);

  static Future<void> ready(FFI ffi, int display) async {
    if (!isMacOS || !bind.mainGetUseTextureRender()) return;
    var texture = _all[ffi];
    if (texture == null) {
      final made =
          await kMacOSPermChannel.invokeListMethod<int>('duoHdTexture');
      if (made == null || made.length != 4) return;
      texture = _all[ffi] = _MacTexture(made[0], made[1]);
      bind.sessionDuoHdTexture(
          sessionId: ffi.sessionId,
          texture: made[1],
          show: made[2],
          hz: made[3]);
    }
    ffi.textureModel.setGpuTextureId(display: display, id: texture.id);
  }

  static void gone(FFI ffi) {
    final texture = _all[ffi];
    if (texture == null) return;
    _all[ffi] = null;
    if (bind.sessionDuoHdTexture(
        sessionId: ffi.sessionId, texture: 0, show: 0, hz: 0)) {
      kMacOSPermChannel.invokeMethod('duoHdTextureGone', texture.address);
    }
  }
}

/// The same on the iPhone (DuoHdTexture.swift), where RustDesk has no textures at
/// all: one for as long as the app runs, which the session's picture gives way to.
class _PhoneTexture {
  static const _channel = MethodChannel('duo/hd');
  static int? _id;

  static Future<void> ready(FFI ffi) async {
    final made = await _channel.invokeListMethod<int>('texture');
    if (made == null || made.length != 4) return;
    _id = made[0];
    bind.sessionDuoHdTexture(
        sessionId: ffi.sessionId, texture: made[1], show: made[2], hz: made[3]);
  }

  static void gone(FFI ffi) {
    if (_id == null) return;
    bind.sessionDuoHdTexture(
        sessionId: ffi.sessionId, texture: 0, show: 0, hz: 0);
    _channel.invokeMethod('clear');
  }
}

/// The desktop's place on the phone, filled by HD's texture while [DuoHd.onScreen]
/// has one and by [child], RustDesk's own picture, otherwise. [size] is that of
/// the computer's screen: HD's picture may have another.
class DuoHdPicture extends StatelessWidget {
  final ValueListenable<int?> texture;
  final Offset at;
  final Size size;
  final Widget child;
  const DuoHdPicture(
      {super.key,
      required this.texture,
      required this.at,
      required this.size,
      required this.child});

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int?>(
      valueListenable: texture,
      builder: (_, id, __) => id == null || size.isEmpty || !at.isFinite
          ? child
          : Stack(children: [
              Positioned(
                  left: at.dx,
                  top: at.dy,
                  width: size.width,
                  height: size.height,
                  child: Texture(textureId: id))
            ]));
}

/// The HD mode of one session.
class DuoHd extends ChangeNotifier {
  static final _all = Expando<DuoHd>();
  static final available = !isWeb && bind.mainDuoHdAvailable();

  static DuoHd of(FFI ffi) => _all[ffi] ??= DuoHd(
        send: (on, shown, address) async {
          if (on) {
            isIOS
                ? await _PhoneTexture.ready(ffi)
                : await _MacTexture.ready(ffi, shown!.display);
            // Switched off meanwhile.
            if (of(ffi).state == DuoHdState.off) return;
          }
          bind.sessionDuoHd(
              sessionId: ffi.sessionId,
              on: on,
              display: shown?.display ?? 0,
              width: shown?.width ?? 0,
              height: shown?.height ?? 0,
              address: address);
        },
        setUpWifi: () => bind.sessionDuoHdWifi(sessionId: ffi.sessionId),
        inView: isMacOS
            ? () => kMacOSPermChannel.invokeMethod<bool>('duoInView')
            : null,
        sayInView: (seen) =>
            bind.sessionDuoHdInView(sessionId: ffi.sessionId, inView: seen),
        askHelper: duoHifiAsk(ffi),
        shown: () => _shownBy(ffi),
        session: ffi.ffiModel,
        monitor: isIOS ? DuoMonitor.instance : null,
        onMonitor: () => DuoMonitor.instance.active,
        sendGame: (on) {
          on ? _games.add(ffi.sessionId) : _games.remove(ffi.sessionId);
          bind.sessionDuoHdGame(sessionId: ffi.sessionId, on: on);
        },
        capture: ffi.inputModel.setRelativeMouseMode,
        sizeBack: () => sizeAgain(
            ffi.ffiModel.pi,
            (i, width, height) => bind.sessionSetSize(
                sessionId: ffi.sessionId,
                display: i,
                width: width,
                height: height),
            () => sessionRefreshVideo(ffi.sessionId, ffi.ffiModel.pi)),
      );

  /// RustDesk only draws pictures of the size it was told. HiFi told it that of
  /// its own, and src/duo_hd.rs can't always know what the screen has by now, so
  /// tell it again, as model.dart does.
  @visibleForTesting
  static Future<void> sizeAgain(
      PeerInfo pi,
      Future<void> Function(int display, int width, int height) tell,
      dynamic Function() refresh) async {
    for (final (i, d) in [...pi.displays].indexed) {
      if (pi.currentDisplay != kAllDisplayValue && pi.currentDisplay != i) {
        continue;
      }
      if (d.width <= 0 || d.height <= 0) continue;
      await tell(i, d.width, d.height);
    }
    // A picture that came before this was refused, and a still screen sends no
    // other by itself.
    await refresh();
  }

  /// Game mode is still being tried out, in a copy of the app of its own.
  static final gameAvailable = available && bind.mainDuoGameAvailable();
  static final _games = <SessionID>{};

  /// Moonlight takes a mouse that only says how far it moved, whatever the
  /// RustDesk on the computer can do.
  static bool gameOn(SessionID session) => _games.contains(session);

  /// From the session's event stream.
  static void event(FFI? ffi, Map<String, dynamic> evt) {
    if (ffi != null) of(ffi)._event(evt['state'] ?? '', evt['text'] ?? '');
  }

  /// The phone's texture, while HD's pictures are on the screen.
  final onScreen = ValueNotifier<int?>(null);

  int _told = 0;
  DuoHdStills? _stills;

  /// HD's first picture is in the texture, or RustDesk has one again.
  static void texture(FFI ffi, bool own) {
    final hd = of(ffi), told = ++hd._told;
    hd._stills?.stop();
    if (own) {
      hd.onScreen.value = _PhoneTexture._id;
      hd._stills = DuoHdStills(
          take: () async {
            final d = _shownBy(ffi);
            return d == null ? null : duoHdStill(d.width, d.height);
          },
          give: ffi.imageModel.update)
        ..start();
      return;
    }
    // RustDesk's is still being made; until then HD's last one stays.
    late final VoidCallback seen;
    Timer? late;
    seen = () {
      late?.cancel();
      ffi.imageModel.removeListener(seen);
      // Unless HD has begun again.
      if (told == hd._told) hd.onScreen.value = null;
    };
    ffi.imageModel.addListener(seen);
    late = Timer(const Duration(seconds: 1), seen);
  }

  static DuoHdShown? _shownBy(FFI ffi) {
    final pi = ffi.ffiModel.pi;
    final d = pi.tryGetDisplayIfNotAllDisplay();
    return d == null
        ? null
        : (display: pi.currentDisplay, width: d.width, height: d.height);
  }

  final void Function(bool on, DuoHdShown? shown, String address) send;

  /// The display in the window; null while it shows them all.
  final DuoHdShown? Function() shown;
  final Listenable session;

  /// Our helper on the computer, which can pair us without a PIN card and knows
  /// Sunshine's address.
  final DuoHifiAsk? askHelper;

  /// Whether the window can be seen; null where nobody needs to know.
  final Future<bool?> Function()? inView;
  final void Function(bool seen) sayInView;

  /// The session's tab is the one in front.
  bool Function() inFrontTab = () => true;
  Timer? _looking;

  /// The session's page is about to go, maybe to another window.
  static void leave(FFI ffi) {
    if (!available) return;
    of(ffi).stopLooking();
    if (isIOS) {
      // The next session has the same FFI.
      of(ffi)._forget();
      _PhoneTexture.gone(ffi);
      return;
    }
    _MacTexture.gone(ffi);
  }

  void stopLooking() {
    _looking?.cancel();
    inFrontTab = () => true;
  }

  /// AirDrop is only paused for a picture that somebody can see (the owner).
  void _look() {
    _looking?.cancel();
    _looking = null;
    final ask = inView;
    if (ask == null || state != DuoHdState.on) return;
    bool? said;
    _looking = Timer.periodic(const Duration(milliseconds: 500), (t) async {
      if (state != DuoHdState.on) return t.cancel();
      final seen = inFrontTab() && (await ask() ?? true);
      if (seen != said && t.isActive) sayInView(said = seen);
    });
  }

  /// Has macOS ask for the password.
  final void Function() setUpWifi;

  DuoHd(
      {required this.send,
      required this.shown,
      required this.session,
      required this.setUpWifi,
      this.askHelper,
      this.inView,
      required this.sayInView,
      this.monitor,
      this.onMonitor,
      this.sendGame,
      this.capture,
      this.sizeBack}) {
    session.addListener(_sessionChanged);
    monitor?.addListener(_monitorChanged);
  }

  // ------------------------------------------------------------- on the phone

  /// Whether the desktop is on a monitor that the phone is plugged into, which
  /// draws RustDesk's pictures only (duo_monitor.dart).
  final Listenable? monitor;
  final bool Function()? onMonitor;

  static const _notOnMonitor =
      "HiFi is only for the phone's own screen for now, not for a monitor.";

  void _monitorChanged() {
    if (state == DuoHdState.off || onMonitor?.call() != true) return;
    stop();
    problem = _notOnMonitor;
    notifyListeners();
  }

  /// HD was on when the app left the screen.
  bool _away = false;
  Timer? _backSoon;

  /// iOS takes the video chip away from an app that isn't on the screen, and
  /// soon the network too: so HD ends then, and starts again afterwards. Not
  /// while a PIN is being typed, maybe with another app on this phone.
  void appChanged(AppLifecycleState s) {
    switch (s) {
      case AppLifecycleState.hidden:
      case AppLifecycleState.paused:
        _backSoon?.cancel();
        if (state != DuoHdState.on && state != DuoHdState.starting) return;
        stop();
        notice = ''; // nobody has switched it off
        _away = true;
      case AppLifecycleState.resumed:
        if (!_away) return;
        // The session needs a moment too.
        _backSoon?.cancel();
        _backSoon = Timer(const Duration(milliseconds: 700), () {
          if (state == DuoHdState.off && shown() != null) _goOn();
        });
      default:
    }
  }

  /// Another picture was picked before HD was back.
  void stayOff() {
    _backSoon?.cancel();
    _away = false;
  }

  @visibleForTesting
  void forgetForTest() => _forget();

  void _forget() {
    _backSoon?.cancel();
    _stills?.stop();
    _told++;
    _changed?.cancel();
    _noticed?.cancel();
    _settled?.cancel();
    _stepped?.cancel();
    _ours?.cancel();
    _loud();
    _away = _starts = _oursNext = game = false;
    _asked = null;
    _question++;
    _helping = false;
    state = DuoHdState.off;
    problem = notice = '';
    tried = null;
    wifiAsk = wifiTip = wifiLeaves = _tipSaid = poor = false;
    onScreen.value = null;
  }

  /// The iPhone's Wi-Fi keeps leaving the network, as it does for AirDrop, and an
  /// app can't stop that.
  bool wifiLeaves = false;

  /// What to do about it is on the screen: by itself once in a session, then
  /// only from the small icon (the owner, 2026-12-27; each stream brought it up).
  bool wifiTip = false;
  bool _tipSaid = false;

  bool get warnsOfWifi => wifiLeaves && state != DuoHdState.off;

  void showTip() {
    wifiTip = true;
    notifyListeners();
  }

  void forgetTip() {
    wifiTip = false;
    notifyListeners();
  }

  DuoHdState state = DuoHdState.off;

  /// Mouse, keys and controllers through Moonlight as well: src/duo_input.rs.
  final void Function(bool on)? sendGame;

  /// Gives the mouse to the game, or back. Cmd+G (Ctrl+Alt elsewhere) gives it
  /// back too, which is RustDesk's own way.
  final void Function(bool on)? capture;
  bool game = false;

  /// HD has ended, and the window shows RustDesk's pictures again.
  final VoidCallback? sizeBack;

  /// Game mode is on, and there is a picture to play in.
  bool get playing => game && state == DuoHdState.on;

  /// Starts HD too if it's off; HD stays on afterwards.
  void toggleGame() {
    if (game) {
      _endGame();
      if (state == DuoHdState.on) _notice('Game mode is off. HiFi stays on');
    } else {
      game = true;
      if (state == DuoHdState.on) {
        _beginGame();
      } else if (state == DuoHdState.off) {
        start();
        if (state == DuoHdState.off) game = false;
      }
    }
    notifyListeners();
  }

  void _beginGame() {
    sendGame?.call(true);
    capture?.call(true);
  }

  void _endGame() {
    if (!game) return;
    game = false;
    capture?.call(false);
    sendGame?.call(false);
  }

  /// To be typed on the computer.
  String pin = '';

  /// The port of Sunshine's own page there.
  String pinPort = '47990';

  /// The helper is handing the PIN to Sunshine, so nobody has to see it.
  bool get pairing => _helping && state == DuoHdState.pin;
  bool _helping = false;

  /// Told apart from questions of an earlier start.
  int _question = 0;
  bool _askedWhere = false;

  Future<void> _pair(String name) async {
    final ask = askHelper;
    if (ask == null || name.isEmpty) return;
    final question = ++_question;
    _helping = true;
    final a = await ask({'cmd': 'hifi-pin', 'pin': pin, 'name': name});
    if (question != _question || state != DuoHdState.pin) return;
    // Done: src/duo_hd.rs goes on by itself. If not, the card comes up.
    if (a?['ok'] == true) return;
    _helping = false;
    notifyListeners();
  }

  /// Nothing found at [places]: the helper knows better.
  Future<void> _find(String places) async {
    final question = ++_question;
    _askedWhere = true;
    state = DuoHdState.starting;
    final a = await askHelper!({'cmd': 'hifi'});
    if (question != _question || state != DuoHdState.starting) return;
    final at = (a?['at'] as List?)?.join(',') ?? '';
    if (a?['ok'] == true && at.isNotEmpty) {
      _asked = shown();
      if (_asked != null) return send(true, _asked, at);
    }
    state = DuoHdState.off;
    if (a?['why'] == 'off') {
      problem = "Sunshine isn't running on that computer. Start it there, "
          'then try again.';
    } else {
      tried = places;
    }
    _endGame();
    notifyListeners();
  }

  /// The connection is too poor for this picture.
  bool poor = false;

  /// While HD is on.
  DuoHdPlan? get plan => state == DuoHdState.on ? _plan : null;
  DuoHdPlan? _plan;

  void _setPlan(String text) {
    final p = text.split(' ');
    if (p.length < 5) return;
    final n = [for (final s in p.take(4)) int.tryParse(s) ?? 0];
    final was = _plan;
    final now = _plan = (
      width: n[0],
      height: n[1],
      fps: n[2],
      kbps: n[3],
      why: switch (p[4]) {
        'slow' => DuoHdWhy.slow,
        'lossy' => DuoHdWhy.lossy,
        _ => DuoHdWhy.best,
      }
    );
    // Only for a step of Automatic's, not for a stream that was asked for.
    if (was == null || was == now) return;
    if (now.width * now.fps * now.kbps > was.width * was.fps * was.kbps) {
      _notice('HiFi is back at a better picture');
    } else if (now.why == DuoHdWhy.slow) {
      _notice(now.width < was.width
          ? 'HiFi is less sharp now, so that this device keeps up'
          : 'HiFi shows ${now.fps} pictures a second now, so that this device '
              'keeps up');
    } else {
      _notice('HiFi uses less data now: the network was losing pictures');
    }
  }

  /// Its settings have changed. Not while it waits for a PIN: they count then too.
  void again() {
    if (state == DuoHdState.on || state == DuoHdState.starting) start();
  }

  /// Why it didn't work, until it is tried again.
  String problem = '';

  /// On a Mac: offers to pause AirDrop, which makes the picture stand still.
  bool wifiAsk = false;

  void answerWifi(bool yes) {
    wifiAsk = false;
    if (yes) setUpWifi();
    notifyListeners();
  }

  /// Sunshine wasn't found: these places were tried.
  String? tried;

  /// For a moment after a switch, which is too smooth to see by itself.
  String notice = '';
  Timer? _noticed;

  void _notice(String text) {
    notice = text;
    _noticed?.cancel();
    _noticed = Timer(const Duration(seconds: 3), () {
      notice = '';
      notifyListeners();
    });
  }

  DuoHdShown? _asked;
  bool _starts = false;
  Timer? _changed;

  /// Sunshine can be set to change the screen when a picture begins, and to
  /// change it back when it ends. A picture asked for anew because of that
  /// would do it all over again, so for so long after a start the size may
  /// change: Sunshine fits the screen into the picture.
  static const _settling = Duration(seconds: 10);
  Timer? _settled;

  /// The same after a step of Automatic, but only for the size it asked for: any
  /// other comes from the person, like folding the phone.
  Timer? _stepped;

  /// This device has just asked the computer for another size (fold, rotation),
  /// so a change is its own, also right after a start: the picture would keep the
  /// old shape, with black beside it, for good.
  Timer? _ours;
  bool _oursNext = false;

  /// Whether that size is there. Meanwhile a Mac has others for a second or so,
  /// not worth a start of their own.
  bool Function()? _arrived;

  static void askedFor(FFI ffi, [bool Function()? arrived]) =>
      _all[ffi]?.sizeAsked(arrived);

  void sizeAsked([bool Function()? arrived]) {
    _ours?.cancel();
    _triedAgain = false;
    _arrived = arrived;
    if (state == DuoHdState.off) return;
    // It may take long to start, for a PIN say; it counts from then on.
    _oursNext = state != DuoHdState.on;
    _ours = Timer(_settling, () {});
  }

  /// Sunshine has changed the screen, so there is nothing to ask for.
  bool _fromSunshine(DuoHdShown? now) {
    if (now == null || now.display != _asked?.display) return false;
    if (_ours?.isActive == true) return false;
    if (_settled?.isActive == true) return true;
    final p = _plan;
    return _stepped?.isActive == true &&
        p != null &&
        p.width == now.width &&
        p.height == now.height;
  }

  void toggle() => state == DuoHdState.off ? start() : stop();

  /// It only goes on, in another size or after a moment out of the app: nothing
  /// to tell, unless it takes long (the owner, 2026-12-27).
  bool quiet = false;
  Timer? _long;
  static const _tooLong = Duration(seconds: 4);

  void _goOn() {
    start();
    if (state != DuoHdState.starting) return;
    quiet = true;
    _long = Timer(_tooLong, () {
      quiet = false;
      notifyListeners();
    });
    notifyListeners();
  }

  void _loud() {
    _long?.cancel();
    quiet = false;
  }

  /// A fold can also cut the stream off. Once, that is no reason to say so.
  bool _triedAgain = false;

  bool _cutOffByFold() {
    if (_ours?.isActive != true || _triedAgain || shown() == null) return false;
    _triedAgain = true;
    _changed?.cancel();
    _goOn();
    return true;
  }

  void start([String address = '']) {
    _loud();
    stayOff(); // it isn't needed twice
    _plan = null;
    problem = '';
    tried = null;
    if (state == DuoHdState.off) _starts = true;
    _stepped?.cancel();
    _asked = shown();
    _question++;
    _helping = false;
    // An address that was typed is the one that counts.
    _askedWhere = address.isNotEmpty;
    if (onMonitor?.call() == true) {
      problem = _notOnMonitor;
    } else if (_asked == null) {
      problem = 'HiFi shows one display at a time. Choose one first.';
    } else {
      state = DuoHdState.starting;
      send(true, _asked, address);
    }
    notifyListeners();
  }

  void stop() {
    _changed?.cancel();
    stayOff();
    wifiTip = false;
    _settled?.cancel();
    _stepped?.cancel();
    _ours?.cancel();
    _oursNext = false;
    _loud();
    _looking?.cancel();
    _asked = null;
    _question++;
    _helping = false;
    send(false, null, '');
    if (state == DuoHdState.on) _notice("HiFi is off: RustDesk's picture");
    _endGame();
    state = DuoHdState.off;
    notifyListeners();
  }

  void forgetProblem() {
    problem = '';
    tried = null;
    notifyListeners();
  }

  /// Another display, or another size: the picture has to be asked for anew.
  void _sessionChanged() {
    if (state != DuoHdState.on || shown() == _asked) return;
    final now = shown();
    if (_fromSunshine(now)) {
      _asked = now;
      return;
    }
    _changed?.cancel();
    final wait = _ours?.isActive == true && _arrived?.call() == false;
    _changed = Timer(Duration(milliseconds: wait ? 2500 : 500), () {
      final now = shown();
      if (state != DuoHdState.on || now == _asked) return;
      // The step's plan may have come after the screen's new size.
      _fromSunshine(now) ? _asked = now : _goOn();
    });
  }

  void _event(String name, String text) {
    switch (name) {
      case 'starting':
        state = DuoHdState.starting;
        break;
      case 'pin':
        state = DuoHdState.pin;
        final parts = text.split(' ');
        pin = parts.first;
        if (parts.length > 1) pinPort = parts[1];
        _pair(parts.length > 2 ? parts[2] : '');
        break;
      case 'on':
        // Automatic has taken a step: that is told by itself.
        final goesOn = state == DuoHdState.on;
        // Not when only the size changed.
        final begins = _starts;
        _starts = false;
        state = DuoHdState.on;
        if (game && begins) _beginGame();
        if (goesOn) {
          _settled?.cancel();
          _stepped?.cancel();
          _stepped = Timer(_settling, () {});
        } else {
          _settled?.cancel();
          _settled = Timer(_settling, () {});
        }
        if (!goesOn && !quiet) _notice('HiFi is on: picture through Moonlight');
        _loud();
        _look();
        poor = false;
        if (_oursNext) sizeAsked(_arrived);
        // The size may have changed before the first picture.
        _sessionChanged();
        break;
      case 'wifi':
        wifiAsk = text == 'ask';
        if (text == 'phone') {
          wifiLeaves = true;
          if (!_tipSaid) wifiTip = _tipSaid = true;
        }
        if (text == 'stays') wifiLeaves = wifiTip = false;
        if (text == 'done') _notice('AirDrop is paused while you look at HiFi');
        if (text == 'failed') _notice('AirDrop stays on');
        break;
      case 'plan':
        _setPlan(text);
        break;
      case 'poor':
        poor = text.isNotEmpty;
        break;
      case 'off':
        // Not switched off here, which has set the state already.
        if (state == DuoHdState.starting) {
          problem = 'It ended before the first picture.';
        }
        state = DuoHdState.off;
        sizeBack?.call();
        break;
      case 'failed':
        sizeBack?.call();
        if (_cutOffByFold()) return;
        state = DuoHdState.off;
        problem = text;
        break;
      case 'no_host':
        if (askHelper != null && !_askedWhere) {
          _find(text);
        } else {
          state = DuoHdState.off;
          sizeBack?.call();
          tried = text;
        }
        break;
    }
    if (state == DuoHdState.off) _endGame();
    notifyListeners();
  }

  @visibleForTesting
  void eventForTest(String name, [String text = '']) => _event(name, text);
}

/// Builds the toolbar's own kind of button.
typedef DuoHdButtonBuilder = Widget Function(
    Widget icon, String tooltip, bool on, VoidCallback onPressed);

/// Blue: the picture comes through Moonlight.
class DuoHdButton extends StatefulWidget {
  final DuoHd hd;
  final DuoHdButtonBuilder button;
  const DuoHdButton({super.key, required this.hd, required this.button});

  @override
  State<DuoHdButton> createState() => _DuoHdButtonState();
}

class _DuoHdButtonState extends State<DuoHdButton> {
  DuoHd get hd => widget.hd;

  /// The toolbar's buttons.
  static const _size = 32.0;

  static const _tips = {
    DuoHdState.off: 'HiFi: a smoother, sharper picture through Sunshine',
    DuoHdState.starting: 'HiFi is starting. Click to stop',
    DuoHdState.pin: 'Waiting for the PIN. Click to stop',
    DuoHdState.on: "HiFi is on. Click for RustDesk's own picture",
  };

  /// What the person is told: a PIN that the helper types is nothing to wait for.
  DuoHdState get _state => hd.pairing ? DuoHdState.starting : hd.state;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: hd,
      builder: (context, _) => widget.button(
          _state == DuoHdState.starting
              ? const SizedBox.square(
                  dimension: _size,
                  child: Padding(
                      padding: EdgeInsets.all(8),
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: Colors.white)))
              : SizedBox.square(
                  dimension: _size,
                  child: Stack(alignment: Alignment.center, children: [
                    const Text('HiFi',
                        style: TextStyle(
                            color: Colors.white,
                            fontSize: 12,
                            fontWeight: FontWeight.w700)),
                    if (hd.state == DuoHdState.on)
                      Positioned(
                          top: 3,
                          right: 3,
                          child: Container(
                              key: const ValueKey('hd-on'),
                              width: 8,
                              height: 8,
                              decoration: BoxDecoration(
                                  color: hd.poor
                                      ? Colors.orangeAccent
                                      : Colors.greenAccent,
                                  shape: BoxShape.circle))),
                  ])),
          hd.state == DuoHdState.on && hd.poor
              ? 'The network is too slow for this picture. Click to leave HiFi'
              : _tips[_state]!,
          hd.state != DuoHdState.off,
          hd.toggle));
}

/// Two buttons: Game mode, and while it is on one that gives the mouse to the
/// game again after it was freed.
class DuoGameButtons extends StatelessWidget {
  final DuoHd hd;
  final DuoHdButtonBuilder button;
  const DuoGameButtons({super.key, required this.hd, required this.button});

  static Widget _icon(IconData icon) => SizedBox.square(
      dimension: _DuoHdButtonState._size,
      child: Icon(icon, color: Colors.white, size: 20));

  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: hd,
      builder: (context, _) => Row(mainAxisSize: MainAxisSize.min, children: [
            button(
                _icon(Icons.sports_esports),
                hd.game
                    ? 'Game mode is on. Click to leave it'
                    : 'Game mode: mouse, keys and controllers through '
                        'Moonlight too',
                hd.game,
                hd.toggleGame),
            if (hd.playing)
              button(
                  _icon(Icons.mouse),
                  'Give the mouse to the game. '
                  '${isMacOS ? 'Cmd+G' : 'Ctrl+Alt'} frees it again',
                  false,
                  () => hd.capture?.call(true)),
          ]));
}

/// What HD has to say, on top of the session. Not a dialog: the PIN is typed on
/// the computer underneath.
class DuoHdCard extends StatelessWidget {
  final DuoHd hd;

  /// Says that HD is starting, where no button shows it: the phone's switch is
  /// in the settings, which are closed by then.
  final bool sayStarting;
  const DuoHdCard({super.key, required this.hd, this.sayStarting = false});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: hd,
      builder: (context, _) {
        final Widget card;
        if (hd.state == DuoHdState.pin && !hd.pairing) {
          card = _PinCard(hd);
        } else if (hd.tried != null) {
          card = _AddressCard(hd, key: ValueKey(hd.tried));
        } else if (hd.problem.isNotEmpty) {
          card = _Card(
              title: 'HiFi did not work',
              text: hd.problem,
              actions: [('Close', hd.forgetProblem), ('Try again', hd.start)]);
        } else if (hd.wifiAsk && hd.state == DuoHdState.on) {
          card = _Card(
              title: 'Smoother HiFi on Wi-Fi',
              text: "This Mac's Wi-Fi leaves your network several times a "
                  'second to look for AirDrop devices, and the picture stands '
                  'still each time. DuoDesk can pause that while you look at HiFi. '
                  'AirDrop, and maybe AirPlay and Sidecar, are off meanwhile. '
                  'macOS asks for your password once.',
              actions: [
                ('Not now', () => hd.answerWifi(false)),
                ('Set up', () => hd.answerWifi(true))
              ]);
        } else if (hd.wifiTip && hd.state == DuoHdState.on) {
          card = _Card(
              title: 'Smoother HiFi on Wi-Fi',
              text: "This iPhone's Wi-Fi leaves your network about twice a "
                  'second, which usually comes from AirDrop, and the picture '
                  'stands still each time. An app can\'t turn that off, but you '
                  'can: Settings > General > AirDrop > Receiving Off. The orange '
                  'icon beside the buttons shows this again.',
              actions: [('OK', hd.forgetTip)]);
        } else if (sayStarting &&
            !hd.quiet &&
            (hd.pairing || hd.state == DuoHdState.starting)) {
          return const _Notice('HiFi is starting…');
        } else if (hd.notice.isNotEmpty) {
          return _Notice(hd.notice);
        } else {
          return const SizedBox.shrink();
        }
        if (isIOS) {
          // Clear of the camera and the rail.
          return SafeArea(
              minimum: const EdgeInsets.all(16),
              child: Align(alignment: const Alignment(0, -.7), child: card));
        }
        return Align(
            alignment: Alignment.topRight,
            child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 56, 16, 16),
                child: card));
      });
}

/// [child], the topmost buttons in the rail, with a small warning on their corner
/// while the iPhone's Wi-Fi keeps leaving the network. A tap says what to do.
class DuoWifiWarning extends StatelessWidget {
  final DuoHd hd;
  final Widget child;
  const DuoWifiWarning({super.key, required this.hd, required this.child});

  @override
  Widget build(BuildContext context) => Stack(children: [
        child,
        Positioned(
            left: 0,
            top: 0,
            child: ListenableBuilder(
                listenable: hd,
                builder: (_, __) => !hd.warnsOfWifi
                    ? const SizedBox.shrink()
                    : Semantics(
                        button: true,
                        label: 'HiFi: Wi-Fi keeps pausing',
                        child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: hd.showTip,
                            child: Container(
                                // More to hit than to see, but not the middle
                                // of the button.
                                width: 22,
                                height: 22,
                                alignment: Alignment.topLeft,
                                child: Container(
                                    width: 18,
                                    height: 18,
                                    decoration: const BoxDecoration(
                                        color: Colors.orange,
                                        shape: BoxShape.circle),
                                    child: const Icon(Icons.priority_high,
                                        size: 13, color: Colors.black)))))))
      ]);
}

/// Below the toolbar, clear of the quality monitor.
class _Notice extends StatelessWidget {
  final String text;
  const _Notice(this.text);

  @override
  Widget build(BuildContext context) => IgnorePointer(
      child: Align(
          alignment: Alignment.topCenter,
          child: Container(
              margin: const EdgeInsets.only(top: 84),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              decoration: BoxDecoration(
                  color: Colors.black87,
                  borderRadius: BorderRadius.circular(8)),
              child: Text(text,
                  style: const TextStyle(
                      color: Colors.white,
                      fontSize: 14,
                      decoration: TextDecoration.none)))));
}

class _Card extends StatelessWidget {
  final String title, text;
  final Widget? child;
  final List<(String, VoidCallback)> actions;
  const _Card(
      {required this.title,
      required this.text,
      this.child,
      required this.actions});

  @override
  Widget build(BuildContext context) => MouseRegion(
      cursor: SystemMouseCursors.basic,
      child: Material(
          elevation: 8,
          borderRadius: BorderRadius.circular(12),
          color: Theme.of(context).colorScheme.background,
          child: Container(
              width: 320,
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
              child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title,
                        style: const TextStyle(
                            fontSize: 15, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 6),
                    Text(text, style: const TextStyle(fontSize: 13)),
                    if (child != null) child!,
                    const SizedBox(height: 6),
                    Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                      for (final (label, onPressed) in actions)
                        TextButton(onPressed: onPressed, child: Text(label))
                    ]),
                  ]))));
}

class _PinCard extends StatelessWidget {
  final DuoHd hd;
  const _PinCard(this.hd);

  @override
  Widget build(BuildContext context) => _Card(
      title: 'Pair with Sunshine, once',
      text: 'On the computer that you see here, open a browser, go to '
          'https://localhost:${hd.pinPort}/pin and type this PIN. '
          'Any name will do.',
      child: Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Center(
              child: Text(hd.pin,
                  style: const TextStyle(
                      fontSize: 34,
                      letterSpacing: 8,
                      fontWeight: FontWeight.w600)))),
      actions: [('Cancel', hd.stop)]);
}

class _AddressCard extends StatefulWidget {
  final DuoHd hd;
  const _AddressCard(this.hd, {super.key});

  @override
  State<_AddressCard> createState() => _AddressCardState();
}

class _AddressCardState extends State<_AddressCard> {
  final _address = TextEditingController();

  @override
  void dispose() {
    _address.dispose();
    super.dispose();
  }

  void _go() {
    final a = _address.text.trim();
    if (a.isNotEmpty) widget.hd.start(a);
  }

  @override
  Widget build(BuildContext context) {
    final tried = widget.hd.tried ?? '';
    return _Card(
        title: 'Sunshine was not found',
        text: 'HiFi needs Sunshine, a free app. It has to run on the computer '
            'that you see here, in the same network as you. Normal and HD work '
            'without it. '
            '${tried.isEmpty ? '' : 'Tried: $tried. '}'
            'If it does, type the computer\'s address:',
        child: TextField(
            controller: _address,
            autofocus: true,
            onSubmitted: (_) => _go(),
            decoration: const InputDecoration(hintText: '192.168.0.20')),
        actions: [('Close', widget.hd.forgetProblem), ('Connect', _go)]);
  }
}
