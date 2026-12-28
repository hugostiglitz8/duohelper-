// RustDesk Duo: fit the remote screen to the phone.
//
// Two things, both on by default on iOS:
//
// 1. Edge to edge: the remote desktop uses the whole phone screen, including
//    the strip under the status bar that stock RustDesk leaves empty.
// 2. Auto-fit: when the phone is folded/unfolded or rotated, ask the host for
//    a screen the same shape as the phone, using RustDesk's normal
//    "change resolution" message (so it works through the relay too).
//      - Mac hosts: we ask for a size in points (HiDPI); how many is the
//        user's choice, see duo_display_size.dart.
//        The DuoDisplay helper on the Mac sees the request in RustDesk's log
//        and makes a virtual display of exactly that size.
//      - Windows/Linux with DuoHelper: we ask the helper (duo_apps.dart),
//        which gives us a phone-sized screen of our own and puts the
//        computer's monitors back when we leave.
//      - Windows/Linux without it: only when the remote screen is a RustDesk
//        virtual display. Real monitors are left alone (the gaming PC's
//        monitor shouldn't flip resolution when the phone rotates).
//
// Turned, the phone waits a moment before it asks (_turnTakes): turned back by
// then, it was by accident and the computer never hears of it. On iOS 26 and
// later the app itself doesn't turn either until then: DuoTurn.swift, which then
// says "turning", so that nothing waits twice.
//
// While the size is changing, DuoResizeCover blurs and dims the desktop so
// you don't see it jump (like Yosei).
//
// Turn auto-fit off/on from the session menu ("Auto-fit screen to phone").

import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/duo/duo_hd.dart';
import 'package:flutter_hbb/duo/duo_desktop.dart';
import 'package:flutter_hbb/duo/duo_display_size.dart';
import 'package:flutter_hbb/duo/duo_actions.dart' show duoIsMac;
import 'package:flutter_hbb/duo/duo_apps.dart';
import 'package:flutter_hbb/duo/duo_frame.dart';
import 'package:flutter_hbb/duo/duo_island.dart';
import 'package:flutter_hbb/duo/duo_laptop.dart';
import 'package:flutter_hbb/duo/duo_lights.dart' show DuoMove;
import 'package:flutter_hbb/duo/duo_monitor.dart';
import 'package:flutter_hbb/duo/duo_pad.dart';
import 'package:flutter_hbb/duo/duo_picture.dart';
import 'package:flutter_hbb/duo/duo_rail.dart';
import 'package:flutter_hbb/duo/duo_rail_hide.dart';
import 'package:flutter_hbb/duo/duo_status.dart';
import 'package:flutter_hbb/duo/duo_stretch.dart';
import 'package:flutter_hbb/duo/duo_windows.dart';
import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_hbb/models/platform_model.dart';

const kDuoOptionAutoFit = 'duo-auto-fit';
const kDuoOptionEdgeToEdge = 'duo-edge-to-edge';

bool? _edgeToEdgeCache;

/// True when the remote view should ignore the iPhone's safe-area insets.
bool get duoEdgeToEdge {
  if (!isIOS) return false;
  return _edgeToEdgeCache ??=
      bind.mainGetLocalOption(key: kDuoOptionEdgeToEdge) != 'N';
}

/// Tests don't run on iOS.
@visibleForTesting
bool duoAutoFitForTest = false;

bool get duoAutoFitEnabled =>
    duoAutoFitForTest ||
    isIOS && bind.mainGetLocalOption(key: kDuoOptionAutoFit) != 'N';

Future<void> setDuoAutoFit(bool on) async {
  await bind.mainSetLocalOption(key: kDuoOptionAutoFit, value: on ? 'Y' : 'N');
  final helper = DuoAppsLink.instance;
  // The computer's own screen is no bigger one for a window.
  if (!on) DuoStretch.instance.base = null;
  if (on) {
    DuoScreenFit.current?.refit();
  } else if (helper.supports('fit')) {
    helper.unfit();
  }
}

/// The room for the desktop on the phone has changed (view, laptop mode).
void duoRefitDesktop() {
  WidgetsBinding.instance.addPostFrameCallback((_) {
    final fit = DuoScreenFit.current; // none in the UI preview
    fit?.ffi.canvasModel.updateViewStyle();
    fit?.refit();
  });
  WidgetsBinding.instance.scheduleFrame();
}

