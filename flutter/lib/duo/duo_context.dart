// DuoDesk: right-click menus on the phone. The Mac's own are too small for a
// finger (the owner), so DuoDisplay reads the one a right click opened (feature
// "context") and it comes up here with big rows, as the menu pill's do:
//   hold, keep holding, slide to an item, let go
//   hold and let go (or tap with two fingers), then tap an item
// A menu inside it opens when the finger rests on it, or with a tap. Beside it
// closes it, on the Mac too. It opens right at the click and scrolls if it is
// longer than the room below; only near the bottom of the screen it goes higher.
//
// Meanwhile a still of the desktop hides the Mac's own menu. If there is none to
// read, the still goes after a moment and the Mac's own is there, as before.

import 'dart:async';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/duo/duo_freeze.dart';
import 'package:flutter_hbb/duo/duo_keybar.dart' show duoKeyboardCut;
import 'package:flutter_hbb/duo/duo_library.dart';
import 'package:flutter_hbb/duo/duo_menus.dart';
import 'package:flutter_hbb/models/model.dart';

const double _kRow = 40, _kLine = 9, _kPad = 6;

/// One list: the menu itself, or one inside it.
class DuoContextPage {
  final List<int> path;
  final String title;
  final List<DuoMenuItem> items;
  const DuoContextPage(this.path, this.title, this.items);

  bool get _hasBack => path.isNotEmpty;
  double extent(int i) => items[i].line ? _kLine : _kRow;
  double get height =>
      _kPad * 2 +
      (_hasBack ? _kRow : 0) +
      [for (var i = 0; i < items.length; i++) extent(i)]
          .fold(0.0, (a, b) => a + b);

  /// What is at [y] in the list: an item, -1 for the way back, or null.
  int? at(double y) {
    y -= _kPad;
    if (y < 0) return null;
    if (_hasBack) {
      if (y < _kRow) return -1;
      y -= _kRow;
    }
    for (var i = 0; i < items.length; i++) {
      if (y < extent(i)) return items[i].line || !items[i].enabled ? null : i;
      y -= extent(i);
    }
    return null;
  }
}

/// Under the finger, so that it slides down the list; higher up if there is no
/// room for that. Beside the rail and the camera, where the width allows it.
///
/// [taken]: by the keyboard and its row of keys. It stops short of them (the owner,
/// 2026-12-27), and stays below the button it is from while a few rows fit.
Rect duoContextPlace(Offset at, double height, Size screen,
    [double taken = 0]) {
  final w = min(236.0, screen.width - 24);
  // What there has to be room for; the rest scrolls.
  final low = taken > 0 ? taken + 12 : _low(screen);
  final rows = taken > 0 ? 4.5 : 8.5;
  final least = min(height, min(rows * _kRow, screen.height - 12 - low));
  final top = (at.dy + 6)
      .clamp(12.0, max(12.0, screen.height - low - least))
      .toDouble();
  return Rect.fromLTWH(
      (at.dx - 30).clamp(12.0, max(12.0, screen.width - w - 78)),
      top,
      w,
      min(height, screen.height - low - top));
}

/// Room under it: a finger that slides past its end is still on the screen
/// (the owner's went off it, which chose the last item).
double _low(Size screen) => max(44, screen.height * 0.09);

class DuoContext extends ChangeNotifier {
  static final DuoContext instance = DuoContext._();
  DuoContext._();

  static const _longest = Duration(milliseconds: 1400);

  /// Set by the UI preview: a made-up menu.
  List<DuoMenuItem> Function(List<int> path)? sample;

  bool get usable =>
      sample != null || DuoLibrary.instance.features.contains('context');

  final List<DuoContextPage> pages = [];
  ui.Image? still;
  Rect? stillAt;
  int? hot; // see DuoContextPage.at
  int? waiting; // this row's own menu is on its way
  Rect place = Rect.zero;
  final scroll = ScrollController();

  OverlayEntry? _entry;
  Size _screen = Size.zero;
  double _taken = 0;
  Offset _at = Offset.zero, _from = Offset.zero, _finger = Offset.zero;
  bool _slid = false;
  bool _held = false; // the finger that opened it is still down
  bool _pointed = false; // and has been on the list
  Timer? _limit, _rest;
  late final Ticker _ticker = Ticker(_tick);
  Duration _ticked = Duration.zero;

