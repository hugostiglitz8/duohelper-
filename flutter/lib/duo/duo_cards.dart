// DuoDesk: the app switcher as on iOS. Swipe far up from the bottom and the
// computer's open windows are a row of cards, newest on the right:
//   swipe sideways   go through them
//   tap a card       bring that window forward
//   swipe a card up  close its window (politely: unsaved work still asks, on the
//                    computer); a stack asks whether to close all of them
//   swipe it down    quit the app
//   swipe up from below the cards, or tap beside them   back to where you were
//   slide left       past the newest app: the desktop's own card
// Several windows of one app are one stack, the window used last in front.
// Its other windows are fanned out to the left. Tap those, the app's name or the
// windows button under the stack and the windows spread out into a row of their
// own; so does a tap beside a small window in front, on what is behind it. In
// that row a swipe down does nothing. The round button
// below, an arrow, puts the stack back together (the owner's design). The windows button
// (duo_windows_button.dart) opens such a row at once.
// The round button at the bottom right opens the App Library on top of the apps.
// Minimized windows (the owner's design) are small, along the bottom edge of their
// app's card, and in a row of their own under the windows once those are spread
// out. A tap there makes one a card among the others, the next tap opens it. An
// app with nothing else shows the last one like any window.
// With the phone's dock on (duo_dock.dart), a long swipe up opens them too.
// The pictures come from DuoDisplay (duo_shots.dart); the app in front uses the
// picture we already have. Without either, the card shows the app's icon.

import 'dart:async';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/duo/duo_apps.dart';
import 'package:flutter_hbb/duo/duo_asks.dart';
import 'package:flutter_hbb/duo/duo_frame.dart';
import 'package:flutter_hbb/duo/duo_keyboard.dart';
import 'package:flutter_hbb/duo/duo_laptop.dart';
import 'package:flutter_hbb/duo/duo_library.dart';
import 'package:flutter_hbb/duo/duo_minimized.dart';
import 'package:flutter_hbb/duo/duo_dock.dart';
import 'package:flutter_hbb/duo/duo_rail.dart';
import 'package:flutter_hbb/duo/duo_shots.dart';
import 'package:flutter_hbb/duo/duo_window.dart';
import 'package:flutter_hbb/duo/duo_windows.dart';
import 'package:flutter_hbb/duo/duo_windows_button.dart' show DuoWindowsIcon;
import 'package:flutter_hbb/models/model.dart';

/// Opens the cards, with the windows of [app] spread out. False if the computer
/// hasn't told us its apps.
bool duoOpenCards(BuildContext context, FFI ffi, {String? app}) {
  if (!DuoAppsLink.instance.ready || duoLibraryOpen.value) return false;
  // Not [context] after the wait: a dock that asked is gone by then.
  final nav = Navigator.of(context, rootNavigator: true);
  HapticFeedback.mediumImpact();
  DuoKeyboardHooks.close?.call();
  duoCover(true); // hides our own buttons
  if (DuoWindows.instance.available) {
    // The order must not change under the finger: wait for the list, briefly.
    DuoWindows.instance.refresh().then((_) {
      if (nav.mounted && DuoAppsLink.instance.ready) {
        _showCards(nav.context, ffi, app);
      } else {
        duoCover(false);
      }
    });
  } else {
    DuoShots.instance.refresh();
    _showCards(nav.context, ffi, app);
  }
  return true;
}

void _showCards(BuildContext context, FFI ffi, String? app) {
  showGeneralDialog(
    context: context,
    barrierDismissible: false,
    barrierColor: Colors.transparent,
    transitionDuration: const Duration(milliseconds: 280),
    pageBuilder: (_, a, __) => DuoCards(ffi: ffi, opening: a, spread: app),
    transitionBuilder: (_, __, ___, child) => child,
  );
}

/// Swiping up from the bottom edge is ours while there is a dock: then it says
/// in the app switcher how to get out to the iPhone (the owner, 2026-12-24).
bool get duoLeaveHint => DuoPhoneDock.instance.leavesTwice;

/// A little home bar in the corner where a swipe up, twice, is iOS's. Not
/// "home", "exit" or "quit": those could be about the app on the computer.
class DuoLeaveHint extends StatelessWidget {
  const DuoLeaveHint({super.key});

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
        valueListenable: DuoPhoneDock.instance.leaving,
        builder: (_, soon, __) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Leave DuoDesk',
                textScaler: TextScaler.noScaling,
                style: TextStyle(
                    color: soon ? Colors.white : Colors.white70,
                    fontSize: 11.5,
                    height: 1.25,
                    fontWeight: FontWeight.w500)),
            const SizedBox(height: 7),
            Container(
              width: 56,
              height: 5,
              decoration: BoxDecoration(
                  color: soon ? Colors.white : Colors.white70,
                  borderRadius: BorderRadius.circular(2.5)),
            ),
          ],
        ),
      );
}

/// Where card number [d] from the middle sits, in card widths: the newer one
/// slides off to the right, older ones pile up on the left, as on iOS.
double duoCardX(double d) {
  if (d <= 0) return -d * 1.06;
  if (d <= 1) return -d * 0.82;
  return -0.82 - 0.3 * (1 - exp(-(d - 1) * 1.1));
}

/// A stack's other windows are held like a hand of cards: each one further back
/// is turned this much more to the left, around a point below the stack.
const double kDuoFanTurn = 0.062; // radians
const double _kFanY = 1.25; // that point, in card heights from the top

/// How far the fan with [n] sheets behind the front one sticks out.
double duoFanReach(int n, Size card) {
  final a = n * kDuoFanTurn;
  return max(0, _kFanY * card.height * sin(a) - card.width / 2 * (1 - cos(a)));
}

double duoCardScale(double d) => d <= 0 ? 1 : 1 - 0.05 * min(d, 2.5);