/// SafeArea, unless edge to edge is on.
class DuoSafeArea extends StatelessWidget {
  final Widget child;
  const DuoSafeArea({super.key, required this.child});

  @override
  Widget build(BuildContext context) =>
      duoEdgeToEdge ? child : SafeArea(child: child);
}

/// True while we wait for the remote screen to take its new size.
final duoResizing = ValueNotifier<bool>(false);

/// Just connected: the cover is there at once, before the first picture.
bool _atOnce = false;

/// Blurs and dims [child] (the desktop, not the rail) while [duoResizing].
class DuoResizeCover extends StatelessWidget {
  final Widget child;
  const DuoResizeCover({super.key, required this.child});

  @override
  Widget build(BuildContext context) => Stack(children: [
        Positioned.fill(child: child),
        Positioned.fill(
          child: ValueListenableBuilder<bool>(
            valueListenable: duoResizing,
            builder: (_, on, __) => TweenAnimationBuilder<double>(
              tween: Tween(end: on ? 1.0 : 0.0),
              // Cover quickly, clear gently.
              duration: Duration(milliseconds: on ? (_atOnce ? 0 : 120) : 300),
              builder: (_, t, __) => t == 0
                  ? const SizedBox.shrink()
                  : AbsorbPointer(
                      absorbing: on,
                      child: ClipRect(
                        child: Stack(fit: StackFit.expand, children: [
                          // Nothing of what the computer does meanwhile shows: a
                          // gray sheet, and the blur over that (the owner).
                          Opacity(opacity: t, child: const _ResizeSheet()),
                          BackdropFilter(
                            filter: ui.ImageFilter.blur(
                                sigmaX: 14 * t,
                                sigmaY: 14 * t,
                                tileMode: TileMode.clamp),
                            child: const SizedBox.expand(),
                          ),
                        ]),
                      ),
                    ),
            ),
          ),
        ),
      ]);
}

class _ResizeSheet extends StatelessWidget {
  const _ResizeSheet();

  @override
  Widget build(BuildContext context) => ColoredBox(
        color: const Color(0xFF1D1E22),
        child: Padding(
          padding: const EdgeInsets.all(34),
          child: DecoratedBox(
              decoration: BoxDecoration(
                  color: const Color(0xFF53565E),
                  borderRadius: BorderRadius.circular(30))),
        ),
      );
}

const _turnChannel = MethodChannel('duo/turn');

/// Keep the app as it is turned until a turn of the phone counts (iOS only).
void duoHoldTurns(bool on) =>
    _turnChannel.invokeMethod('hold', on).catchError((_) {});

class DuoScreenFit with WidgetsBindingObserver {
  static DuoScreenFit? current;

  final FFI ffi;
  Timer? _timer;
  String? _lastKey;

  /// How long the phone has to stay turned before the computer's screen turns
  /// too. Moving about, it can turn for a moment, and each new size takes the
  /// computer seconds, there and back (the owner, 2026-12-28). Meanwhile the picture
  /// is there as it was, with bars, and works. Not for folding.
  static const _turnTakes = Duration(milliseconds: 1500);
  Timer? _turned; // runs while we wait for that
  Timer? _meant; // runs after iOS's side has waited already
  Size? _shape; // the phone's when we last looked what to ask for

  // Resize cover: the size we left, the size we asked for, and when to clear.
  Size? _phoneSize;
  Resolution? _from;
  Resolution? _target;
  Timer? _clear;
  Timer? _giveUp;
  bool _sizeArrived = false;

  // On a monitor: what we asked for, and that the computer has had it. Another
  // size after that is somebody's choice, made there.
  Resolution? _asked;
  int _askedDisplay = 0;
  bool _had = false;
  Timer? _other; // another size: does it stay?

  StreamSubscription? _anew;

  DuoScreenFit(this.ffi);

