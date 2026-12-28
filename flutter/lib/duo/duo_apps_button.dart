// DuoDesk: the rail's Dock button, which also has the open apps since the owner put
// the Apps button into it (2026-12-28):
//   tap         the dock (duo_dock.dart)
//   double tap  the desktop, and back
//   hold        the icons of the open apps in a column beside the rail, like the
//               windows button's (duo_windows_button.dart). Slide along it, the
//               app at the finger comes up as it lifts. Let go without sliding:
//               it stays. Swipe through it, tap an app, or beside it to close
// On an app: how many windows it has; press and hold it for the same list as in
// the dock (its windows, New Window, Hide, Quit). Under the column: the App
// Library.

import 'dart:math';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/duo/duo_actions.dart';
import 'package:flutter_hbb/duo/duo_apps.dart';
import 'package:flutter_hbb/duo/duo_dock.dart';
import 'package:flutter_hbb/duo/duo_library.dart';
import 'package:flutter_hbb/duo/duo_minimized.dart';
import 'package:flutter_hbb/duo/duo_rail.dart';
import 'package:flutter_hbb/duo/duo_window.dart';
import 'package:flutter_hbb/duo/duo_windows.dart';
import 'package:flutter_hbb/duo/duo_windows_button.dart';
import 'package:flutter_hbb/models/model.dart';

/// The open column: which apps, where, and what the finger is on.
class DuoAppsColumn extends ChangeNotifier {
  /// The App Library, for [picked] and [hit].
  static const int library = -1;
  static const double round = 54;

  List<DuoApp> apps;
  final Rect button;
  final Size screen;
  late DuoWindowColumn column;
  double y;
  double grow = 0; // 0 until a held finger slides, then quickly 1
  bool moved = false;
  double from = 0; // where a held finger landed

  DuoAppsColumn(this.apps, this.button, this.screen, double pitch)
      : y = button.center.dy {
    column = DuoWindowColumn(
        n: apps.length,
        base: duoColumnBase(button.center.dy, apps.length, pitch, 12,
            screen.height - round - 18),
        top: 12,
        pitch: pitch);
    y = column.base;
  }

  double get right => screen.width - button.left + 12;

  Offset get libraryAt => Offset(screen.width - right - round / 2,
      column.base + column.pitch / 2 + 10 + round / 2);

  /// The button is as low as the App Library: only a finger that went down from
  /// there means that.
  int? get picked => !moved
      ? null
      : y > max(libraryAt.dy - round / 2 - 4, from + 10)
          ? library
          : column.at(y);

  static const double icon = 48;

  Rect rect(int i) {
    final k = 1 + (column.scale(i, y) - 1) * grow;
    return Rect.fromCenter(
        center: Offset(libraryAt.dx,
            column.middle(i) + duoColumnShift(column, i, y) * grow),
        width: icon * k,
        height: icon * k);
  }

  /// What a tap at [p] is on: an app, [library] or nothing.
  int? hit(Offset p) {
    if ((p - libraryAt).distance < round / 2 + 6) return library;
    for (var i = 0; i < apps.length; i++) {
      if (rect(i).inflate((column.pitch - icon) / 2).contains(p)) return i;
    }
    return null;
  }

  /// One may have quit.
  void only(List<DuoApp> open) {
    final left = [
      for (final a in apps)
        if (open.any((b) => b.id == a.id)) a
    ];
    if (left.length == apps.length) return;
    apps = left;
    final was = column;
    column = DuoWindowColumn(
        n: max(1, left.length), base: was.base, top: was.top, pitch: was.pitch);
    column.scroll = min(was.scroll, column.maxScroll);
    notifyListeners();
  }

  void changed() => notifyListeners();
}

class DuoDockButton extends StatefulWidget {
  final FFI ffi;
  final Widget child;
  const DuoDockButton({super.key, required this.ffi, required this.child});

  @override
  State<DuoDockButton> createState() => _DuoDockButtonState();
}