/// Where a swipe comes to rest, in cards from where it began: it was [dragged]
/// that far and let go at [speed] (cards per second). How far it runs on depends
/// on how long the swipe was: a short one goes to the next card however quick it
/// is, only a long one flies past many (the owner, against iOS's own switcher).
double duoCardGlide(double dragged, double speed) {
  final d = dragged.abs();
  // Taken back at the end: stays where it is.
  if (dragged * speed < 0) return dragged;
  final run = min(speed.abs() * 0.36, 0.2 + d + 1.1 * d * d);
  var to = d + run;
  if (d > 0.04 && speed.abs() > 0.9) to = max(to, 1);
  return dragged < 0 ? -to : to;
}

/// Where a swipe up is iOS's: the corner with the hint in it, up to the end of
/// its text. Anywhere else one closes the switcher (the owner, 2026-12-25).
const Size kDuoLeaveCorner = Size(130, 90);

/// Room for the windows button under a stack.
const double _kFoot = 50;

/// Whether a tap at [p] opens the windows of a stack rather than its front one,
/// whose card is [body]: on its name, on the sheets behind it, or under it. If
/// that window is only a [small] part of the card, also beside it.
bool duoOpensWindows(Offset p, Rect body,
    {required bool several, Rect? small}) {
  if (!several) return false;
  if (!body.contains(p)) return true;
  return small != null && !DuoFrame.on(small, body).inflate(6).contains(p);
}

/// The minimized windows along the bottom edge of a card of [size]: where each
/// is on the card, and how many there was no room for.
(List<Rect>, int) duoSmallOnCard(int n, Size size) {
  const gap = 7.0;
  final h = size.height * 0.15, w = h * size.width / size.height;
  final fit = max(1, ((size.width - 24 + gap) / (w + gap)).floor());
  final shown = min(n, fit);
  final x = (size.width - shown * (w + gap) + gap) / 2;
  return (
    [
      for (var i = 0; i < shown; i++)
        Rect.fromLTWH(x + i * (w + gap), size.height - h - 12, w, h)
    ],
    n - shown
  );
}

/// The same ones in their row, once the windows are spread out. All of them,
/// smaller if they have to be.
List<Rect> duoSmallRow(int n, double shape, Rect room) {
  const gap = 12.0;
  if (n == 0) return const [];
  final most = (room.width - gap * (n - 1)) / n;
  final h = min(room.height, most / shape), w = h * shape;
  final x = room.center.dx - (n * (w + gap) - gap) / 2;
  return [
    for (var i = 0; i < n; i++)
      Rect.fromLTWH(x + i * (w + gap), room.center.dy - h / 2, w, h)
  ];
}

/// The desktop's own card, right of the newest app.
const String _kDesktop = 'desktop';

/// Picked in the App Library: none of the cards.
const String _kElsewhere = 'elsewhere';

/// A card on its way out, after the row has closed up without it.
class _Leaving {
  final DuoCard card;
  final List<DuoCard> nested, small;
  final int i;
  final double at;
  final bool stack, header;
  final AnimationController lift;
  _Leaving(this.card, this.nested, this.small, this.i, this.at, this.lift,
      {required this.stack, required this.header});
}

class DuoCards extends StatefulWidget {
  final FFI ffi;
  final Animation<double> opening;
  final String? spread; // this app's windows, at once
  const DuoCards(
      {super.key, required this.ffi, required this.opening, this.spread});

  @override
  State<DuoCards> createState() => _DuoCardsState();
}