  /// A right click is on its way, or its menu is open.
  bool get active => _entry != null;

  void _send(Map<String, dynamic> m) =>
      DuoLibrary.instance.send?.call({'cmd': 'context', ...m});

  /// Call right before the click. [at]: where the menu goes; [finger]: where it
  /// was, somewhere else with laptop mode's trackpad.
  void open(BuildContext context, FFI ffi, Offset at, {Offset? finger}) {
    if (!usable || active) return;
    _screen = MediaQuery.of(context).size;
    _taken = duoKeyboardCut(context);
    _at = at;
    _from = finger ?? at;
    _slid = _held = _pointed = false;
    _dropStill();
    try {
      still = ffi.imageModel.image?.clone();
    } catch (_) {} // no picture yet
    stillAt = duoPictureRect(ffi);
    _entry = OverlayEntry(builder: (_) => const _ContextLayer());
    Overlay.of(context, rootOverlay: true).insert(_entry!);
    final s = sample;
    if (s != null) {
      Timer(const Duration(milliseconds: 120),
          () => _show(const [], s(const [])));
    } else {
      _send(const {});
      _limit = Timer(_longest, () => _end(at: Duration.zero));
    }
    notifyListeners();
  }

  void _show(List<int> path, List<DuoMenuItem> items) {
    if (!active) return;
    final from = pages.isEmpty || path.isEmpty
        ? null
        : pages.last.items.where((i) => i.index == path.last).firstOrNull;
    // Not that one any more.
    if (path.isNotEmpty &&
        (from == null ||
            !listEquals(path.sublist(0, path.length - 1), pages.last.path))) {
      return;
    }
    if (path.isEmpty) HapticFeedback.mediumImpact();
    waiting = null;
    _to(() => pages.add(DuoContextPage(path, from?.title ?? '', items)));
  }

  void _to(VoidCallback change) {
    change();
    hot = null;
    _rest?.cancel();
    // It stays where it is, if there is room.
    place = duoContextPlace(_at, pages.last.height, _screen, _taken);
    if (scroll.hasClients) scroll.jumpTo(0);
    // Nothing is picked until the finger moves on: it opened this one only. If
    // it did that while the menu was on its way, it is on something already.
    if (_held && _slid && pages.length == 1 && !_pointed) _follow();
    notifyListeners();
  }

  /// Answers from the helper. True if it was ours.
  bool handle(Map<String, dynamic> m) {
    if (m['type'] != 'context') return false;
    final path = (m['path'] as List).cast<int>();
    if (path.isEmpty) _limit?.cancel();
    if (m['ok'] == true) {
      _show(path, [
        for (final i in m['items'] as List)
          DuoMenuItem.of(i as Map<String, dynamic>)
      ]);
    } else if (path.isEmpty) {
      _end(at: Duration.zero); // the Mac's own, if there is one
    } else {
      waiting = null;
      notifyListeners();
    }
    return true;
  }

  // -------------------------------------------------------------- the finger

  /// Held on after the menu opened: false if it is the computer's after all.
  bool slide(Offset p) {
    if (!active) return false;
    if (!_slid && (p - _from).distance < 8) return true;
    _slid = _held = true;
    _finger = _at + (p - _from);
    if (pages.isNotEmpty) _follow();
    return true;
  }

  void _follow() {
    _pointed = true;
    _point();
    if (!_ticker.isActive) {
      _ticked = Duration.zero;
      _ticker.start();
    }
  }

  // A finger put on the list later: what it is on lights up as well. In a short
  // list it can slide and let go; a long one scrolls instead.
  Offset? _down;
  bool _glides = false;
  bool get _long => scroll.hasClients && scroll.position.maxScrollExtent > 0;

  int? _under(Offset p) => pages.isEmpty || !place.inflate(6).contains(p)
      ? null
      : pages.last
          .at(p.dy - place.top + (scroll.hasClients ? scroll.offset : 0));

  void _light(int? i) {
    if (i == hot) return;
    hot = i;
    notifyListeners();
  }

  void touch(PointerDownEvent e) {
    if (_down != null || waiting != null) return;
    // It only stops the list.
    if (scroll.hasClients && scroll.position.isScrollingNotifier.value) return;
    _down = e.position;
    _glides = false;
    _light(_under(e.position));
  }