class _DuoDockButtonState extends State<DuoDockButton>
    with SingleTickerProviderStateMixin {
  OverlayEntry? _entry;
  DuoAppsColumn? _held;
  Ticker? _ticker; // made when first needed, which must not be in dispose
  Duration _ticked = Duration.zero;
  Offset _from = Offset.zero;
  final _key = GlobalKey();
  final _taps = DuoTaps();

  DuoAppsLink get link => DuoAppsLink.instance;

  DuoAppsColumn? _column() {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null) return null;
    if (!link.ready) {
      link.poke();
      duoShortcutMenu(context, _key, widget.ffi, duoAppShortcuts(widget.ffi));
      return null;
    }
    return DuoAppsColumn(
        List.of(link.apps),
        box.localToGlobal(Offset.zero) & box.size,
        MediaQuery.of(context).size,
        66);
  }

  void _tap() => (_taps
        ..single = (() => duoDockButton(context, _key, widget.ffi))
        ..double = (() => duoShowDesktop(widget.ffi)))
      .tap();

  /// It stays open, to be tapped.
  void _stay(DuoAppsColumn c, {bool shown = false}) {
    showGeneralDialog(
      context: context,
      barrierDismissible: false,
      barrierColor: Colors.transparent,
      transitionDuration: const Duration(milliseconds: 120),
      transitionBuilder: (_, a, __, child) =>
          // It comes in by itself.
          a.status == AnimationStatus.reverse
              ? FadeTransition(opacity: a, child: child)
              : child,
      pageBuilder: (_, __, ___) =>
          _OpenColumn(ffi: widget.ffi, column: c, slides: !shown),
    );
  }

  void _start(LongPressStartDetails d) {
    final c = _column();
    if (c == null) return;
    _held = c..from = d.globalPosition.dy;
    _from = d.globalPosition;
    HapticFeedback.mediumImpact();
    _entry = OverlayEntry(
        builder: (_) => IgnorePointer(
            child: Material(
                type: MaterialType.transparency,
                child: _Column(column: c, slides: true))));
    Overlay.of(context, rootOverlay: true).insert(_entry!);
  }

  void _move(LongPressMoveUpdateDetails d) {
    final c = _held;
    if (c == null) return;
    if (!c.moved && (d.globalPosition - _from).distance < 8) return;
    final was = c.picked;
    if (!c.moved) {
      c.moved = true;
      _ticked = Duration.zero;
      (_ticker ??= createTicker(_tick)).start();
    }
    c.y = d.globalPosition.dy;
    _show(c, was);
  }

  /// Keeps going while the finger rests further up.
  void _tick(Duration t) {
    final c = _held;
    if (c == null) return;
    final dt = min(0.05, (t - _ticked).inMicroseconds / 1e6);
    _ticked = t;
    final was = c.picked, scroll = c.column.scroll, grow = c.grow;
    if (was != DuoAppsColumn.library) c.column.run(c.y, dt);
    c.grow = min(1, grow + dt / 0.13);
    if (c.column.scroll != scroll || c.grow != grow) _show(c, was);
  }

  void _show(DuoAppsColumn c, int? was) {
    if (c.picked != was) HapticFeedback.selectionClick();
    c.changed();
  }

  void _end({bool pick = true}) {
    final c = _held;
    if (c == null) return;
    _held = null;
    _ticker?.stop();
    _entry?.remove();
    _entry = null;
    if (!pick) return;
    final i = c.picked;
    if (i == null) return _stay(c, shown: true);
    _open(context, i == DuoAppsColumn.library ? null : c.apps[i]);
  }

  @override
  void dispose() {
    final e = _entry;
    _entry = null;
    _held = null;
    _taps.dispose();
    _ticker?.dispose();
    if (e != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => e.remove());
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Semantics(
        key: _key,
        label: 'Dock',
        button: true,
        child: RawGestureDetector(
          behavior: HitTestBehavior.opaque,
          gestures: {
            TapGestureRecognizer:
                GestureRecognizerFactoryWithHandlers<TapGestureRecognizer>(
                    TapGestureRecognizer.new,
                    (r) => r
                      ..onTapDown = ((_) => _taps.down())
                      ..onTapCancel = _taps.cancel
                      ..onTap = _tap),
            LongPressGestureRecognizer: GestureRecognizerFactoryWithHandlers<
                    LongPressGestureRecognizer>(
                () => LongPressGestureRecognizer(
                    duration: const Duration(milliseconds: 320)),
                (r) => r
                  ..onLongPressStart = _start
                  ..onLongPressMoveUpdate = _move
                  ..onLongPressEnd = ((_) => _end())
                  ..onLongPressCancel = (() => _end(pick: false))),
          },
          child: ExcludeSemantics(child: widget.child),
        ),
      );
}