  void start() {
    current = this;
    duoRailHide.reset();
    DuoPictureQuality.start(ffi);
    WidgetsBinding.instance.addObserver(this);
    ffi.ffiModel.addListener(_onModelChanged);
    ffi.imageModel.addListener(_onFrame);
    _anew = ffi.ffiModel.waitForFirstImage.listen((waits) {
      if (waits) _coverAgain();
    });
    DuoAppsLink.instance.onFit = _onHelperFit;
    DuoFrame.instance.addListener(_onWindow);
    DuoWindows.instance.addListener(_onWindow);
    ffi.canvasModel.addListener(_onCanvas);
    DuoMonitor.instance.addListener(_island);
    _island();
    _phoneSize = _shape = _physicalSize();
    _turnChannel.setMethodCallHandler((c) async {
      if (c.method != 'turning') return;
      _meant?.cancel();
      // iOS can begin it a second later.
      _meant = Timer(const Duration(milliseconds: 2500), () {});
    });
  }

  void stop() {
    if (identical(current, this)) current = null;
    DuoPictureQuality.stop(ffi);
    WidgetsBinding.instance.removeObserver(this);
    ffi.ffiModel.removeListener(_onModelChanged);
    ffi.imageModel.removeListener(_onFrame);
    _anew?.cancel();
    DuoAppsLink.instance.onFit = null;
    DuoFrame.instance.removeListener(_onWindow);
    DuoWindows.instance.removeListener(_onWindow);
    ffi.canvasModel.removeListener(_onCanvas);
    if (current == null) DuoStretch.instance.reset();
    if (current == null) DuoDesktop.reset();
    DuoMonitor.instance.removeListener(_island);
    if (current == null) duoIslandSession(false);
    _look?.cancel();
    _timer?.cancel();
    _turned?.cancel();
    _meant?.cancel();
    if (current == null) duoHoldTurns(false);
    _other?.cancel();
    _uncover();
  }

  /// On a monitor the phone is only the trackpad, which keeps clear by itself.
  void _island() {
    duoIslandSession(!DuoMonitor.instance.active);
    duoHoldTurns(!DuoMonitor.instance.active);
    if (duoOnRegularPhone) duoApplyStatusIcon(otherwise: false);
  }

  /// The helper says what size it managed, which may be a little different.
  void _onHelperFit(Resolution? got) {
    if (got == null && DuoMonitor.instance.active) {
      if (DuoMonitor.instance.fallBack()) return refit();
    }
    if (_target == null) return;
    if (got == null) {
      _uncover();
    } else {
      _target = _asked = got;
      _checkArrived();
    }
  }

  Size? _physicalSize() {
    final views = WidgetsBinding.instance.platformDispatcher.views;
    return views.isEmpty ? null : views.first.physicalSize;
  }

  void _cover() {
    _clear?.cancel();
    _giveUp?.cancel();
    // Never leave the desktop covered if the host doesn't answer.
    _giveUp = Timer(Duration(seconds: _first == null ? 5 : 8), _uncover);
    duoResizing.value = true;
  }

  void _uncover() {
    _clear?.cancel();
    _giveUp?.cancel();
    _from = _target = null;
    _sizeArrived = false;
    _pairSince = null;
    _first = null;
    duoResizing.value = false;
    _atOnce = false;
  }

  void _uncoverIn(int ms) {
    _clear?.cancel();
    _clear = Timer(Duration(milliseconds: ms), _uncoverPair);
  }

  /// Two windows were side by side when the phone was folded. Open again, the
  /// second one can come a second later than the screen, and what is behind it
  /// showed (the owner, 2026-12-27). Covered until both are there, or this long.
  static const _pairTakes = Duration(seconds: 2);
  bool _open = duoPhoneOpen;
  String? _hadPair; // the app in front of the two
  DateTime? _pairSince;

  void _folds() {
    final open = duoPhoneOpen;
    if (open == _open) return;
    _open = open;
    if (!open) {
      final f = DuoFrame.instance;
      _hadPair = f.known && f.pair ? DuoAppsLink.instance.front : null;
    }
  }

  void _uncoverPair() {
    // Another app picked meanwhile: they don't come back.
    if (_open && _hadPair != null) {
      final since = _pairSince ??= DateTime.now();
      if (_hadPair == DuoAppsLink.instance.front &&
          !DuoFrame.instance.pair &&
          DateTime.now().difference(since) < _pairTakes) {
        _clear = Timer(const Duration(milliseconds: 100), _uncoverPair);
        return;
      }
      _hadPair = null;
    }
    _uncover();
  }