  void touchMoved(PointerMoveEvent e) {
    final from = _down;
    if (from == null) return;
    if (!_glides && (e.position - from).distance < 8) return;
    _glides = true;
    if (_long) {
      _down = null; // scrolling
      _light(null);
    } else {
      final was = hot;
      _light(_under(e.position));
      if (hot != null && hot != was) HapticFeedback.selectionClick();
    }
  }

  void touchEnd({bool cancelled = false}) {
    if (_down == null) return;
    _down = null;
    final i = hot;
    if (cancelled || i == null) return _light(null);
    choose(i);
  }

  void _point() {
    final p = pages.last;
    int? now;
    now = _under(_finger);
    if (now == hot) return;
    hot = now;
    _rest?.cancel();
    if (now != null) {
      HapticFeedback.selectionClick();
      if (now >= 0 && p.items[now].submenu) {
        _rest = Timer(const Duration(milliseconds: 550), () => choose(now!));
      }
    }
    notifyListeners();
  }

  /// A long list moves on while the finger is near its end.
  void _tick(Duration t) {
    final dt = (t - _ticked).inMicroseconds / 1e6;
    _ticked = t;
    if (!active || !scroll.hasClients || pages.isEmpty) return;
    // Starts well before the end, at most a third of the way in.
    final zone = min(110.0, place.height / 3);
    final up = (place.top + zone - _finger.dy) / zone;
    final down = (_finger.dy - place.bottom + zone) / zone;
    final v = down > 0 ? min(1.0, down) : -min(1.0, max(0.0, up));
    if (v == 0) return;
    // As before in the middle, faster at the very end.
    final speed = v * (330 + 270 * v.abs() * v.abs());
    final to = (scroll.offset + speed * min(dt, 0.05))
        .clamp(0.0, scroll.position.maxScrollExtent);
    if (to == scroll.offset) return;
    scroll.jumpTo(to);
    _point();
  }

  /// The finger that held on lifts. False: it was the computer's.
  bool drop() {
    if (!active) return false;
    _ticker.stop();
    _held = false;
    _rest?.cancel();
    if (!_slid) return true; // it stays, to be tapped
    _slid = false;
    final h = hot;
    if (h != null) {
      choose(h);
    } else if (pages.isNotEmpty && !place.inflate(30).contains(_finger)) {
      close();
    }
    return true;
  }

  // -------------------------------------------------------------- choosing

  void choose(int i) {
    if (pages.isEmpty || waiting != null) return;
    final p = pages.last;
    if (i < 0) {
      HapticFeedback.selectionClick();
      _to(pages.removeLast);
      return;
    }
    final it = p.items[i], path = [...p.path, it.index];
    if (it.submenu) {
      waiting = i;
      notifyListeners();
      final s = sample;
      s != null ? _show(path, s(path)) : _send({'path': path});
      return;
    }
    HapticFeedback.lightImpact();
    _send({'path': path, 'title': it.title});
    _end();
  }

  void close() {
    if (!active) return;
    _send({'close': true});
    _end();
  }

  /// The Mac's own menu takes a moment to go: the still outlives ours.
  void _end({Duration at = const Duration(milliseconds: 260)}) {
    _limit?.cancel();
    _rest?.cancel();
    _ticker.stop();
    _entry?.remove();
    _entry = null;
    pages.clear();
    hot = waiting = null;
    _down = null;
    if (at == Duration.zero) {
      _dropStill();
    } else {
      final mine = still;
      Timer(at, () {
        if (identical(mine, still)) _dropStill();
        notifyListeners();
      });
    }
    notifyListeners();
  }

  void _dropStill() {
    final old = still;
    still = null;
    if (old != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
    }
  }

  void reset() {
    if (active) _end(at: Duration.zero);
  }
}

/// The desktop as it was before the click. Over the desktop, under the buttons.
class DuoContextStill extends StatelessWidget {
  const DuoContextStill({super.key});

  @override
  Widget build(BuildContext context) => IgnorePointer(
        child: ListenableBuilder(
          listenable: DuoContext.instance,
          builder: (_, __) {
            final c = DuoContext.instance, at = c.stillAt;
            if (c.still == null || at == null) return const SizedBox.shrink();
            return ClipRect(
              child: Stack(children: [
                Positioned.fromRect(
                    rect: at,
                    child: RawImage(
                        image: c.still,
                        fit: BoxFit.fill,
                        filterQuality: FilterQuality.medium)),
              ]),
            );
          },
        ),
      );
}