/// An app to the front; null: the App Library.
void _open(BuildContext context, DuoApp? app) {
  final link = DuoAppsLink.instance;
  if (app != null) return link.activate(app);
  if (!duoOpenLibrary(context)) link.openLauncher();
}

/// The column after a tap.
class _OpenColumn extends StatefulWidget {
  final FFI ffi;
  final DuoAppsColumn column;
  final bool slides;
  const _OpenColumn(
      {required this.ffi, required this.column, required this.slides});

  @override
  State<_OpenColumn> createState() => _OpenColumnState();
}

class _OpenColumnState extends State<_OpenColumn>
    with SingleTickerProviderStateMixin {
  double _speed = 0;
  Duration _ticked = Duration.zero;
  late final Ticker _glide = createTicker((t) {
    final dt = min(0.05, (t - _ticked).inMicroseconds / 1e6);
    _ticked = t;
    final was = c.column.scroll;
    _scroll(_speed * dt);
    _speed *= exp(-dt / 0.325);
    if (_speed.abs() < 20 || (dt > 0 && c.column.scroll == was)) _glide.stop();
  });

  DuoAppsColumn get c => widget.column;

  @override
  void initState() {
    super.initState();
    DuoAppsLink.instance.addListener(_changed);
  }

  @override
  void dispose() {
    DuoAppsLink.instance.removeListener(_changed);
    _glide.dispose();
    super.dispose();
  }

  void _changed() {
    if (!mounted) return;
    if (DuoAppsLink.instance.ready) return c.only(DuoAppsLink.instance.apps);
    // Disconnected.
    DuoAppsLink.instance.removeListener(_changed);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final route = mounted ? ModalRoute.of(context) : null;
      if (route != null && route.isActive) {
        Navigator.of(context).removeRoute(route);
      }
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  void _scroll(double by) {
    c.column.scroll = (c.column.scroll + by).clamp(0.0, c.column.maxScroll);
    c.changed();
  }

  void _tap(Offset p) {
    final nav = Navigator.of(context), under = nav.context;
    final i = c.hit(p);
    if (i != null) HapticFeedback.selectionClick();
    nav.pop();
    if (i != null) {
      _open(under, i == DuoAppsColumn.library ? null : c.apps[i]);
    }
  }

  void _hold(Offset p) {
    final i = c.hit(p);
    if (i == null || i < 0) return;
    duoAppBubble(context, c.apps[i], c.rect(i), beside: true, leave: () {
      final route = mounted ? ModalRoute.of(context) : null;
      if (route != null && route.isActive) {
        Navigator.of(context).removeRoute(route);
      }
    });
  }

  @override
  Widget build(BuildContext context) => Material(
        type: MaterialType.transparency,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (_) => _glide.stop(),
          onTapUp: (d) => _tap(d.globalPosition),
          onLongPressStart: (d) => _hold(d.globalPosition),
          onVerticalDragStart: (_) => _glide.stop(),
          onVerticalDragUpdate: (d) => _scroll(d.delta.dy),
          onVerticalDragEnd: (d) {
            _speed = d.velocity.pixelsPerSecond.dy;
            _ticked = Duration.zero;
            _glide
              ..stop()
              ..start();
          },
          child: _Column(
              column: c,
              slides: widget.slides,
              pick: (i) => _tap(i < 0 ? c.libraryAt : c.rect(i).center)),
        ),
      );
}

