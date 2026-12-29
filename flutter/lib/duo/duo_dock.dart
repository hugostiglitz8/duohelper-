// DuoDesk: the phone's own dock. The rail's Dock button brings it up, and with
// "Swipe Up Dock" in the settings so does a swipe up from the bottom edge:
//   a short swipe        the dock comes up with the finger and stays
//   keep going up        iOS-style cards (duo_cards.dart)
//   swipe up on the dock the cards too
//   swipe down, or tap beside it   it goes away
//   press and hold an open app     its windows, New Window, Hide, Quit
// In it: the same apps in the same order as the Mac's own Dock (helper feature
// "pinned"), with a dot under those that are open, a stronger one under the app
// in front; then minimized windows (duo_minimized.dart), and the App Library at
// the end. It comes up showing its right end. The arrow in the round end brings
// out what is right of the line in the Mac's Dock: folders and the Trash.
//
// With Windows it is another one, like the taskbar: duo_taskbar.dart.
//
// On the computer's desktop (all windows hidden, or an app without any) it comes
// up by itself and stays, with the desktop still there to touch.
//
// iOS uses the same edge to go home. While the dock is on, DuoViewController
// (AppDelegate.swift) asks iOS to give us the first swipe; swiping from the
// edge again right after it goes home. In the bottom left corner the first one
// does nothing, so that two swipes there go home without the dock in between.

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/duo/duo_actions.dart';
import 'package:flutter_hbb/duo/duo_apps.dart';
import 'package:flutter_hbb/duo/duo_cards.dart';
import 'package:flutter_hbb/duo/duo_gesture_engine.dart';
import 'package:flutter_hbb/duo/duo_dock_peek.dart';
import 'package:flutter_hbb/duo/duo_icon_bar.dart';
import 'package:flutter_hbb/duo/duo_toolbar.dart';
import 'package:flutter_hbb/duo/duo_keyboard.dart';
import 'package:flutter_hbb/duo/duo_keypad.dart';
import 'package:flutter_hbb/duo/duo_island.dart';
import 'package:flutter_hbb/duo/duo_laptop.dart';
import 'package:flutter_hbb/duo/duo_library.dart';
import 'package:flutter_hbb/duo/duo_minimized.dart';
import 'package:flutter_hbb/duo/duo_preview.dart' show duoUiPreview;
import 'package:flutter_hbb/duo/duo_pointer_away.dart';
import 'package:flutter_hbb/duo/duo_rail.dart';
import 'package:flutter_hbb/duo/duo_rail_hide.dart';
import 'package:flutter_hbb/duo/duo_taskbar.dart';
import 'package:flutter_hbb/duo/duo_touches.dart';
import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/duo/duo_window.dart'
    show duoDockConnected, duoDockHidden;
import 'package:flutter_hbb/duo/duo_windows.dart';
import 'package:flutter_hbb/mobile/pages/remote_page.dart' show CursorPaint;

const kDuoOptionDock = 'duo-dock'; // 'Y' = also with a swipe up

/// How far from the edge a swipe can start. More at the bottom: a thumb that
/// lands just above the zone gets nothing, and the next try may be iOS's.
const double kDuoDockZone = 28;
const double kDuoDockReach = 36;

/// How much of the bottom edge, from the left, doesn't bring up the dock: a
/// swipe there does nothing, and a second one goes home (the owner; see
/// DuoPhoneDock._letGoHome). iOS can only
/// hold back its gesture for a whole edge, so it can't be the first.
/// Up to the right edge of the 123 key on the closed phone (the owner).
const double kDuoHomeCorner = 78;

/// A bit smaller on the closed phone, so more fit.
double get duoDockIcon => duoPhoneOpen ? 46 : 42;
double get duoDockCell => duoPhoneOpen ? 58 : 51;
const double kDuoDockHeight = 70;

/// Clear of the edge that belongs to iOS.
const double kDuoDockMargin = 22;
const double kDuoDockTravel = kDuoDockHeight + kDuoDockMargin;

/// How far up a swipe has to go for the cards, on a screen [height] tall.
double duoDockCardsAt(double height) => max(kDuoDockTravel + 70, height * 0.36);

enum DuoPull { waiting, pull, leave }

/// Something that is pulled in from the bottom or the top edge. The session's
/// touch handling (duo_gestures.dart) offers it each finger first.
abstract class DuoEdgePull {
  /// Takes a finger that lands at the edge. False: not ours.
  bool down(PointerDownEvent e);
  bool has(int pointer);

  /// Also with the lift itself: a quick flick may have no move before it.
  DuoPull move(PointerEvent e);
  void lift(PointerEvent e, BuildContext context, FFI ffi);

  static List<DuoEdgePull> get all =>
      [DuoPhoneDock.instance, DuoIconBar.instance, DuoToolbar.instance];
}

/// One finger that landed at such an edge. Positions are on the screen.
class DuoEdgeSwipe {
  final int pointer;
  final Offset start;
  final Duration at;
  final Duration hold; // resting this long means press and drag instead
  VelocityTracker? _speed;
  int _samples = 0;
  late Offset _last = start;
  Duration _lastAt = Duration.zero;
  double _peak = 0;
  DuoPull state = DuoPull.waiting;

  /// From the top edge down, else from the bottom edge up.
  final bool fromTop;

  /// How far from the edge it has come.
  double along = 0;

  DuoEdgeSwipe(PointerDownEvent e, this.hold, {this.fromTop = false})
      : pointer = e.pointer,
        start = e.position,
        at = e.timeStamp;