class _DuoCardsState extends State<DuoCards> with TickerProviderStateMixin {
  /// Which card is in the middle; 0 is the newest.
  late final _at = AnimationController.unbounded(vsync: this, value: 0);
  late final _lift = AnimationController.unbounded(vsync: this, value: 0);
  String? _lifting; // the card being swiped up
  String? _picked; // tapped: grows to the whole screen
  late final _grow = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 230));

  /// Where the row was when the finger came down, and how far it went since.
  double _from = 0, _dragged = 0;
  bool _leaning = false; // still resting as it opened

  /// Our own copy: the order must not change under the finger.
  late List<DuoCard> _all;

  /// The app whose windows are spread out, and how far they are: 0 = a stack.
  String? _group;
  late final _spread = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 280));

  double _groupsAt = 0; // which stack was in the middle

  /// Closed or quit here: windows by their key, apps by their id. Not shown,
  /// whether the computer is done with it or not.
  final Set<String> _gone = {};

  /// Apps whose last window was closed here: they don't stay as an empty card.
  final Set<String> _emptied = {};
  final List<_Leaving> _leaving = [];

  /// After one left: how many places the others still are from their own.
  final Map<String, double> _off = {};
  late final _closeUp = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 320));

  /// The stack whose front window left: the next one comes to the front.
  String? _next;
  late final _nextUp = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 320));

  /// Minimized windows that were tapped: cards among the others.
  final Set<String> _raised = {};
  String? _rising; // the last one, on its way up from its place in the row
  Rect _riseFrom = Rect.zero;
  late final _rise = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 340));
  final Map<String, Rect> _smallAt = {}; // as last drawn

  /// Where the row is heading, and whether a finger holds it.
  double _goal = 0;
  bool _held = false;
  ui.Image? _now;
  String? _front; // the card [_now] is of
  Rect? _small; // where its window is in that picture, if it is a small one

  DuoAppsLink get link => DuoAppsLink.instance;
  DuoWindows get windows => DuoWindows.instance;

  @override
  void initState() {
    super.initState();
    _all = windows.cards(link.apps);
    final f = _all.indexWhere((c) => c.app.id == link.front);
    if (f > 0) _all.insert(0, _all.removeAt(f));
    if (f >= 0) _front = _all.first.key;
    if (widget.spread != null && _of(widget.spread!).length > 1) {
      _group = widget.spread;
      _spread.value = 1;
      _groupsAt = max(0, _stacks.indexWhere((c) => c.app.id == _group)) * 1.0;
    }
    try {
      _now = widget.ffi.imageModel.image?.clone();
    } catch (_) {} // no picture yet
    if (DuoFrame.instance.known) _small = DuoFrame.instance.at;
    link.addListener(_changed);
    windows.addListener(_changed);
    DuoAsks.instance.onShow = _saves;
    DuoShots.instance.refreshDesktop();
    _lean();
  }

  /// iOS leans towards the app before this one.
  void _lean() {
    if (_shown.length < 2) return;
    _leaning = true;
    _at.animateTo(0.35,
        duration: const Duration(milliseconds: 420),
        curve: Curves.easeOutCubic);
  }

  @override
  void dispose() {
    link.removeListener(_changed);
    windows.removeListener(_changed);
    if (DuoAsks.instance.onShow == _saves) DuoAsks.instance.onShow = null;
    WidgetsBinding.instance.addPostFrameCallback((_) => duoCover(false));
    _now?.dispose();
    _at.dispose();
    _lift.dispose();
    _grow.dispose();
    _spread.dispose();
    _closeUp.dispose();
    _nextUp.dispose();
    _rise.dispose();
    for (final l in _leaving) {
      l.lift.dispose();
    }
    super.dispose();
  }

  void _changed() {
    if (!mounted) return;
    if (!link.ready) {
      // Disconnected, or nothing open.
      link.removeListener(_changed);
      windows.removeListener(_changed);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final route = mounted ? ModalRoute.of(context) : null;
        if (route != null && route.isActive) {
          Navigator.of(context).removeRoute(route);
        }
      });
      WidgetsBinding.instance.scheduleFrame();
      return;
    }
    final now = windows.cards(link.apps);
    final open = {for (final c in now) c.key, for (final c in now) c.app.id};
    setState(() {
      _all.removeWhere((c) => !now.any((b) => b.key == c.key));
      _gone.removeWhere((k) => !open.contains(k));
      for (final c in now) {
        if (!_all.any((b) => b.key == c.key)) _all.add(c);
      }
    });
    _emptyRow();
    // Not again and again while it is on its way: every picture that comes in
    // gets here, and each time it would start anew.
    if (!_held && (_at.isAnimating ? _goal : _at.value) > _last) {
      _rest(_last, _at.velocity);
    }
  }

  /// The last of a spread out stack has left: back to the apps (the owner), also
  /// from the windows button. If minimized ones are left, the first comes up.
  void _emptyRow() {
    final g = _group;
    if (g == null || _picked != null) return;
    final all = _of(g);
    if (all.isNotEmpty) {
      if (!all.any((c) => !c.minimized || _raised.contains(c.key))) {
        _raise(all.first);
      }
      return;
    }
    if (_spread.status == AnimationStatus.reverse) return; // on its way
    // At once, while the last one still flies off.
    _groupsAt = _groupsAt.clamp(-1.0, max(-1.0, _stacks.length - 1.0));
    _toStacks();
  }

  bool _here(DuoCard c) =>
      !_gone.contains(c.key) &&
      !_gone.contains(c.app.id) &&
      !(c.n == 0 && _emptied.contains(c.app.id));

  List<DuoCard> _of(String app) => [
        for (final c in _all)
          if (c.app.id == app && _here(c)) c
      ];

  /// Those of them that are cards.
  List<DuoCard> _big(String app) {
    final all = _of(app);
    final big = [
      for (final c in all)
        if (!c.minimized || _raised.contains(c.key)) c
    ];
    return big.isEmpty ? all.take(1).toList() : big;
  }

  /// And those that are small.
  List<DuoCard> _minimized(String app) {
    final big = _big(app);
    return [
      for (final c in _of(app))
        if (!big.contains(c)) c
    ];
  }

  /// A minimized one grows and takes the middle of the row.
  void _raise(DuoCard c) {
    final g = _group;
    if (g == null || _picked != null) return;
    final row = _big(g);
    final i = _at.value.round().clamp(0, row.length - 1);
    setState(() {
      _raised.addAll([
        for (final b in row)
          if (b.minimized) b.key
      ]);
      if (!row.contains(c)) {
        _raised.add(c.key);
        _all.remove(c);
        _all.insert(_all.indexOf(row[i]), c);
        _slide(_shown, i + 1, -1);
      }
      _rising = c.key;
      _riseFrom = _smallAt[c.key] ?? Rect.zero;
    });
    if (_riseFrom.isEmpty) {
      _rise.value = 1;
    } else {
      _rise.forward(from: 0);
    }
    _leaning = false;
    _rest(i.toDouble(), 0);
  }

  /// One card per app: the window it used last.
  List<DuoCard> get _stacks {
    final seen = <String>{};
    return [
      for (final c in _all)
        if (_here(c) && seen.add(c.app.id)) c
    ];
  }

  /// What is in the row now.
  List<DuoCard> get _shown {
    final g = _group;
    return g == null ? _stacks : _big(g);
  }

  /// A card in the row: a stack goes by its app, whichever window is in front.
  String _key(DuoCard c) => _group == null ? c.app.id : c.key;

  void _spreadOut(DuoCard c) {
    HapticFeedback.mediumImpact();
    _at.stop();
    _groupsAt = _at.value;
    setState(() => _group = c.app.id);
    _at.value = 0;
    _spread.forward(from: 0);
    _lean();
  }

  void _stackUp() {
    if (_picked != null || _spread.status == AnimationStatus.reverse) return;
    HapticFeedback.selectionClick();
    _toStacks();
  }

  void _toStacks() {
    _spread.reverse().whenComplete(() {
      if (!mounted) return;
      setState(() {
        _group = null;
        _raised.clear();
      });
      _at.value = _groupsAt.clamp(_first, _last).toDouble();
    });
  }

  void _close() => Navigator.of(context).pop();

  void _pick(DuoCard a) {
    if (_picked != null) return;
    HapticFeedback.selectionClick();
    windows.activate(a);
    setState(() => _picked = _key(a));
    _closeWhen(() => windows.showsNow(a));
  }

  /// Grown to the whole screen it stays until the computer is there too: under
  /// it the old window, or the desktop on the way, would flash by (the owner).
  Future<void> _closeWhen(bool Function() there) async {
    final since = Stopwatch()..start();
    await _grow.forward().orCancel.catchError((_) {});
    if (!windows.sample) {
      while (mounted && !there() && since.elapsedMilliseconds < 1200) {
        await Future.delayed(const Duration(milliseconds: 30));
      }
      // The word travels faster than the picture.
      await Future.delayed(const Duration(milliseconds: 120));
    }
    if (mounted) _close();
  }

  void _pickDesktop() {
    if (_picked != null) return;
    duoShowDesktop(widget.ffi, only: true);
    setState(() => _picked = _kDesktop);
    // The computer doesn't say when it is done; it takes about 0.1 s there.
    final since = Stopwatch()..start();
    _closeWhen(() => since.elapsedMilliseconds > 300);
  }

  /// The row's ends. The desktop is only beside the apps.
  double get _first => _group == null ? -1 : 0;
  double get _last => max(_first, _shown.length - 1.0);

  /// Lets the row run on and come to rest. [speed] in cards per second.
  void _settle(double speed) {
    final from = _leaning ? 0.0 : _from;
    _leaning = false;
    _rest(from + duoCardGlide(_dragged, speed), speed);
  }

  void _rest(double to, double speed) {
    final x = _at.value;
    to = to.roundToDouble().clamp(_first, _last);
    // Softly, and never so fast that it would run past and come back.
    const k = 80.0;
    _goal = to;
    final most = sqrt(k) * (to - x).abs();
    _at.animateWith(SpringSimulation(
        SpringDescription(mass: 1, stiffness: k, damping: 2 * sqrt(k)),
        x,
        to,
        speed.clamp(-most, most)));
  }

  /// What a swipe up does: close the window. One without any is quit.
  bool _canClose(DuoCard a) =>
      a.n == 0 ? link.canQuit && a.app.id != kDuoFinder : windows.available;

  /// Down: quit. Not from a row of windows, that would take them all along.
  bool _canQuit(DuoCard a) =>
      _group == null && link.canQuit && a.app.id != kDuoFinder;

  void _dropLift(DuoCard a, double speed, double height) {
    final up = _lift.value > 0;
    final far = _lift.value.abs() > height * 0.28 ||
        (up ? speed : -speed) > 700 && _lift.value.abs() > 8;
    final several = up && _group == null && _of(a.app.id).length > 1;
    if (far && !several && (up ? _canClose(a) : _canQuit(a))) {
      _leave(a, speed, height, quit: !up || a.n == 0);
      return;
    }
    if (far && several && _canClose(a)) {
      HapticFeedback.mediumImpact();
      // It waits halfway for the answer (the owner).
      _liftTo(height * 0.42, 0);
      _askAll(a, height);
      return;
    }
    _dropBack(speed);
  }

  TickerFuture _liftTo(double to, double speed) =>
      _lift.animateWith(SpringSimulation(
          const SpringDescription(mass: 1, stiffness: 220, damping: 28),
          _lift.value,
          to,
          speed));

  void _dropBack(double speed) => _liftTo(0, speed).whenComplete(() {
        if (mounted) setState(() => _lifting = null);
      });

  /// A whole stack was swiped up (the owner).
  Future<void> _askAll(DuoCard a, double height) async {
    final n = _of(a.app.id).length;
    final all = await showCupertinoDialog<bool>(
      context: context,
      barrierDismissible: true,
      builder: (c) => CupertinoTheme(
        data: const CupertinoThemeData(brightness: Brightness.dark),
        child: CupertinoAlertDialog(
          title: const Text('Are you sure you want to close all windows?'),
          content: Text('${a.app.name} has $n open.'),
          actions: [
            CupertinoDialogAction(
                isDefaultAction: true,
                onPressed: () => Navigator.of(c).pop(),
                child: const Text('Cancel')),
            CupertinoDialogAction(
                isDestructiveAction: true,
                onPressed: () => Navigator.of(c).pop(true),
                child: const Text('Close All')),
          ],
        ),
      ),
    );
    if (!mounted) return;
    if (all != true || _picked != null || _group != null) return _dropBack(0);
    // It may have changed meanwhile.
    final now = _stacks.where((c) => c.app.id == a.app.id).firstOrNull;
    if (now == null) return _dropBack(0);
    _leave(now, 900, height, quit: now.n == 0, everything: true);
  }

  /// It flies off, and the row closes up behind it at once. [everything]: with
  /// all windows of its app.
  void _leave(DuoCard a, double speed, double height,
      {required bool quit, bool everything = false}) {
    HapticFeedback.mediumImpact();
    final row = _shown, all = _of(a.app.id);
    final i = max(0, row.indexWhere((c) => c.key == a.key));
    final stays = _group == null && !quit && !everything && all.length > 1;
    final l = _Leaving(
        a,
        stays || _group != null ? [a] : _big(a.app.id),
        stays || _group != null ? const [] : _minimized(a.app.id),
        i,
        _at.value - _offset(a),
        AnimationController.unbounded(vsync: this, value: _lift.value),
        stack: _group == null,
        header: !stays);
    final gone = quit
        ? [a.app.id]
        : everything
            ? [for (final c in all) c.key]
            : [a.key];
    setState(() {
      _leaving.add(l);
      _lifting = null;
      _leaning = false;
      if (stays) {
        // The next window takes its place in the row.
        _all.remove(all[1]);
        _all.insert(_all.indexOf(a), all[1]);
        _next = a.app.id;
      } else {
        _slide(row, i + 1, 1);
      }
      if (!quit && all.length == gone.length) _emptied.add(a.app.id);
      _gone.addAll(gone);
    });
    _lift.value = 0; // stops it, too
    if (stays) _nextUp.forward(from: 0);
    _rest(_at.value, 0);
    if (quit) {
      link.quit(a.app);
    } else {
      (everything ? all : [a]).forEach(windows.close);
    }
    _emptyRow();
    final to = l.lift.value > 0 ? height * 1.7 : -height * 1.7;
    l.lift
        .animateWith(SpringSimulation(
            const SpringDescription(mass: 1, stiffness: 120, damping: 22),
            l.lift.value,
            to,
            speed))
        .whenComplete(() {
      if (!mounted) return;
      setState(() => _leaving.remove(l));
      l.lift.dispose();
      _emptyRow();
    });
    // One that stays (unsaved work) comes back, where it was. Not while it asks
    // about that (duo_asks.dart).
    void back() {
      if (!mounted || !gone.any(_gone.contains)) return;
      if (DuoAsks.instance.waitsFor(a.app.id)) {
        Timer(const Duration(milliseconds: 200), back);
        return;
      }
      final before = _shown;
      setState(() {
        _gone.removeAll(gone);
        final now = _shown;
        final k = now.indexWhere((c) => !before.any((b) => _key(b) == _key(c)));
        if (k >= 0) _slide(now, k + 1, -1);
      });
    }

    Timer(const Duration(milliseconds: 2500), back);
  }

  /// "Save" was picked: its panel is on the computer.
  void _saves(String app) {
    if (!mounted || _picked != null) return;
    setState(() => _picked = _kElsewhere);
    _grow.forward().whenComplete(() {
      if (mounted) _close();
    });
  }

  /// Those of [row] from place [from] on start [by] places away, and slide.
  void _slide(List<DuoCard> row, int from, double by) {
    final now = {
      for (final (i, c) in row.indexed)
        _key(c): _offset(c) + (i < from ? 0 : by)
    };
    _off
      ..clear()
      ..addAll(now);
    _closeUp.forward(from: 0);
  }

  double _offset(DuoCard c) =>
      (_off[_key(c)] ?? 0) *
      (1 - Curves.easeInOutCubic.transform(_closeUp.value));

  // A swipe up that began below the cards.
  Offset _downAt = Offset.zero; // a drag only begins some way from it
  double? _leaveBy;
  bool _corner = false; // it began where the second one leaves DuoDesk

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final screen = mq.size;
    final right =
        duoFullScreen || mq.padding.right < 40 ? 0.0 : mq.padding.right;
    // In laptop mode the cards stay above the fold, where the desktop is; the
    // whole screen still swipes them.
    final split = duoLaptop.value;
    final area = Size(screen.width - right, split?.top ?? screen.height);
    // A card has the shape of the desktop.
    final shape = area.width / area.height;
    var h = area.height * 0.66;
    var w = h * shape;
    if (w > area.width * 0.62) {
      w = area.width * 0.62;
      h = w / shape;
    }
    final middle = Offset(area.width / 2, area.height / 2);
    // Under the spread out windows, above the round button: the minimized ones.
    // The cards move up for them, as far as their names allow.
    final floor = split != null
        ? area.height
        : area.height - max(18.0, mq.padding.bottom + 6) - 54;
    final under = floor - (middle.dy + h / 2);
    final shift =
        (84 + 28 - under).clamp(0.0, max(0.0, middle.dy - h / 2 - 52));
    final room = Rect.fromLTRB(
        16, floor - under - shift + 14, area.width - 16, floor - 14);
    return Material(
      type: MaterialType.transparency,
      child: AnimatedBuilder(
        animation: Listenable.merge([
          _at,
          _spread,
          _lift,
          _grow,
          _closeUp,
          _nextUp,
          _rise,
          for (final l in _leaving) l.lift,
          widget.opening,
          DuoShots.instance,
          DuoMinimized.instance
        ]),
        builder: (_, __) {
          final t = Curves.easeOutCubic.transform(widget.opening.value);
          final g = Curves.easeOutCubic.transform(_grow.value);
          final apps = _shown;
          final s = Curves.easeOutCubic.transform(_spread.value);
          final stacks = _group == null ? const <DuoCard>[] : _stacks;
          final from = stacks.indexWhere((c) => c.app.id == _group);
          final small =
              _group == null ? const <DuoCard>[] : _minimized(_group!);
          final rise = Curves.easeInOutCubic.transform(_rise.value);
          final open = middle.translate(
              0,
              -shift *
                  s *
                  (small.isNotEmpty
                      ? 1
                      : _rise.isAnimating
                          ? 1 - rise
                          : 0));
          return Listener(
            onPointerDown: (e) => _downAt = e.localPosition,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _close,
              onHorizontalDragCancel: () => _held = false,
              onHorizontalDragStart: (_) {
                _held = true;
                _at.stop();
                _from = _at.value;
                _dragged = 0;
              },
              onHorizontalDragUpdate: (d) {
                final out = _at.value < _first || _at.value > _last;
                final by = d.delta.dx / (w * 0.82) * (out ? 0.4 : 1);
                _dragged += by;
                _at.value += by;
              },
              onHorizontalDragEnd: (d) {
                _held = false;
                _settle(d.velocity.pixelsPerSecond.dx / (w * 0.82));
              },
              onVerticalDragStart: (d) {
                _corner = duoLeaveHint &&
                    _downAt.dy > screen.height - kDuoLeaveCorner.height &&
                    _downAt.dx < kDuoLeaveCorner.width;
                _leaveBy = _corner || _downAt.dy > middle.dy + h / 2 ? 0 : null;
              },
              onVerticalDragUpdate: (d) {
                if (_leaveBy != null) _leaveBy = _leaveBy! - d.delta.dy;
              },
              onVerticalDragEnd: (d) {
                final by = _leaveBy ?? 0, v = d.velocity.pixelsPerSecond.dy;
                if (_picked != null || v > 100) return;
                if (by > 60 || by > 12 && v < -300) {
                  if (_corner) return DuoPhoneDock.instance.cornerSwiped();
                  HapticFeedback.selectionClick();
                  _close();
                }
              },
              child: Stack(clipBehavior: Clip.none, children: [
                Positioned.fill(
                  child: BackdropFilter(
                    filter: ui.ImageFilter.blur(
                        sigmaX: 36 * t * (1 - g) + 0.01,
                        sigmaY: 36 * t * (1 - g) + 0.01),
                    child: Container(
                        color: Color.fromRGBO(12, 14, 20, 0.5 * t * (1 - g))),
                  ),
                ),
                // The other apps make room for a stack that spreads out.
                if (_group != null && s < 1)
                  for (var i = stacks.length - 1; i >= 0; i--)
                    if (i != from && (i - _groupsAt).abs() < 5)
                      _card(stacks[i], i, middle, Size(w, h), area, t, g,
                          at: _groupsAt, show: 1 - s, stack: true),
                // Oldest first, so newer cards lie on top.
                for (var i = apps.length - 1; i >= 0; i--)
                  if ((i - _at.value).abs() < 5)
                    _card(apps[i], i, _group == null ? middle : open,
                        Size(w, h), area, t, g,
                        at: _at.value - _offset(apps[i]),
                        stack: _group == null,
                        // Out of the stack, wherever that was.
                        x0: _group == null || from < 0
                            ? null
                            : middle.dx + duoCardX(from - _groupsAt) * w,
                        out: s),
                if (_group != null)
                  ..._smallOnes(
                      small,
                      Rect.fromCenter(
                          center: Offset(
                              from < 0
                                  ? middle.dx
                                  : middle.dx + duoCardX(from - _groupsAt) * w,
                              middle.dy),
                          width: w,
                          height: h),
                      room,
                      s,
                      t * (1 - g)),
                for (final l in _leaving)
                  _card(l.card, l.i, l.stack ? middle : open, Size(w, h), area,
                      t, g,
                      at: l.at, stack: l.stack, leaving: l),
                if (_group == null)
                  _desktopCard(middle, Size(w, h), area, t, g),
                if (duoLeaveHint)
                  Positioned(
                    left: 22,
                    bottom: 8,
                    child: IgnorePointer(
                      child: Opacity(
                        opacity: (t * (1 - g)).clamp(0, 1),
                        child: const DuoLeaveHint(),
                      ),
                    ),
                  ),
                // Back from the windows in the middle, the App Library at the
                // right; never both (the owner).
                for (final back in const [true, false])
                  if (back ? _group != null : DuoLibrary.instance.available)
                    Positioned(
                      left: back ? area.width / 2 - 27 : null,
                      right: back ? null : right + 22,
                      top: split == null ? null : split.bottom + 24,
                      bottom: split == null
                          ? max(18.0, mq.padding.bottom + 6)
                          : null,
                      child: _round(
                          back: back,
                          show: t *
                              (1 - g) *
                              (back
                                  ? s
                                  : _group == null
                                      ? 1
                                      : 1 - s)),
                    ),
              ]),
            ),
          );
        },
      ),
    );
  }

  /// The minimized windows of a stack that is spread out ([s]) or being so: from
  /// the bottom edge of its [card] to their row.
  List<Widget> _smallOnes(
      List<DuoCard> all, Rect card, Rect room, double s, double show) {
    _smallAt.clear();
    if (all.isEmpty || room.height < 20) return const [];
    final (on, _) = duoSmallOnCard(all.length, card.size);
    final row = duoSmallRow(all.length, card.width / card.height, room);
    return [
      for (final (i, c) in all.indexed)
        Positioned.fromRect(
          key: ValueKey('small ${c.key}'),
          rect: _smallAt[c.key] = Rect.lerp(
              on[min(i, on.length - 1)].shift(card.topLeft), row[i], s)!,
          child: Opacity(
            opacity: (show * (i < on.length ? 1 : s)).clamp(0, 1),
            child: Semantics(
              label: 'Minimized: ${c.title.isEmpty ? c.app.name : c.title}',
              button: true,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  HapticFeedback.selectionClick();
                  _raise(c);
                },
                child: _smallSheet(c),
              ),
            ),
          ),
        ),
    ];
  }

  /// [more]: so many others there was no room for.
  Widget _smallSheet(DuoCard c, {int more = 0}) {
    final shot = windows.shot(c);
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: const Color(0xFF34373F),
        borderRadius: BorderRadius.circular(8),
        boxShadow: const [
          BoxShadow(color: Colors.black54, blurRadius: 8, offset: Offset(0, 2))
        ],
      ),
      foregroundDecoration: BoxDecoration(
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: Colors.white54, width: 0.8)),
      child: Stack(fit: StackFit.expand, children: [
        if (shot != null)
          Image.memory(shot.jpg,
              fit: BoxFit.cover,
              alignment: Alignment.topCenter,
              gaplessPlayback: true,
              filterQuality: FilterQuality.medium)
        else
          Center(child: _icon(c.app, 24)),
        if (more > 0)
          Container(
            color: Colors.black54,
            alignment: Alignment.center,
            child: Text('+$more',
                textScaler: TextScaler.noScaling,
                style: const TextStyle(
                    color: Colors.white,
                    fontSize: 15,
                    fontWeight: FontWeight.w600)),
          ),
      ]),
    );
  }

  /// On top of the cards: closed again, they are still there.
  void _openLibrary() => duoOpenLibrary(context, opened: () {
        if (!mounted || _picked != null) return;
        setState(() => _picked = _kElsewhere);
        _grow.forward().whenComplete(() {
          if (mounted) _close();
        });
      });

  /// [back]: the windows into their stack again. Else the App Library.
  Widget _round({required bool back, required double show}) => IgnorePointer(
        ignoring: show < 0.5,
        child: Opacity(
          opacity: show.clamp(0, 1),
          child: Semantics(
            label: back ? 'Back to the apps' : 'App Library',
            button: true,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: back ? _stackUp : _openLibrary,
              child: Container(
                width: 54,
                height: 54,
                decoration: BoxDecoration(
                    color: Colors.white.withOpacity(0.18),
                    shape: BoxShape.circle),
                child: IconTheme(
                  data: const IconThemeData(color: Colors.white),
                  child: back
                      ? const Padding(
                          padding: EdgeInsets.only(right: 3),
                          child: Icon(Icons.arrow_back_ios_new, size: 24))
                      : const Center(child: DuoLauncherIcon(size: 27)),
                ),
              ),
            ),
          ),
        ),
      );

  /// Right of the newest app, out of sight until the row slides left.
  Widget _desktopCard(Offset middle, Size size, Size area, double t, double g) {
    final d = -1 - _at.value;
    final picked = _picked == _kDesktop;
    var x = middle.dx + duoCardX(d) * size.width;
    if (!picked && x - size.width / 2 > area.width + 40) {
      return const SizedBox.shrink();
    }
    var scale = 1.0, y = middle.dy, fade = t;
    if (picked) {
      scale = ui.lerpDouble(1, area.width / size.width, g)!;
      x = ui.lerpDouble(x, area.width / 2, g)!;
      y = ui.lerpDouble(y, area.height / 2, g)!;
    } else if (_picked != null) {
      fade *= 1 - g;
    }
    const header = 44.0;
    final shot = DuoShots.instance.all[_kDesktop];
    return Positioned(
      left: x - size.width / 2,
      top: y - size.height / 2 - header,
      width: size.width,
      height: size.height + header,
      child: Opacity(
        opacity: fade.clamp(0, 1),
        child: Transform.scale(
          scale: scale,
          alignment: Alignment(0, header / (size.height + header)),
          child: Semantics(
            label: 'Desktop',
            button: true,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _pickDesktop,
              child: Column(children: [
                SizedBox(
                  height: header,
                  child: Opacity(
                    opacity: picked ? 1 - g : 1,
                    child: const Row(children: [
                      SizedBox(width: 12),
                      Icon(Icons.desktop_mac_outlined,
                          color: Colors.white, size: 24),
                      SizedBox(width: 9),
                      Text('Desktop',
                          style: TextStyle(
                              color: Colors.white,
                              fontSize: 16,
                              fontWeight: FontWeight.w600)),
                    ]),
                  ),
                ),
                Expanded(
                  child: Container(
                    clipBehavior: Clip.antiAlias,
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [Color(0xFF35507A), Color(0xFF6A4A7C)]),
                      borderRadius:
                          BorderRadius.circular(26.0 * (picked ? 1 - g : 1)),
                      boxShadow: const [
                        BoxShadow(
                            color: Colors.black54,
                            blurRadius: 24,
                            offset: Offset(0, 6))
                      ],
                    ),
                    child: SizedBox.expand(
                      child: shot == null
                          ? const Icon(Icons.desktop_mac_outlined,
                              color: Colors.white70, size: 64)
                          : Image.memory(shot.jpg,
                              fit: BoxFit.cover,
                              gaplessPlayback: true,
                              filterQuality: FilterQuality.medium),
                    ),
                  ),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }

  /// [stack]: stands for all of its app's windows. [x0], [out]: where its stack
  /// was, and how far it has come from there.
  Widget _card(
      DuoCard a, int i, Offset middle, Size size, Size area, double t, double g,
      {required double at,
      required bool stack,
      double show = 1,
      double? x0,
      double out = 1,
      _Leaving? leaving}) {
    final d = i - at;
    final key = stack ? a.app.id : a.key;
    final picked = key == _picked;
    final nested =
        leaving?.nested ?? (stack ? _big(a.app.id) : const <DuoCard>[]);
    final small =
        leaving?.small ?? (stack ? _minimized(a.app.id) : const <DuoCard>[]);
    final count = nested.length + small.length;
    final (tiles, more) = duoSmallOnCard(small.length, size);
    // Opening: the app in front shrinks from the whole screen into its card.
    final from = i == 0 ? area.width / size.width : 1.0;
    var scale = ui.lerpDouble(from, duoCardScale(d), t)!;
    var x = middle.dx + duoCardX(d) * size.width * t;
    var y = ui.lerpDouble(area.height / 2, middle.dy, i == 0 ? t : 1)!;
    var fade = (i == 0 ? 1.0 : t) * show;
    if (x0 != null) {
      x = ui.lerpDouble(x0, x, out)!;
      scale = ui.lerpDouble(1 - 0.05 * min(i, 3), scale, out)!;
      if (i > 2) fade *= out;
    }
    // A minimized one on its way to its place in the row.
    final rise = !stack && key == _rising && _rise.value < 1
        ? Curves.easeInOutCubic.transform(_rise.value)
        : 1.0;
    if (rise < 1) {
      scale = ui.lerpDouble(_riseFrom.width / size.width, scale, rise)!;
      x = ui.lerpDouble(_riseFrom.center.dx, x, rise)!;
      y = ui.lerpDouble(_riseFrom.center.dy, y, rise)!;
    }
    if (_picked != null) {
      if (picked) {
        scale = ui.lerpDouble(scale, area.width / size.width, g)!;
        x = ui.lerpDouble(x, area.width / 2, g)!;
        y = ui.lerpDouble(y, area.height / 2, g)!;
        // Then it clears, and the app itself is there.
        fade = g >= 1 ? t : 1;
      } else {
        fade *= 1 - g;
      }
    }
    final lift = leaving?.lift.value ?? (_lifting == key ? _lift.value : 0.0);
    // Its front window has just left: every other one moves up a place.
    final up = stack && leaving == null && _next == key
        ? 1 - Curves.easeOutCubic.transform(_nextUp.value)
        : 0.0;
    final radius = 26.0 * (picked ? 1 - g : 1);
    const header = 44.0;
    final behind = max(0, min(2, nested.length - 1));
    final fan = behind > 0 ? duoFanReach(behind, size) : 0.0;
    // The windows button goes under a stack.
    final foot = stack && count > 1 ? _kFoot : 0.0;
    final boxW = size.width + fan, boxH = size.height + header + foot;
    final body = Rect.fromLTWH(fan, header, size.width, size.height);
    // Coming out of the fan, the windows turn upright.
    final turn = x0 == null ? 0.0 : -kDuoFanTurn * min(i, 2) * (1 - out);
    // Several of one app: their titles tell them apart.
    final name = stack || a.title.isEmpty ? a.app.name : a.title;
    final canLift = _canClose(a) || _canQuit(a);
    return Positioned(
      left: x - size.width / 2 - fan,
      top: y - size.height / 2 - header - lift,
      width: boxW,
      height: boxH,
      child: IgnorePointer(
        ignoring: leaving != null,
        child: Opacity(
          opacity: fade.clamp(0, 1),
          child: Transform.scale(
            scale: scale,
            alignment: Alignment(fan / boxW, body.center.dy * 2 / boxH - 1),
            child: _turned(
                turn,
                size,
                header,
                Semantics(
                  label: count > 1 ? '$name, $count windows' : name,
                  button: true,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTapUp: (e) => tiles.any((r) => r
                                .inflate(4)
                                .shift(body.topLeft)
                                .contains(e.localPosition)) ||
                            duoOpensWindows(e.localPosition, body,
                                several: foot > 0,
                                small:
                                    a.key == _front && i == 0 ? _small : null)
                        ? _spreadOut(a)
                        : _pick(a),
                    // Older helpers can do neither, so its card stays put.
                    onVerticalDragStart: !canLift
                        ? null
                        : (_) {
                            _lift.stop();
                            _lift.value = 0;
                            setState(() => _lifting = key);
                          },
                    onVerticalDragUpdate: !canLift
                        ? null
                        : (e) => _lift.value = (_lift.value - e.delta.dy).clamp(
                            _canQuit(a) ? -2000.0 : -20.0,
                            _canClose(a) ? 2000.0 : 20.0),
                    onVerticalDragEnd: !canLift
                        ? null
                        : (e) => _dropLift(
                            a, -e.velocity.pixelsPerSecond.dy, size.height),
                    child: Padding(
                        padding: EdgeInsets.only(left: fan),
                        child: Column(children: [
                          SizedBox(
                            height: header,
                            child: Opacity(
                              // Further back only their edges show: no room for a name.
                              opacity: picked
                                  ? 1 - g
                                  : leaving?.header == false
                                      ? 0
                                      : t *
                                          rise *
                                          ((1.6 - d) / 0.4).clamp(0.0, 1.0),
                              child: Row(children: [
                                const SizedBox(width: 10),
                                _icon(a.app, 28),
                                const SizedBox(width: 8),
                                Flexible(
                                  child: Text(name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 16,
                                          fontWeight: FontWeight.w600)),
                                ),
                                if (count > 1) ...[
                                  const SizedBox(width: 8),
                                  _count(count),
                                ],
                              ]),
                            ),
                          ),
                          Expanded(
                            child: Stack(clipBehavior: Clip.none, children: [
                              for (final k in const [2, 1])
                                if (nested.length > k)
                                  Positioned.fill(
                                    child: Transform.rotate(
                                      angle: -kDuoFanTurn * (k + up) * t,
                                      alignment:
                                          const Alignment(0, _kFanY * 2 - 1),
                                      child: Opacity(
                                        opacity: picked
                                            ? 1 - g
                                            : k == 2
                                                ? 1 - up
                                                : 1,
                                        child: _sheet(nested[k], i, radius,
                                            shade: 0.14 * k),
                                      ),
                                    ),
                                  ),
                              Positioned.fill(
                                child: Transform.rotate(
                                  angle: -kDuoFanTurn * up,
                                  alignment: const Alignment(0, _kFanY * 2 - 1),
                                  child: _sheet(a, i, radius),
                                ),
                              ),
                              for (final (k, r) in tiles.indexed)
                                Positioned.fromRect(
                                  rect: r,
                                  child: Opacity(
                                    opacity: picked ? 1 - g : t,
                                    child: _smallSheet(small[k],
                                        more: k == tiles.length - 1 && more > 0
                                            ? more + 1
                                            : 0),
                                  ),
                                ),
                            ]),
                          ),
                          if (foot > 0)
                            SizedBox(
                              height: foot,
                              child: Opacity(
                                opacity: picked
                                    ? 1 - g
                                    : t * ((1.6 - d) / 0.4).clamp(0.0, 1.0),
                                child: Align(
                                    alignment: Alignment.bottomCenter,
                                    child: _windowsButton(a, count)),
                              ),
                            ),
                        ])),
                  ),
                )),
          ),
        ),
      ),
    );
  }

  /// The one from the side rail, for this app.
  Widget _windowsButton(DuoCard a, int n) => Semantics(
        label: 'Windows of ${a.app.name}',
        button: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => _spreadOut(a),
          child: Container(
            width: 58,
            height: _kFoot - 8,
            decoration: BoxDecoration(
                color: Colors.white.withOpacity(0.18),
                borderRadius: BorderRadius.circular(_kFoot / 2)),
            child: IconTheme(
              data: const IconThemeData(color: Colors.white),
              child: Center(child: DuoWindowsIcon(count: n)),
            ),
          ),
        ),
      );

  /// Turned around the point the fan turns around. Only while it moves.
  Widget _turned(double angle, Size card, double header, Widget child) =>
      Transform.rotate(
          angle: angle,
          alignment: Alignment(0,
              (header + card.height * _kFanY) * 2 / (card.height + header) - 1),
          child: child);

  /// [shade]: darker, further back in its stack.
  Widget _sheet(DuoCard c, int i, double radius, {double shade = 0}) =>
      Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: const Color(0xFF24262C),
          borderRadius: BorderRadius.circular(radius),
          boxShadow: const [
            BoxShadow(
                color: Colors.black54, blurRadius: 24, offset: Offset(0, 6))
          ],
        ),
        foregroundDecoration: shade == 0
            ? null
            : BoxDecoration(
                color: Colors.black.withOpacity(shade),
                borderRadius: BorderRadius.circular(radius),
                border: Border.all(color: Colors.white24, width: 0.7)),
        child: SizedBox.expand(child: _picture(c, i)),
      );

  Widget _count(int n) => Container(
        height: 20,
        constraints: const BoxConstraints(minWidth: 20),
        padding: const EdgeInsets.symmetric(horizontal: 6),
        alignment: Alignment.center,
        decoration: BoxDecoration(
            color: Colors.white24, borderRadius: BorderRadius.circular(10)),
        child: Text('$n',
            style: const TextStyle(
                height: 1,
                color: Colors.white,
                fontSize: 12,
                fontWeight: FontWeight.w600)),
      );

  Widget _icon(DuoApp a, double size) =>
      DuoAppIcon(id: a.id, name: a.name, size: size);

  Widget _picture(DuoCard a, int i) {
    // The whole desktop, exactly as it is on the screen behind us.
    final now = _now;
    if (a.key == _front &&
        !a.minimized &&
        _picked == null &&
        i == 0 &&
        now != null) {
      return RawImage(image: now, fit: BoxFit.fill);
    }
    final shot = windows.shot(a);
    if (shot != null) {
      return Image.memory(shot.jpg,
          fit: BoxFit.cover,
          alignment: Alignment.topCenter,
          gaplessPlayback: true,
          filterQuality: FilterQuality.medium);
    }
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFF3A3D46), Color(0xFF202229)]),
      ),
      child: Center(child: _icon(a.app, 72)),
    );
  }
}