class _Column extends StatelessWidget {
  final DuoAppsColumn column;
  final bool slides; // comes in, instead of being there already
  final void Function(int i)? pick; // for VoiceOver
  const _Column({required this.column, required this.slides, this.pick});

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
        tween: Tween(begin: slides ? 0 : 1, end: 1),
        duration: const Duration(milliseconds: 170),
        curve: Curves.easeOutCubic,
        builder: (_, t, child) => Opacity(
          opacity: t,
          child: Transform.translate(
              offset: Offset(24 * (1 - t), 0), child: child),
        ),
        child: AnimatedBuilder(
          animation: Listenable.merge([
            column,
            DuoWindows.instance,
            DuoMinimized.instance,
            DuoAppsLink.instance
          ]),
          builder: (context, _) {
            final on = column.picked;
            // The one at the finger lies on top.
            final order = [for (var i = 0; i < column.apps.length; i++) i];
            if (on != null && on >= 0) {
              order.sort((a, b) => (b - on).abs().compareTo((a - on).abs()));
            }
            return Stack(children: [
              const Positioned.fill(child: ColoredBox(color: Colors.black38)),
              for (final i in order) _tile(i, i == on),
              _library(on == DuoAppsColumn.library),
            ]);
          },
        ),
      );

  Widget _tile(int i, bool on) {
    final a = column.apps[i], r = column.rect(i);
    if (r.bottom < 0 || r.top > column.screen.height) {
      return const SizedBox.shrink();
    }
    final n = DuoWindows.instance.of(a).length;
    final size = r.width;
    return Positioned(
      right: column.screen.width - r.right,
      top: r.top,
      height: size,
      child: Semantics(
        label: n > 1 ? '${a.name}, $n windows' : a.name,
        button: true,
        onTap: pick == null ? null : () => pick!(i),
        child: ExcludeSemantics(
          child: Row(children: [
            if (on) _name(a.name),
            SizedBox.square(
              dimension: size,
              child: Stack(clipBehavior: Clip.none, children: [
                DuoAppIcon(id: a.id, name: a.name, size: size),
                if (n > 1) Positioned(right: -5, top: -5, child: DuoCount(n)),
                // As in the dock: a dot for the one in front.
                if (a.id == DuoAppsLink.instance.front)
                  Positioned(
                    right: -11,
                    top: size / 2 - 2.5,
                    child: Container(
                        width: 5,
                        height: 5,
                        decoration: const BoxDecoration(
                            color: Colors.white, shape: BoxShape.circle)),
                  ),
              ]),
            ),
          ]),
        ),
      ),
    );
  }

  /// Beside the one at the finger.
  Widget _name(String text) => Container(
        margin: const EdgeInsets.only(right: 12),
        constraints: const BoxConstraints(maxWidth: 220),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
            color: const Color(0xF02A2C32),
            borderRadius: BorderRadius.circular(16)),
        child: Text(text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
                color: Colors.white,
                fontSize: 16,
                fontWeight: FontWeight.w500)),
      );

  Widget _library(bool on) => Positioned.fromRect(
        rect: Rect.fromCircle(
            center: column.libraryAt, radius: DuoAppsColumn.round / 2),
        child: Semantics(
          label: 'App Library',
          button: true,
          onTap: pick == null ? null : () => pick!(DuoAppsColumn.library),
          child: AnimatedScale(
            scale: on ? 1.2 : 1,
            duration: const Duration(milliseconds: 110),
            child: Container(
              decoration: BoxDecoration(
                  color: const Color(0xF02A2C32),
                  shape: BoxShape.circle,
                  border: Border.all(
                      color: on ? Colors.white : Colors.white24,
                      width: on ? 2 : 0.7),
                  boxShadow: const [
                    BoxShadow(color: Colors.black54, blurRadius: 12)
                  ]),
              child: const IconTheme(
                  data: IconThemeData(color: Colors.white),
                  child: Center(child: DuoLauncherIcon(size: 27))),
            ),
          ),
        ),
      );
}