  static bool inZone(Offset p, double height) => p.dy >= height - kDuoDockReach;
  static bool inHomeCorner(Offset p) => p.dx < kDuoHomeCorner;
  static bool inTopZone(Offset p) => p.dy <= kDuoDockZone;

  void move(PointerEvent e) {
    if (e.position == _last) return;
    _last = e.position;
    _lastAt = e.timeStamp;
    final d = e.position - start;
    final way = fromTop ? d.dy : -d.dy;
    if (state == DuoPull.waiting) {
      if (d.distance < 8) return;
      // A thumb swipes up in an arc.
      final lean = fromTop ? 1.0 : 0.6;
      state = way > d.dx.abs() * lean && e.timeStamp - at < hold
          ? DuoPull.pull
          : DuoPull.leave;
    }
    if (state != DuoPull.pull) return;
    (_speed ??= VelocityTracker.withKind(e.kind))
        .addPosition(e.timeStamp, e.position);
    _samples++;
    along = max(0, way);
    _peak = max(_peak, along);
  }

  /// How far it has come back from its furthest point.
  double get back => _peak - along;

  /// Away from the edge, in points per second.
  double get speed {
    if (_samples > 0 && _samples < 4) {
      // Too quick for the tracker, which would say 0.
      return along * 1e6 / max(1, (_lastAt - at).inMicroseconds);
    }
    return (_speed?.getVelocity().pixelsPerSecond.dy ?? 0) * (fromTop ? 1 : -1);
  }
}

/// A folder, a file or the Trash.
class DuoDockOther {
  final String id, name;
  final Uint8List? png;
  const DuoDockOther(this.id, this.name, {this.png});
}

enum DuoDockEnd { hide, dock, cards }

/// What letting go does: [up] points from the edge, moving up at [speed], after
/// coming [back] down that far. A small swipe is enough: one that does nothing
/// makes you swipe again, and iOS takes the second one to go home.
DuoDockEnd duoDockEnd(double up, double speed, double height,
    {double back = double.infinity}) {
  // Pushed back down; a finger also slips a little as it lifts.
  if (speed < -250 && back > 14) return DuoDockEnd.hide;
  if (up >= duoDockCardsAt(height)) return DuoDockEnd.cards;
  return up > 16 || speed > 200 ? DuoDockEnd.dock : DuoDockEnd.hide;
}

class DuoPhoneDock extends ChangeNotifier implements DuoEdgePull {
  static final DuoPhoneDock instance = DuoPhoneDock._();
  DuoPhoneDock._();

  static const _edge = MethodChannel('duo/edge');

  bool? _on;

  /// It comes up with a swipe too, not only with the rail's Dock button.
  bool get on =>
      duoRailEnabled &&
      (_on ??= bind.mainGetLocalOption(key: kDuoOptionDock) == 'Y');

  Future<void> setOn(bool on) async {
    _on = on;
    hide();
    _tellIOS();
    duoViewChanged.value++;
    await bind.mainSetLocalOption(key: kDuoOptionDock, value: on ? 'Y' : '');
    duoDockConnected(); // whose dock a push at the bottom edge brings up
  }

  /// There are apps to show.
  bool get usable => duoRailEnabled && DuoAppsLink.instance.ready;

  /// 0 = out of sight, 1 = up.
  late final position = AnimationController(
      vsync: const DuoVsync(), duration: const Duration(milliseconds: 260));
  bool _open = false;
  bool get isOpen => _open;
  bool _pastCards = false;

  /// The finger is far enough up for the cards.
  bool get pastCards => _pastCards;

  /// The Mac's own Dock, in its order: apps kept there, and open ones.
  List<DuoLibraryApp> pinned = [];

  /// The order while the dock is up: it must not change under the finger.
  List<DuoApp> _order = [];

  /// Everything to show: as in the Mac's Dock, then any open app it didn't
  /// name (an older helper only knows the apps kept there).
  List<({String id, String name, DuoApp? open})> get items {
    final open = {for (final a in running) a.id: a};
    return [
      for (final p in pinned) (id: p.id, name: p.name, open: open.remove(p.id)),
      for (final a in open.values) (id: a.id, name: a.name, open: a),
    ];
  }

  /// Counts from the right end, which is what shows as it comes up (the owner):
  /// the minimized windows, the apps opened last.
  final _scroll = ScrollController(keepScrollOffset: false);