  Display? get _display {
    final pi = ffi.ffiModel.pi;
    return pi.currentDisplay == kAllDisplayValue
        ? null
        : pi.tryGetDisplayIfNotAllDisplay(display: pi.currentDisplay);
  }

  /// Has the size we asked for arrived?
  void _checkArrived() {
    final target = _target, from = _from, display = _display;
    if (_sizeArrived || target == null || from == null || display == null) {
      return;
    }
    final now = duoCurrentSize(ffi.ffiModel.pi.platform, display);
    if (now.width == target.width && now.height == target.height) {
      _sizeArrived = true;
      // Normally the first picture in the new size clears it (_onFrame).
      _uncoverIn(1500);
    } else if (now.width != from.width || now.height != from.height) {
      // Changed, but not to what we asked: the host may still be working.
      // Just connected it can take a few steps (its screens come and go).
      _from = now;
      _uncoverIn(_first == null ? 1500 : 4000);
    }
  }

  void _onFrame() {
    if (!_sizeArrived) return;
    // Copies of HiFi's picture always have the new size, the picture maybe not yet.
    if (DuoHd.of(ffi).onScreen.value != null) return;
    final image = ffi.imageModel.image, display = _display;
    if (image == null || display == null) return;
    if (image.width != display.width || image.height != display.height) return;
    // RustDesk makes the picture as big as it thinks the screen is, also when
    // the computer still sent the old size: that gives slanted lines. The
    // picture's data are still there to tell.
    final bytes =
        platformFFI.getRgbaSize(ffi.sessionId, ffi.ffiModel.pi.currentDisplay);
    if (bytes != 0 && bytes != image.width * image.height * 4) return;
    _sizeArrived = false; // only the first one
    _uncoverIn(150);
  }

  /// For HiFi. True as well once we no longer wait for it.
  bool _isThere(bool? sharp) {
    final target = _target, display = _display;
    if (target == null) return true;
    if (display == null) return false;
    final platform = ffi.ffiModel.pi.platform;
    // A Mac's new screen begins with half the pixels, in the same size.
    if (platform == kPeerPlatformMacOS && sharp != false && display.scale < 1.5)
      return false;
    return duoSameSize(duoCurrentSize(platform, display), target);
  }

  /// Ask again even if the phone's shape hasn't changed.
  void refit() {
    _lastKey = null;
    // Until then, what the computer shows is nobody's choice.
    _asked = null;
    _other?.cancel();
    _schedule(const Duration(milliseconds: 100));
  }

  // Fold/unfold and rotation. Wait for the animation to settle.
  @override
  void didChangeMetrics() {
    // The keyboard also lands here; only a new phone shape changes the size.
    final size = _physicalSize();
    if (size != null && size != _phoneSize) {
      _phoneSize = size;
      _folds();
      if (duoOnRegularPhone) duoApplyStatusIcon(otherwise: false);
      _turned?.cancel();
      // While the computer is changing already, turning back is meant.
      final turned = !duoResizing.value &&
          size == _shape?.flipped &&
          !(_meant?.isActive ?? false);
      final back = !duoResizing.value && size == _shape;
      _meant?.cancel(); // only this one
      if (DuoDesktop.on || turned || back) {
        // The computer keeps its size, so no new one fits the picture again.
        WidgetsBinding.instance
            .addPostFrameCallback((_) => ffi.canvasModel.updateViewStyle());
      }
      if (turned) {
        _timer?.cancel();
        _turned = Timer(_turnTakes, () {
          _newShape();
          _apply();
        });
        return;
      }
      if (back) return _schedule(const Duration(milliseconds: 400));
      _newShape();
      if (duoAutoFitEnabled && ffi.ffiModel.pi.isSet.value) _cover();
    }
    _schedule(const Duration(milliseconds: 400));
  }

  /// In the phone's new shape a window that was too high may fit.
  void _newShape() {
    if (_tallFits) _tall = null;
  }