class _ContextLayer extends StatelessWidget {
  const _ContextLayer();

  @override
  Widget build(BuildContext context) {
    final c = DuoContext.instance;
    return Material(
      type: MaterialType.transparency,
      child: ListenableBuilder(
        listenable: c,
        builder: (context, _) => Stack(children: [
          Positioned.fill(
            child: Semantics(
              label: 'Close menu',
              button: true,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: c.close,
              ),
            ),
          ),
          if (c.pages.isNotEmpty)
            AnimatedPositioned.fromRect(
              duration: const Duration(milliseconds: 160),
              curve: Curves.easeOut,
              rect: c.place,
              child: TweenAnimationBuilder<double>(
                tween: Tween(begin: 0, end: 1),
                duration: const Duration(milliseconds: 90),
                curve: Curves.easeOutCubic,
                builder: (_, t, child) => Opacity(
                  opacity: t,
                  child: Transform.scale(
                      scale: 0.86 + 0.14 * t,
                      alignment: Alignment.topLeft,
                      child: child),
                ),
                child: _panel(c),
              ),
            ),
        ]),
      ),
    );
  }

  Widget _panel(DuoContext c) {
    final p = c.pages.last;
    final marks = p.items.any((i) => i.mark != null);
    return Listener(
      onPointerDown: c.touch,
      onPointerMove: c.touchMoved,
      onPointerUp: (_) => c.touchEnd(),
      onPointerCancel: (_) => c.touchEnd(cancelled: true),
      child: _list(c, p, marks),
    );
  }

  Widget _list(DuoContext c, DuoContextPage p, bool marks) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(20),
      child: BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: 30, sigmaY: 30),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: const Color(0xF42A2C30),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: Colors.white12, width: 0.7),
          ),
          child: ListView(
            controller: c.scroll,
            padding: const EdgeInsets.symmetric(vertical: _kPad),
            physics: const ClampingScrollPhysics(),
            children: [
              if (p.path.isNotEmpty)
                _row(c, -1, [
                  const Icon(Icons.chevron_left, color: Colors.white70),
                  const SizedBox(width: 4),
                  Expanded(child: _text(p.title, bold: true)),
                ]),
              for (final (i, it) in p.items.indexed)
                it.line
                    ? const SizedBox(
                        height: _kLine,
                        child: Center(
                          child: Padding(
                            padding: EdgeInsets.symmetric(horizontal: 18),
                            child: Divider(
                                height: 1,
                                thickness: 0.6,
                                color: Colors.white24),
                          ),
                        ))
                    : _row(c, i, enabled: it.enabled, [
                        if (marks)
                          SizedBox(width: 22, child: _text(it.mark ?? '')),
                        Expanded(child: _text(it.title, on: it.enabled)),
                        if (it.keys != null && !it.submenu)
                          Padding(
                            padding: const EdgeInsets.only(left: 10),
                            child: Text(it.keys!,
                                style: const TextStyle(
                                    color: Colors.white38, fontSize: 14)),
                          ),
                        if (it.submenu)
                          c.waiting == i
                              ? const SizedBox.square(
                                  dimension: 14,
                                  child: CircularProgressIndicator(
                                      strokeWidth: 1.6, color: Colors.white54))
                              : const Icon(Icons.chevron_right,
                                  color: Colors.white70, size: 20),
                      ]),
            ],
          ),
        ),
      ),
    );
  }

  Widget _text(String t, {bool bold = false, bool on = true}) => Text(t,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      textScaler: TextScaler.noScaling,
      style: TextStyle(
          color: on ? Colors.white : Colors.white38,
          fontSize: 16,
          fontWeight: bold ? FontWeight.w600 : FontWeight.w400));

  Widget _row(DuoContext c, int i, List<Widget> children,
          {bool enabled = true}) =>
      Semantics(
        button: true,
        enabled: enabled,
        onTap: enabled ? () => c.choose(i) : null,
        child: Container(
          height: _kRow,
          margin: const EdgeInsets.symmetric(horizontal: 5),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
              color: c.hot == i ? const Color(0xFF0A6CDB) : null,
              borderRadius: BorderRadius.circular(12)),
          child: Row(children: children),
        ),
      );
}