  /// A window was minimized: it is at the end.
  void scrollToEnd() => WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!_scroll.hasClients) return;
        _scroll.animateTo(0,
            duration: const Duration(milliseconds: 220), curve: Curves.easeOut);
      });

  /// Windows: a window goes into this app's icon, which shows it.
  final into = ValueNotifier<String?>(null);

  /// The tap beside it that closed it last. If that was on the dock button, the
  /// next one there makes it a double tap (duoDockButton).
  (DateTime, Offset)? closedBy;

  Timer? _peek;
  void touched() => _peek?.cancel();

  List<DuoApp> get running {
    final link = DuoAppsLink.instance;
    final now = {for (final a in link.apps) a.id: a};
    final had = {for (final a in _order) a.id};
    return [
      for (final a in _order)
        if (now[a.id] case final b?) b,
      for (final a in link.apps)
        if (!had.contains(a.id)) a,
    ];
  }

  void _appear() {
    if (position.value == 0) {
      _order = List.of(DuoAppsLink.instance.apps);
      askPinned();
      DuoMinimized.instance.ask();
      DuoWindows.instance.ask(); // for the numbers
    }
  }

  /// [peek]: only for a moment, unless it is touched.
  void show({bool peek = false}) {
    _appear();
    _peek?.cancel();
    if (peek) _peek = Timer(const Duration(milliseconds: 2200), hide);
    if (!_open) HapticFeedback.selectionClick();
    _open = true;
    _pastCards = false;
    position.animateTo(1, curve: Curves.easeOutCubic);
    notifyListeners();
  }

  // On the desktop, and since when.
  DateTime? _home;
  Timer? _bare;

  /// Up because of that: what is beside it can still be touched.
  bool get isHome => _home != null && _open;

  /// All windows have gone.
  void onDesktop() {
    _bare?.cancel();
    if (_home != null) return;
    _home = DateTime.now();
    _showHome();
  }

  void _showHome() {
    if (_home == null || !usable || !on || _open) return;
    if (duoLibraryOpen.value) {
      // The app switcher is still on its way out.
      void later() {
        duoLibraryOpen.removeListener(later);
        _showHome();
      }

      duoLibraryOpen.addListener(later);
      return;
    }
    show();
  }

  void leftDesktop() {
    _bare?.cancel();
    if (_home == null) return;
    _home = null;
    hide();
  }

  /// The computer only names its apps again when one is in front.
  void appsHeard() {
    final h = _home;
    if (h != null && DateTime.now().difference(h).inMilliseconds > 1500) {
      leftDesktop();
    }
  }

  /// The app in front has no window, or has one again. One that is opening has
  /// none for a moment either.
  void noWindows(bool none) {
    if (!none) return leftDesktop();
    _bare?.cancel();
    _bare = Timer(const Duration(milliseconds: 900), onDesktop);
  }

  /// Brings back the keyboard, or the keypad, that made way for the dock.
  VoidCallback? _typing;

  void _putKeysAway() {
    final k = duoKeypad.value;
    if (k != null) {
      _typing = () => duoOpenKeypad(k);
      duoOpenKeypad(null);
    } else if (DuoKeyboardHooks.isOpen?.call() ?? false) {
      _typing = DuoKeyboardHooks.open;
      DuoKeyboardHooks.close?.call();
    }
  }

  /// With a button: whatever was there for typing would cover it.
  void showOver() {
    if (!duoLaptopOn) _putKeysAway();
    show();
  }

  /// Swiped away, or a tap beside it: nothing was picked, so the typing goes on
  /// (the owner, 2026-12-24).
  void dismiss() {
    final typing = _typing;
    hide();
    typing?.call();
  }

  void hide() {
    _typing = null;
    _byPointer = false;
    _peek?.cancel();
    if (!_open && position.value == 0) return;
    _open = false;
    _pastCards = false;
    into.value = null;
    position.animateTo(0, curve: Curves.easeOutCubic);
    notifyListeners();
  }

  // ------------------------------------------------- the computer's pointer

  final barKey = GlobalKey();
  bool _byPointer = false;

  Rect? get _bar {
    final box = barKey.currentContext?.findRenderObject();
    return isOpen && box is RenderBox && box.attached
        ? box.localToGlobal(Offset.zero) & box.size
        : null;
  }

  /// A finger moves the pointer now: what is beside the dock is for that.
  static bool pointerMode(FFI ffi) =>
      duoLaptopOn || !ffi.ffiModel.touchMode && !duoUiPreview;

  /// Clicked with the pointer at [p]: on the dock that is a tap there, beside
  /// it the dock goes. True: it is not for the computer.
  bool click(Offset p) {
    final bar = _bar;
    if (bar == null) return false;
    if (!bar.contains(p)) {
      if (isHome) return false;
      dismiss();
      return true;
    }
    final view = WidgetsBinding.instance.platformDispatcher.views.first.viewId;
    const id = 0x0D0C;
    final at = Duration(milliseconds: DateTime.now().millisecondsSinceEpoch);
    p += duoIslandNow.topLeft; // as iOS would say it
    final tap = [
      PointerDownEvent(
          viewId: view,
          device: kDuoNoFinger,
          pointer: id,
          position: p,
          timeStamp: at),
      PointerUpEvent(
          viewId: view,
          device: kDuoNoFinger,
          pointer: id,
          position: p,
          timeStamp: at + const Duration(milliseconds: 40)),
    ];
    // Not inside the finger's own event.
    scheduleMicrotask(
        () => tap.forEach(GestureBinding.instance.handlePointerEvent));
    return true;
  }

  /// Pushed against the bottom edge.
  void pushed() {
    if (!usable || !on || _open || duoDockHidden.value == false) return;
    show();
    _byPointer = true;
  }

  /// It went away from the dock that it brought up.
  void pointerAt(Offset p) {
    final bar = _bar;
    if (!_byPointer || isHome || bar == null) return;
    if (p.dy < bar.top - 70) hide();
  }

  // ------------------------------------------------------------- the finger

  DuoEdgeSwipe? _finger;

  @override
  bool down(PointerDownEvent e) {
    if (_finger != null) return false;
    final h = _screenHeight;
    if (!usable ||
        !on ||
        _open ||
        _sessions == 0 ||
        e.kind != PointerDeviceKind.touch ||
        duoLibraryOpen.value ||
        // The trackpad ends there.
        duoLaptopOn && e.position.dy < h - kDuoLaptopLow ||
        !DuoEdgeSwipe.inZone(e.position, h)) {
      return false;
    }
    _finger = DuoEdgeSwipe(e, DuoTuning.hold.time);
    return true;
  }

  @override
  bool has(int pointer) => _finger?.pointer == pointer;

  @override
  DuoPull move(PointerEvent e) {
    final f = _finger;
    if (f == null || f.pointer != e.pointer) return DuoPull.leave;
    final was = f.state;
    f.move(e);
    if (f.state == DuoPull.leave) {
      _finger = null;
    } else if (f.state == DuoPull.pull && !_goesHome(f.start)) {
      if (was == DuoPull.waiting) {
        _putKeysAway();
        _appear();
      }
      position.value = f.along / kDuoDockTravel;
      final past = f.along >= duoDockCardsAt(_screenHeight);
      if (past != _pastCards) {
        _pastCards = past;
        HapticFeedback.selectionClick();
        notifyListeners();
      }
    }
    return f.state;
  }

  /// In laptop mode the dock has a button instead: a swipe there would bring it
  /// up over the trackpad (the owner, 2026-12-24).
  bool _goesHome(Offset start) =>
      duoLaptopOn || DuoEdgeSwipe.inHomeCorner(start);

  /// A swipe up at the bottom edge of the iPhone's keyboard, from [x]. We only
  /// hear of it once it is one (DuoLowStrip in AppDelegate.swift).
  void _overKeyboard(double x) {
    if (!_wantsStrip) return;
    if (_goesHome(Offset(x, 0))) return _letGoHome();
    _putKeysAway();
    show();
  }

  bool get _wantsStrip =>
      _sessions > 0 && usable && on && !duoLaptopOn && !duoLibraryOpen.value;

  @override
  void lift(PointerEvent e, BuildContext context, FFI ffi) {
    final f = _finger;
    if (f == null || f.pointer != e.pointer) return;
    _finger = null;
    if (f.state != DuoPull.pull) return;
    if (_goesHome(f.start)) return _letGoHome();
    // Also if iOS cancels it: when it really goes home, the session hides the
    // dock by itself.
    final end = duoDockEnd(f.along, f.speed, _screenHeight, back: f.back);
    switch (end) {
      case DuoDockEnd.hide:
        _open = true; // so that hide() has something to do
        dismiss();
        break;
      case DuoDockEnd.dock:
        show();
        break;
      case DuoDockEnd.cards:
        cards(context, ffi);
    }
  }

  void cards(BuildContext context, FFI ffi) {
    _open = true;
    hide();
    duoOpenCards(context, ffi);
  }

  static double get _screenHeight {
    final views = WidgetsBinding.instance.platformDispatcher.views;
    if (views.isEmpty) return 0;
    return duoScreen(views.first).size.height;
  }

  // ------------------------------------------------------------- the session

  int _sessions = 0;

  void sessionStarted() {
    _sessions++;
    _tellIOS();
    DuoAppsLink.instance.addListener(_linkChanged);
    duoLaptop.addListener(_tellIOS);
    duoKeypad.addListener(_tellIOS);
    duoLibraryOpen.addListener(_tellIOS);
    _edge.setMethodCallHandler((c) async {
      if (c.method == 'swipe') _overKeyboard((c.arguments as num).toDouble());
    });
  }

  void sessionEnded() {
    _sessions--;
    DuoAppsLink.instance.removeListener(_linkChanged);
    duoLaptop.removeListener(_tellIOS);
    duoKeypad.removeListener(_tellIOS);
    duoLibraryOpen.removeListener(_tellIOS);
    _typing = null;
    _finger = null;
    _homeSoon?.cancel();
    _homeSoon = null;
    leaving.value = false;
    _bare?.cancel();
    _home = null;
    _open = false;
    _pastCards = false;
    position.value = 0;
    _tellIOS();
  }

  void _linkChanged() {
    if (!usable && (_open || position.value > 0)) hide();
    _tellIOS();
    notifyListeners();
  }

  Timer? _homeSoon;

  /// The first swipe was there: the next one leaves DuoDesk.
  final leaving = ValueNotifier<bool>(false);

  /// iOS's own swipe has to be done twice while we want the bottom edge.
  bool get leavesTwice => _told ?? false;

  /// The corner of the app switcher (duo_cards.dart).
  void cornerSwiped() => _letGoHome();

  /// After a swipe in the corner the edge is iOS's for a moment. While we hold
  /// its gesture back it takes the second swipe only near the middle.
  void _letGoHome() {
    _homeSoon?.cancel();
    _homeSoon = Timer(const Duration(milliseconds: 2500), () {
      _homeSoon = null;
      leaving.value = false;
      _tellIOS();
      _edge.invokeMethod('bar', false).catchError((_) {});
    });
    leaving.value = true;
    _tellIOS();
    // So you see that the first swipe did something (the owner).
    HapticFeedback.selectionClick();
    _edge.invokeMethod('bar', true).catchError((_) {});
  }

  bool? _told, _toldStrip;

  /// Only while there is a dock to swipe up, or a trackpad down there: a swipe
  /// up on it must not go home (the owner). The second one does.
  void _tellIOS() {
    final pad = duoLaptopOn || duoKeypad.value == DuoKeypad.trackpad;
    final want = _sessions > 0 && (usable && on || pad) && _homeSoon == null;
    final strip = _wantsStrip;
    if (strip != _toldStrip) {
      _toldStrip = strip;
      _edge.invokeMethod('strip', strip).catchError((_) {});
    }
    if (want == _told) return;
    _told = want;
    _edge.invokeMethod('bottom', want).catchError((_) {});
  }

  // -------------------------------------------------------------- the helper

  void askPinned() {
    final lib = DuoLibrary.instance;
    if (lib.features.contains('pinned')) lib.send?.call({'cmd': 'pinned'});
    if (lib.features.contains('dock-others')) {
      lib.send?.call({'cmd': 'dock-others'});
    }
  }

  /// What is right of the line in the Mac's Dock: folders, files and the Trash.
  /// Behind the arrow at the right end.
  List<DuoDockOther> others = [];

  void openOther(DuoDockOther o) {
    leftDesktop();
    DuoLibrary.instance.send?.call({'cmd': 'dock-open', 'id': o.id});
  }

  void clear() {
    pinned = [];
    others = [];
  }

  bool handle(Map<String, dynamic> m) {
    switch (m['type']) {
      case 'pinned':
        pinned = [
          for (final a in m['apps'] as List)
            DuoLibraryApp(a['id'] as String, a['name'] as String)
        ];
        break;
      case 'dock-others':
        others = [
          for (final o in m['items'] as List)
            DuoDockOther(o['id'] as String, o['name'] as String,
                png: (o['png'] as String).isEmpty
                    ? null
                    : base64Decode(o['png'] as String))
        ];
        break;
      case 'pinned-icon':
        DuoAppsLink.instance.icons[m['id'] as String] ??=
            base64Decode(m['png'] as String);
        break;
      default:
        return false;
    }
    notifyListeners();
    return true;
  }
}