  // Peer info arrives, displays change, permissions change...
  // Don't keep pushing a pending check back on every model update.
  void _onModelChanged() {
    _coverFirst();
    _checkArrived();
    _changedThere();
    if (_timer?.isActive ?? false) return;
    _schedule(const Duration(milliseconds: 300));
  }

  // ------------------------------------------------- a window that is too high

  /// The one in front that is higher than the phone's screen and can't be made
  /// smaller, and its size with what is above it. See duo_stretch.dart.
  (int, Size)? _tall;
  bool _tallFits = false; // it has no size of its own, see DuoTooHigh
  final _tooHigh = DuoTooHigh();
  Timer? _look;

  void _onWindow() {
    DuoStretch.instance.place(ffi.canvasModel);
    if (_look?.isActive ?? false) return;
    _look = Timer(const Duration(milliseconds: 900), _lookAtWindow);
  }

  void _lookAtWindow() {
    // Windows come and go while the screen changes.
    if (duoResizing.value) {
      _tooHigh.reset();
      return _onWindow();
    }
    final f = DuoFrame.instance, tall = _tall, display = _display;
    final own = DuoStretch.instance.base;
    if (tall != null) {
      final front = f.n != 0 ? f.n : DuoWindows.instance.front;
      if (front == tall.$1) {
        // An app that fills the bigger screen has no frame: it stays. Only one
        // that has become a lot smaller fits again.
        final z = f.known ? f.size : null;
        if (own == null || z == null) return;
        if (z.height > own.height - 40 || z.width > own.width) return;
      }
      _tall = null;
      return refit();
    }
    final size = f.size;
    if (size == null ||
        !f.known ||
        f.dock != null ||
        display == null ||
        DuoMonitor.instance.active ||
        DuoDesktop.on ||
        !duoAutoFitEnabled ||
        !duoIsMac(ffi)) return _tooHigh.reset();
    if (DuoMove.instance.snapped.value) return _tooHigh.reset();
    // On its way with a finger, or about to be snapped: look when it is there.
    if (DuoMove.instance.moving) {
      _tooHigh.reset();
      return _onWindow();
    }
    final now = duoCurrentSize(ffi.ffiModel.pi.platform, display);
    final top = (f.at!.top * now.height).clamp(0, 40).toDouble();
    if (size.height <= now.height - top + 2) return _tooHigh.reset();
    final fits = f.can.contains('full');
    final high = _tooHigh.look(f.n, size, fits: fits, open: duoPhoneOpen);
    if (high == null) return _onWindow();
    if (!high) return;
    _tooHigh.reset();
    _tall = (f.n, size + Offset(0, top));
    _tallFits = fits;
    refit();
  }

  ViewStyle? _fitted;
  final _old = DuoOldScale();

  /// Each time RustDesk fits the picture it makes a new ViewStyle.
  void _onCanvas() {
    final c = ffi.canvasModel;
    if (identical(c.viewStyle, _fitted)) {
      if (_old.isBack(c.scale) && !DuoDesktop.on) {
        c.reset();
        _fits(c);
      }
      return;
    }
    _fitted = c.viewStyle;
    _fits(c);
  }

  void _fits(CanvasModel c) {
    final now = points;
    if (now != null) DuoStretch.instance.fitted(c, now);
    _old.fitted(c.scale);
  }

  /// The computer's screen now.
  Resolution? get points {
    final display = _display;
    return display == null
        ? null
        : duoCurrentSize(ffi.ffiModel.pi.platform, display);
  }

  bool _began = false;

  /// Just connected. A Mac with a screen of its own (the owner's MacBook) shows that
  /// until it has made one for the phone: nothing of it. If its size is right
  /// already, or stays, _apply clears it.
  void _coverFirst() {
    final pi = ffi.ffiModel.pi;
    if (_began || !pi.isSet.value) return;
    _began = true;
    if (duoAutoFitEnabled && pi.platform == kPeerPlatformMacOS) {
      _first = DateTime.now();
      _atOnce = true;
      _cover();
    }
  }

  /// Connected again after a break, like a minute in another app: the Mac has put
  /// its own screen back meanwhile, and that showed until ours was there (the owner).
  void _coverAgain() {
    final pi = ffi.ffiModel.pi;
    if (!_began || !pi.isSet.value) return;
    if (!duoAutoFitEnabled || pi.platform != kPeerPlatformMacOS) return;
    _first = DateTime.now();
    _atOnce = true;
    _cover();
    refit();
  }

  /// When the cover for a new connection came up, while it is there.
  DateTime? _first;

  /// The computer hasn't said yet whether we may ask, or what screens it has.
  /// The cover went away then, and came back with the answer (the owner).
  bool get _tooSoon {
    final since = _first;
    return since != null &&
        DateTime.now().difference(since) < const Duration(milliseconds: 2500) &&
        (!ffi.ffiModel.keyboard ||
            ffi.ffiModel.pi.currentDisplay != kAllDisplayValue &&
                _display == null);
  }

  /// [stayed]: it is still another size after a while. A computer that takes a
  /// new screen can have its own for a moment.
  void _changedThere({bool stayed = false}) {
    final monitor = DuoMonitor.instance, asked = _asked, display = _display;
    if (!monitor.active ||
        asked == null ||
        display == null ||
        // The computer's other screen.
        ffi.ffiModel.pi.currentDisplay != _askedDisplay) {
      _other?.cancel();
      return;
    }
    final platform = ffi.ffiModel.pi.platform;
    final now = duoCurrentSize(platform, display);
    if (duoSameSize(now, asked)) {
      _had = true;
      _other?.cancel();
      return;
    }
    // Without the helper's connection the computer may only have put its own
    // screen back; then we ask again (refit).
    if (!_had || _target != null || !DuoAppsLink.instance.supports('fit')) {
      return;
    }
    if (!stayed) {
      if (_other?.isActive ?? false) return;
      _other =
          Timer(const Duration(seconds: 2), () => _changedThere(stayed: true));
      return;
    }
    final sharp = duoIsMac(ffi) && display.scale > 1.5;
    monitor.chosenThere((size: now, sharp: sharp));
    _asked = now;
    _lastKey = _key(now, duoIsMac(ffi) ? sharp : null);
  }

  String _key(Resolution r, bool? sharp) =>
      '${ffi.ffiModel.pi.currentDisplay}:${r.width}x${r.height}:${sharp ?? ''}';

  void _schedule(Duration delay) {
    // It comes when we know whether the phone stays turned.
    if (_turned?.isActive ?? false) return;
    _timer?.cancel();
    _timer = Timer(delay, _apply);
  }

  void _apply() {
    if (_tooSoon) return _schedule(const Duration(milliseconds: 150));
    _shape = _physicalSize();
    _request();
    // Nothing to wait for: the host already fits, or can't be resized.
    if (duoResizing.value && _target == null) _uncover();
  }