// ---------------------------------------------------------------- on the screen

/// Around the whole session: watches the bottom and top edges where the
/// desktop's own touch handling (duo_gestures.dart) doesn't reach, and shows the
/// dock and the menu bar's icons (duo_icon_bar.dart) on top.
class DuoDockHost extends StatefulWidget {
  final FFI ffi;
  final Widget child;
  const DuoDockHost({super.key, required this.ffi, required this.child});

  @override
  State<DuoDockHost> createState() => _DuoDockHostState();
}

class _DuoDockHostState extends State<DuoDockHost> with WidgetsBindingObserver {
  DuoPhoneDock get dock => DuoPhoneDock.instance;
  int? _mine;
  DuoEdgePull? _pull;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    dock.sessionStarted();
    DuoIconBar.instance.sessionStarted();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.paused) return;
    dock.hide();
    DuoIconBar.instance.hide();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    dock.sessionEnded();
    DuoIconBar.instance.sessionEnded();
    super.dispose();
  }

  void _lift(PointerEvent e) {
    if (e.pointer != _mine) return;
    _mine = null;
    if (e is PointerUpEvent) _pull?.move(e);
    _pull?.lift(e, context, widget.ffi);
    _pull = null;
  }

  @override
  Widget build(BuildContext context) => Listener(
        behavior: HitTestBehavior.translucent,
        // The desktop hears of a finger before we do, and has it already then.
        onPointerDown: (e) {
          final all = DuoEdgePull.all;
          if (_mine != null || all.any((p) => p.has(e.pointer))) return;
          _pull = all.where((p) => p.down(e)).firstOrNull;
          if (_pull != null) _mine = e.pointer;
        },
        onPointerMove: (e) {
          if (e.pointer == _mine) _pull?.move(e);
        },
        onPointerUp: _lift,
        onPointerCancel: _lift,
        child: Stack(children: [
          Positioned.fill(child: widget.child),
          Positioned.fill(
            child: AnimatedBuilder(
              animation: Listenable.merge([
                dock,
                dock.position,
                DuoMinimized.instance,
                DuoWindows.instance,
                duoLibraryOpen
              ]),
              // On the desktop it stays open, but not behind the app switcher
              // or the App Library.
              builder: (_, __) => dock.position.value == 0 && !dock.isOpen
                  ? const SizedBox.shrink()
                  : TweenAnimationBuilder<double>(
                      tween: Tween(end: duoLibraryOpen.value ? 1 : 0),
                      duration: const Duration(milliseconds: 160),
                      curve: Curves.easeOut,
                      builder: (context, away, _) => Offstage(
                          offstage: away == 1, child: _layer(context, away)),
                    ),
            ),
          ),
          const Positioned.fill(child: DuoIconBarLayer()),
        ]),
      );

  // A swipe that starts beside the dock or just under it counts as one on it.
  bool _low = false;
  double _swiped = 0;

  void _swipeEnd(double v) {
    if (!_low) return;
    _swiped < -36 || v < -300
        ? dock.cards(context, widget.ffi)
        : dock.dismiss();
  }

  Widget _layer(BuildContext context, double away) {
    final mq = MediaQuery.of(context);
    final p = dock.position.value * (1 - away);
    // Laptop mode: at the foot of the desktop, above the keys. It comes up from
    // behind them.
    final cut = duoLaptopCut(mq.size);
    return ClipRect(clipper: _Above(cut), child: _over(context, mq, p, cut));
  }

  Widget _over(BuildContext context, MediaQueryData mq, double p, double cut) {
    return Stack(children: [
      if (dock.isOpen && !dock.isHome && !DuoPhoneDock.pointerMode(widget.ffi))
        Positioned(
          left: 0,
          right: 0,
          top: 0,
          bottom: cut,
          key: const ValueKey('beside'),
          child: Semantics(
            label: 'Close dock',
            button: true,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapUp: (d) {
                dock.closedBy = (DateTime.now(), d.globalPosition);
                dock.dismiss();
              },
              dragStartBehavior: DragStartBehavior.down,
              onVerticalDragStart: (d) {
                _swiped = 0;
                _low = d.globalPosition.dy >
                    mq.size.height - cut - kDuoDockTravel - 24;
                if (!_low) dock.dismiss();
              },
              onVerticalDragUpdate: (d) => _swiped += d.delta.dy,
              onVerticalDragEnd: (d) =>
                  _swipeEnd(d.velocity.pixelsPerSecond.dy),
              onHorizontalDragStart: (_) => dock.dismiss(),
            ),
          ),
        ),
      Positioned(
        key: const ValueKey('dock'), // stays the same one as it opens and hides
        left: 10,
        right: 10 + duoRailBandWidth(mq),
        bottom: cut +
            (cut > 0 ? 8 : kDuoDockMargin) -
            (1 - p) * (kDuoDockTravel + 6),
        height: kDuoDockHeight,
        child: AnimatedOpacity(
          duration: const Duration(milliseconds: 120),
          opacity: dock.pastCards ? 0.45 : 1,
          child: Center(
              child: KeyedSubtree(
                  key: dock.barKey,
                  child: DuoAppsLink.instance.onWindows
                      ? DuoTaskbar(ffi: widget.ffi)
                      : DuoDockBar(ffi: widget.ffi))),
        ),
      ),
      // The pointer is under it: once more on top.
      if (DuoPhoneDock.pointerMode(widget.ffi) && !duoUiPreview)
        Positioned.fill(
            key: const ValueKey('pointer'),
            child: IgnorePointer(
                child:
                    DuoPointerWhileTyping(child: CursorPaint(widget.ffi.id)))),
    ]);
  }
}