  void _request() {
    if (!duoAutoFitEnabled && !DuoMonitor.instance.active) return;
    final model = ffi.ffiModel;
    final pi = model.pi;
    if (!pi.isSet.value || !model.keyboard) return;
    if (pi.currentDisplay == kAllDisplayValue) return;
    final display = pi.tryGetDisplayIfNotAllDisplay(display: pi.currentDisplay);
    if (display == null) return;

    final views = WidgetsBinding.instance.platformDispatcher.views;
    if (views.isEmpty) return;
    final view = views.first;
    // The desktop area: the whole screen minus the side rail, or the part
    // above the keyboard in laptop mode.
    final screen = duoScreen(view), phone = screen.size * view.devicePixelRatio;
    final band = duoRailBandWidth(screen) * view.devicePixelRatio;
    final split = duoLaptop.value;
    final px = Size(phone.width - band,
        split == null ? phone.height : split.top * view.devicePixelRatio);
    if (px.width < 200 || px.height < 200) return;

    final helper = DuoAppsLink.instance;
    final helperFits = helper.supports('fit');
    var target = duoTargetSize(pi.platform, display, px,
        duoPointSize(px, phone, duoDisplaySize), helperFits);
    DuoStretch.instance.base = null;
    if (DuoDesktop.on) {
      _tall = null;
      if (target != null) target = DuoDesktop.size;
    }
    if (_tall case (_, final size)?
        when target != null && !DuoMonitor.instance.active) {
      DuoStretch.instance.base = target;
      target = duoStretched(target, size);
    }
    if (target == null) return;
    // Plugged into a monitor: its size, whatever the phone does.
    bool? sharp;
    final monitor = DuoMonitor.instance;
    if (monitor.active) {
      final m =
          monitor.wanted(pi.platform, canPlain: helper.supports('monitor'));
      target = m.size;
      if (duoIsMac(ffi) && helper.supports('monitor')) sharp = m.sharp;
    }

    // Ask once per phone shape (and display). If the user then picks another
    // resolution by hand, we don't fight it until the phone changes shape.
    final key = _key(target, sharp);
    if (key == _lastKey) return;
    _lastKey = key;
    _asked = monitor.active ? target : null;
    _askedDisplay = pi.currentDisplay;
    _other?.cancel();
    _had = false;

    final now = duoCurrentSize(pi.platform, display);
    final asSharp = sharp == null || sharp == (display.scale > 1.5);
    if (now.width == target.width && now.height == target.height && asSharp) {
      _target = null;
      _had = true;
      // Tell the helper all the same: it has to know we are still here.
      if (helperFits) helper.fit(target, sharp: sharp);
      return;
    }
    _from = now;
    _target = target;
    _sizeArrived = false;
    _cover();
    DuoHd.askedFor(ffi, () => _isThere(sharp));

    debugPrint('Duo auto-fit: ${now.width}x${now.height} -> '
        '${target.width}x${target.height} (${pi.platform})');
    if (helperFits) {
      helper.fit(target, sharp: sharp);
      return;
    }
    bind.sessionChangeResolution(
      sessionId: ffi.sessionId,
      display: pi.currentDisplay,
      width: target.width,
      height: target.height,
    );
  }
}

/// The keyboard closes: RustDesk puts the picture back as it was when that came
/// up. Unfolded meanwhile, it was small in the top left corner then (the owner,
/// 2026-12-28). This knows the scales of the shapes before.
class DuoOldScale {
  double? _now, _fit;
  List<double> _before = const [];

  void fitted(double scale) {
    if (_now case final s? when _fit != scale) {
      _before = [s, if (_fit != s) _fit!, ..._before.take(4)];
    }
    _now = _fit = scale;
  }

  /// It has just jumped to the one of an earlier shape.
  bool isBack(double scale) {
    final was = _now;
    _now = scale;
    return scale != was && scale != _fit && _before.contains(scale);
  }
}

int _even(double v) => v.floor() & ~1;

/// The size to ask the host for, in the units RustDesk uses for that host
/// (points on macOS, pixels elsewhere). Null = leave this host alone.
/// [point] is how many phone pixels one of its points gets; at 2 a HiDPI Mac
/// has exactly one pixel for each of the phone's.
Resolution? duoTargetSize(String platform, Display display, Size phonePixels,
    double point, bool helperFits) {
  if (platform == kPeerPlatformMacOS) {
    // Points; the Mac doubles them for HiDPI, so they needn't be even.
    return Resolution((phonePixels.width / point).floor(),
        (phonePixels.height / point).floor());
  }
  final w = _even(phonePixels.width / point);
  final h = _even(phonePixels.height / point);
  if (w <= 0 || h <= 0) return null;
  if (platform == kPeerPlatformWindows || platform == kPeerPlatformLinux) {
    if (helperFits || display.isVirtualDisplayResolution)
      return Resolution(w, h);
  }
  return null;
}

Resolution duoCurrentSize(String platform, Display display) {
  if (platform == kPeerPlatformMacOS) {
    return Resolution((display.width / display.scale).round(),
        (display.height / display.scale).round());
  }
  return Resolution(display.width, display.height);
}

/// Session menu entry.
Widget duoAutoFitMenuTile(VoidCallback close) {
  final on = duoAutoFitEnabled;
  return ListTile(
    contentPadding: EdgeInsets.zero,
    visualDensity: VisualDensity.compact,
    title: Text('Auto-fit screen to ${duoOnPad ? 'iPad' : 'phone'}: ${on ? 'on' : 'off'}'),
    onTap: () {
      close();
      setDuoAutoFit(!on);
    },
  );
}