/// All but the lowest [cut] points; the dock's shadow may stick out at the top.
class _Above extends CustomClipper<Rect> {
  final double cut;
  const _Above(this.cut);

  @override
  Rect getClip(Size size) =>
      Rect.fromLTWH(0, 0, size.width, max(0, size.height - cut));

  @override
  bool shouldReclip(_Above old) => old.cut != cut;
}

class DuoDockBar extends StatefulWidget {
  final FFI ffi;
  const DuoDockBar({super.key, required this.ffi});

  @override
  State<DuoDockBar> createState() => _DuoDockBarState();
}

class _DuoDockBarState extends State<DuoDockBar> {
  double _dragged = 0;
  String? _pressed;

  DuoPhoneDock get dock => DuoPhoneDock.instance;
  DuoAppsLink get link => DuoAppsLink.instance;

  /// Pulled down, the dock goes along with the finger.
  void _drag(DragUpdateDetails d) {
    _dragged += d.delta.dy;
    if (dock.isOpen)
      dock.position.value = 1 - max(0, _dragged) / kDuoDockTravel;
  }

  void _dragEnd(double v) {
    if (_dragged < -36 || v < -300) {
      dock.cards(context, widget.ffi);
    } else if (_dragged > 24 || v > 200) {
      dock.dismiss();
    } else if (dock.isOpen) {
      dock.show();
    }
    _dragged = 0;
  }

  final _row = DuoDockRow();
  double _wide = duoDockCell;

  @override
  Widget build(BuildContext context) => Listener(
      onPointerDown: (_) => dock.touched(),
      child: LayoutBuilder(builder: (context, c) {
        // Beside the apps: a line, All apps and the round end.
        final others = _othersWidth(c.maxWidth);
        final view = c.maxWidth - 13 - duoDockCell - _end - others;
        final n = dock.items.length;
        final tiles =
            DuoMinimized.instance.windows.map(DuoMinimizedTile.widthOf);
        final rest = tiles.fold(tiles.isEmpty ? 0.0 : 13.0, (a, w) => a + w);
        _wide = DuoDockRow.cellFor(duoDockCell, view, n, rest);
        // From the right, as it scrolls.
        _row
          ..view = view
          ..widths = [
            ...tiles.toList().reversed,
            if (tiles.isNotEmpty) 13, // the line
            for (var i = 0; i < n; i++) _wide,
          ]
          ..icon = [
            for (final _ in tiles) true,
            if (tiles.isNotEmpty) false,
            for (var i = 0; i < n; i++) true,
          ];
        return _bar(context, _apps(), others);
      }));

  List<Widget> _apps() {
    final windows = DuoMinimized.instance.windows;
    return [
      for (final a in dock.items)
        _app(a.id, a.name, running: a.open, front: a.id == link.front, () {
          final open = a.open;
          // In front already: its windows, if there is a choice.
          if (open != null &&
              a.id == link.front &&
              DuoWindows.instance.of(open).length > 1) {
            duoOpenCards(context, widget.ffi, app: a.id);
            return;
          }
          open != null
              ? link.activate(open)
              : DuoLibrary.instance.open(DuoLibraryApp(a.id, a.name));
        }),
      if (windows.isNotEmpty) _line(),
      for (final w in windows) DuoMinimizedTile(window: w, done: dock.hide),
    ];
  }

  /// Room at the right: the round end, or the arrow in it.
  double get _end => dock.others.isEmpty ? 8 : 30;

  /// The folders are out.
  bool _out = false;
  double _othersWidth(double all) => !_out
      ? 0
      : min(dock.others.length * duoDockCell + 13,
          max(duoDockCell, all - 4.7 * duoDockCell));

  Widget _bar(BuildContext context, List<Widget> apps, double others) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      // Count from where the finger landed, not from where it became a drag.
      dragStartBehavior: DragStartBehavior.down,
      onVerticalDragStart: (_) => _dragged = 0,
      onVerticalDragUpdate: _drag,
      onVerticalDragEnd: (d) => _dragEnd(d.velocity.pixelsPerSecond.dy),
      child: DuoRailSurface(
        glass: true,
        radius: kDuoDockHeight / 2,
        child: SizedBox(
          height: kDuoDockHeight,
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Flexible(
              child: ClipRRect(
                borderRadius: const BorderRadius.horizontal(
                    left: Radius.circular(kDuoDockHeight / 2)),
                child: DuoDockFade(
                  scroll: dock._scroll,
                  row: _row,
                  child: SingleChildScrollView(
                    controller: dock._scroll,
                    scrollDirection: Axis.horizontal,
                    reverse: true,
                    physics: DuoDockPhysics(_row),
                    padding:
                        const EdgeInsets.symmetric(horizontal: DuoDockRow.pad),
                    child: Row(children: apps),
                  ),
                ),
              ),
            ),
            _line(),
            Semantics(
              container: true,
              label: 'All apps',
              button: true,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  HapticFeedback.selectionClick();
                  dock.hide();
                  if (!duoOpenLibrary(context)) link.openLauncher();
                },
                child: SizedBox(
                    width: duoDockCell,
                    height: kDuoDockHeight,
                    child: const Center(child: DuoLauncherIcon(size: 27))),
              ),
            ),
            AnimatedSize(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              alignment: Alignment.centerRight,
              child: SizedBox(
                width: others,
                height: kDuoDockHeight,
                child: others == 0
                    ? null
                    : Row(children: [
                        _line(),
                        Expanded(
                          child: SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            reverse: true,
                            child: Row(children: [
                              for (final o in dock.others) _other(o)
                            ]),
                          ),
                        ),
                      ]),
              ),
            ),
            dock.others.isEmpty ? const SizedBox(width: 8) : _arrow(),
          ]),
        ),
      ),
    );
  }

  /// In the curve at the right end, only as strong as the lines. To the right
  /// while they are in, to the left when they are out (the owner, 2026-12-28; it was
  /// the other way round).
  Widget _arrow() => Semantics(
        label: _out ? 'Hide folders and Trash' : 'Folders and Trash',
        button: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {
            HapticFeedback.selectionClick();
            setState(() => _out = !_out);
          },
          child: SizedBox(
            width: 30,
            height: kDuoDockHeight,
            child: Align(
              alignment: const Alignment(-0.35, 0),
              child: AnimatedRotation(
                turns: _out ? 0.5 : 0,
                duration: const Duration(milliseconds: 220),
                child: Icon(Icons.chevron_right,
                    size: 24, color: kDuoGlassInk.withOpacity(0.55)),
              ),
            ),
          ),
        ),
      );

  Widget _other(DuoDockOther o) => Semantics(
        label: o.name,
        button: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (_) => setState(() => _pressed = o.id),
          onTapCancel: () => setState(() => _pressed = null),
          onTap: () {
            HapticFeedback.selectionClick();
            setState(() => _pressed = null);
            dock.openOther(o);
            dock.hide();
          },
          child: SizedBox(
            width: duoDockCell,
            height: kDuoDockHeight,
            child: Center(
              child: AnimatedScale(
                scale: _pressed == o.id ? 1.16 : 1,
                alignment: Alignment.bottomCenter,
                duration: const Duration(milliseconds: 110),
                child: o.png == null
                    ? Icon(Icons.folder, size: duoDockIcon, color: kDuoGlassInk)
                    : Image.memory(o.png!,
                        width: duoDockIcon * 1.1,
                        height: duoDockIcon * 1.1,
                        gaplessPlayback: true,
                        filterQuality: FilterQuality.medium),
              ),
            ),
          ),
        ),
      );

  final Map<String, GlobalKey> _keys = {};

  Future<void> _appBubble(DuoApp app) async {
    final box = _keys[app.id]?.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return;
    await duoAppBubble(context, app, box.localToGlobal(Offset.zero) & box.size,
        leave: dock.hide);
    if (mounted) setState(() => _pressed = null);
  }

  Widget _line() => Container(
      width: 1,
      height: 38,
      margin: const EdgeInsets.symmetric(horizontal: 6),
      color: kDuoGlassInk.withOpacity(0.25));

  Widget _app(String id, String name, VoidCallback pick,
          {DuoApp? running, bool front = false}) =>
      Semantics(
        label: name,
        button: true,
        child: GestureDetector(
          key: _keys.putIfAbsent(id, GlobalKey.new),
          behavior: HitTestBehavior.opaque,
          onLongPress: running != null &&
                  (duoCanQuit(id) ||
                      DuoAppsLink.instance.canHide ||
                      DuoWindows.instance.canOpenNew)
              ? () => _appBubble(running)
              : null,
          onTapDown: (_) => setState(() => _pressed = id),
          onTapCancel: () => setState(() => _pressed = null),
          onTap: () {
            HapticFeedback.selectionClick();
            setState(() => _pressed = null);
            pick();
            dock.hide();
          },
          child: SizedBox(
            width: _wide,
            height: kDuoDockHeight,
            child: Stack(alignment: Alignment.center, children: [
              AnimatedScale(
                scale: _pressed == id ? 1.16 : 1,
                alignment: Alignment.bottomCenter,
                duration: const Duration(milliseconds: 110),
                child: DuoAppIcon(id: id, name: name, size: duoDockIcon),
              ),
              if (running != null && DuoWindows.instance.of(running).length > 1)
                Positioned(
                  right: 1,
                  top: 5,
                  child: DuoCount(DuoWindows.instance.of(running).length),
                ),
              if (running != null || front)
                Positioned(
                  bottom: 4,
                  child: Container(
                      width: 4.5,
                      height: 4.5,
                      decoration: BoxDecoration(
                          color: kDuoGlassInk.withOpacity(front ? 1 : 0.35),
                          shape: BoxShape.circle)),
                ),
            ]),
          ),
        ),
      );
}

/// How many windows. Not red: nothing is waiting.
class DuoCount extends StatelessWidget {
  final int n;
  const DuoCount(this.n, {super.key});

  @override
  Widget build(BuildContext context) => Container(
        height: 17,
        constraints: const BoxConstraints(minWidth: 17),
        padding: const EdgeInsets.symmetric(horizontal: 4),
        alignment: Alignment.center,
        decoration: BoxDecoration(
            color: const Color(0xE63A3A3C),
            borderRadius: BorderRadius.circular(9)),
        child: Text('$n',
            style: const TextStyle(
                height: 1,
                color: Colors.white,
                fontSize: 11,
                fontWeight: FontWeight.w600)),
      );
}

/// The Mac's Dock has no Quit for Finder either: it always runs.
bool duoCanQuit(String id) => DuoAppsLink.instance.canQuit && id != kDuoFinder;

/// An open app's windows by name, New Window, "Hide Safari" and "Quit Safari", right above its
/// icon at [at], or [beside] it. [leave]: something was picked that shows on the
/// computer. [short]: without the windows, for the app in front.
Future<void> duoAppBubble(BuildContext context, DuoApp app, Rect at,
    {bool beside = false,
    bool short = false,
    required VoidCallback leave}) async {
  final link = DuoAppsLink.instance;
  HapticFeedback.mediumImpact();
  final windows =
      short ? <DuoCard>[] : DuoWindows.instance.of(app).take(8).toList();
  final add = DuoWindows.instance.canOpenNew &&
      (!short || DuoWindows.instance.frontNew);
  final quits = duoCanQuit(app.id);
  // Windows has no word for all of an app: it is over with its last window.
  final all = DuoWindows.instance.of(app).length;
  final quitName = !link.onWindows
      ? 'Quit ${app.name}'
      : all > 1
          ? 'Close all $all windows'
          : 'Close window';
  final hides = link.canHide;
  if (windows.isEmpty && !add && !hides && !quits) return;
  const line = Divider(height: 1, thickness: 0.6, color: Colors.white24);

  void quit() {
    link.quit(app);
    // Still there: it asks something first, such as whether to save.
    Timer(const Duration(milliseconds: 2500), () {
      final still = link.apps.where((a) => a.id == app.id).firstOrNull;
      if (still == null) return;
      leave();
      link.activate(still);
    });
  }

  Widget row(BuildContext ctx, IconData icon, String text, VoidCallback act,
          {bool red = false}) =>
      Semantics(
        button: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {
            Navigator.of(ctx).pop(act);
            if (!red) leave();
          },
          child: Container(
            height: 46,
            padding: const EdgeInsets.symmetric(horizontal: 18),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(icon,
                  size: 20,
                  color: red ? const Color(0xFFFF6961) : Colors.white70),
              const SizedBox(width: 10),
              Flexible(
                child: Text(text,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white, fontSize: 17)),
              ),
            ]),
          ),
        ),
      );

  final pick = await showGeneralDialog<VoidCallback>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Close',
    barrierColor: Colors.transparent,
    transitionDuration: const Duration(milliseconds: 160),
    transitionBuilder: (_, a, __, child) =>
        FadeTransition(opacity: a, child: child),
    pageBuilder: (ctx, _, __) => CustomSingleChildLayout(
      delegate: _AtIcon(at, beside),
      child: Material(
        type: MaterialType.transparency,
        child: DuoRailSurface(
          glass: false,
          radius: 23,
          capsule: false,
          child: IntrinsicWidth(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final w in windows)
                  row(
                      ctx,
                      w.minimized ? Icons.minimize : Icons.web_asset,
                      w.title.isEmpty ? app.name : w.title,
                      () => DuoWindows.instance.activate(w)),
                if (windows.isNotEmpty && (add || hides || quits)) line,
                if (add)
                  row(ctx, Icons.add, 'New Window',
                      () => DuoWindows.instance.openNew(app)),
                if (add && (hides || quits)) line,
                if (hides)
                  row(ctx, Icons.visibility_off_outlined, 'Hide ${app.name}',
                      () => link.hide(app)),
                if (hides && quits) line,
                if (quits) row(ctx, Icons.close, quitName, quit, red: true),
              ],
            ),
          ),
        ),
      ),
    ),
  );
  if (pick == null) return;
  HapticFeedback.selectionClick();
  pick();
}

/// Centred over the icon at [icon], or left of it, but within the screen.
class _AtIcon extends SingleChildLayoutDelegate {
  final Rect icon;
  final bool beside;
  _AtIcon(this.icon, this.beside);

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints c) =>
      BoxConstraints(maxWidth: min(280, c.maxWidth - 24));

  @override
  Offset getPositionForChild(Size size, Size child) => beside
      ? Offset(
          max(12, icon.left - child.width - 10),
          (icon.center.dy - child.height / 2)
              .clamp(12.0, max(12.0, size.height - child.height - 12)))
      : Offset(
          (icon.center.dx - child.width / 2)
              .clamp(12.0, max(12.0, size.width - child.width - 12)),
          icon.top - child.height - 8);

  @override
  bool shouldRelayout(_AtIcon old) => old.icon != icon;
}
