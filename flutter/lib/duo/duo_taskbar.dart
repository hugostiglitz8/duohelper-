// DuoDesk: the dock with a Windows computer, which works like Windows' taskbar
// (the owner, 2026-12-28: "one that works like the windows dock instead of the mac").
// It comes and goes like the other one (duo_dock.dart), but:
//   it starts at its left end, with the Windows button first
//     tap    the computer's Start menu
//     hold   the App Library
//   then the apps as in the taskbar: those that are pinned, then the other open
//   ones as they were opened, which come and go while it is up
//   a line under those that are open, a long one under the one in front
//   minimized windows are in their app's icon: a tap brings them back, and a tap
//   on the app in front puts its window there
//   an app with more windows: a tap shows them to pick from
//
// The order comes from DuoHelper (feature "pinned"). Not in it: Search, which is
// in the Start menu, Task View, which is our app switcher, and the icons by the
// clock, which come with the menus (duo_icon_bar.dart).

import 'dart:math';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/duo/duo_apps.dart';
import 'package:flutter_hbb/duo/duo_cards.dart';
import 'package:flutter_hbb/duo/duo_dock.dart';
import 'package:flutter_hbb/duo/duo_dock_peek.dart';
import 'package:flutter_hbb/duo/duo_library.dart';
import 'package:flutter_hbb/duo/duo_actions.dart';
import 'package:flutter_hbb/duo/duo_window.dart';
import 'package:flutter_hbb/duo/duo_windows.dart';
import 'package:flutter_hbb/models/model.dart';

/// Windows' blue, on our light glass.
const Color kDuoWindowsBlue = Color(0xFF0078D4);

enum DuoTaskbarTap { open, restore, minimize, choose }

/// What a tap on an app does there, as in Windows.
DuoTaskbarTap duoTaskbarTap(
    {required bool open, required bool front, required List<bool> minimized}) {
  if (!open) return DuoTaskbarTap.open;
  if (minimized.length > 1) return DuoTaskbarTap.choose;
  return front && !minimized.contains(true)
      ? DuoTaskbarTap.minimize
      : DuoTaskbarTap.restore;
}

class DuoTaskbar extends StatefulWidget {
  final FFI ffi;
  const DuoTaskbar({super.key, required this.ffi});

  @override
  State<DuoTaskbar> createState() => _DuoTaskbarState();
}

class _DuoTaskbarState extends State<DuoTaskbar> {
  // A new one each time the dock comes up: always from the left.
  final _scroll = ScrollController();
  final _row = DuoDockRow();
  final Map<String, GlobalKey> _keys = {};
  Set<String>? _had; // those that were there as it came up
  double _dragged = 0, _wide = duoDockCell;
  String? _pressed;

  static const _start = ' start';

  DuoPhoneDock get dock => DuoPhoneDock.instance;
  DuoAppsLink get link => DuoAppsLink.instance;

  @override
  void initState() {
    super.initState();
    dock.into.addListener(_into);
    _into();
  }

  @override
  void dispose() {
    dock.into.removeListener(_into);
    _scroll.dispose();
    super.dispose();
  }

  /// The icon that a window goes into has to be in sight.
  void _into() {
    if (dock.into.value == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final i = dock.items.indexWhere((a) => a.id == dock.into.value);
      if (!mounted || i < 0 || !_scroll.hasClients) return;
      final middle = DuoDockRow.pad + (i + 1.5) * _wide;
      final to = (middle - _row.view / 2).clamp(0.0, _row.end);
      _scroll.jumpTo(_row.rest(to));
      setState(() {});
    });
  }

  /// Pulled down, it goes along with the finger.
  void _drag(DragUpdateDetails d) {
    _dragged += d.delta.dy;
    if (dock.isOpen) {
      dock.position.value = 1 - max(0, _dragged) / kDuoDockTravel;
    }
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

  void _tap(({String id, String name, DuoApp? open}) a) {
    final open = a.open;
    final windows =
        open == null ? const <DuoCard>[] : DuoWindows.instance.of(open);
    switch (duoTaskbarTap(
        open: open != null,
        front: a.id == link.front && !dock.isHome,
        minimized: [for (final w in windows) w.minimized])) {
      case DuoTaskbarTap.open:
        DuoLibrary.instance.open(DuoLibraryApp(a.id, a.name));
      case DuoTaskbarTap.restore:
        link.activate(open!);
      case DuoTaskbarTap.choose:
        duoOpenCards(context, widget.ffi, app: a.id);
      case DuoTaskbarTap.minimize:
        // The dock stays for a moment, to show where it went.
        return duoMinimizeWindow(widget.ffi);
    }
    dock.hide();
  }

  Future<void> _hold(DuoApp app) async {
    final box = _keys[app.id]?.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return;
    await duoAppBubble(context, app, box.localToGlobal(Offset.zero) & box.size,
        leave: dock.hide);
    if (mounted) setState(() => _pressed = null);
  }

  @override
  Widget build(BuildContext context) {
    final items = dock.items;
    _had ??= {for (final a in items) a.id};
    return Listener(
      onPointerDown: (_) => dock.touched(),
      child: LayoutBuilder(builder: (context, c) {
        final n = items.length + 1;
        _wide = DuoDockRow.cellFor(duoDockCell, c.maxWidth, n, 0);
        _row
          ..view = c.maxWidth
          ..widths = List.filled(n, _wide)
          ..icon = List.filled(n, true);
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          // Count from where the finger landed.
          dragStartBehavior: DragStartBehavior.down,
          onVerticalDragStart: (_) => _dragged = 0,
          onVerticalDragUpdate: _drag,
          onVerticalDragEnd: (d) => _dragEnd(d.velocity.pixelsPerSecond.dy),
          child: DuoRailSurface(
            glass: true,
            radius: 16,
            capsule: false,
            child: SizedBox(
              height: kDuoDockHeight,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: DuoDockFade(
                  scroll: _scroll,
                  row: _row,
                  fromLeft: true,
                  child: SingleChildScrollView(
                    controller: _scroll,
                    scrollDirection: Axis.horizontal,
                    physics: DuoDockPhysics(_row),
                    padding:
                        const EdgeInsets.symmetric(horizontal: DuoDockRow.pad),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      _startButton(),
                      for (final a in items)
                        _Comes(
                            key: ValueKey(a.id),
                            width: _wide,
                            now: _had!.contains(a.id),
                            child: _app(a)),
                    ]),
                  ),
                ),
              ),
            ),
          ),
        );
      }),
    );
  }

  Widget _button(String id, String label,
          {required VoidCallback tap,
          VoidCallback? hold,
          Key? key,
          required Widget child}) =>
      Semantics(
        container: true,
        excludeSemantics: true,
        label: label,
        button: true,
        onTap: tap,
        onLongPress: hold,
        child: GestureDetector(
          key: key,
          behavior: HitTestBehavior.opaque,
          onLongPress: hold,
          onTapDown: (_) => setState(() => _pressed = id),
          onTapCancel: () => setState(() => _pressed = null),
          onTap: () {
            HapticFeedback.selectionClick();
            setState(() => _pressed = null);
            tap();
          },
          child: SizedBox(width: _wide, height: kDuoDockHeight, child: child),
        ),
      );

  /// As Windows does: it gets smaller under the finger, and jumps up a little
  /// when a window went into it.
  Widget _icon(String id, Widget child) => ValueListenableBuilder<String?>(
        valueListenable: dock.into,
        builder: (_, into, child) => TweenAnimationBuilder<double>(
          key: ValueKey(into == id),
          tween: Tween(begin: into == id ? 0 : 1, end: 1),
          duration: const Duration(milliseconds: 620),
          builder: (_, t, child) => Transform.scale(
              scale: 1 + 0.2 * sin(pi * Curves.easeOut.transform(t)),
              child: child),
          child: AnimatedScale(
              scale: _pressed == id ? 0.86 : 1,
              duration: const Duration(milliseconds: 110),
              child: child),
        ),
        child: child,
      );

  Widget _startButton() => _button(_start, 'Start', tap: () {
        dock.hide();
        link.openLauncher();
      }, hold: () {
        HapticFeedback.mediumImpact();
        dock.hide();
        if (!duoOpenLibrary(context)) link.openLauncher();
      },
          child: Center(
              child: _icon(
                  _start,
                  CustomPaint(
                      size: Size.square(duoDockIcon * 0.72),
                      painter: const DuoWindowsLogo()))));

  Widget _app(({String id, String name, DuoApp? open}) a) {
    final open = a.open, front = a.id == link.front && !dock.isHome;
    final n = open == null ? 0 : DuoWindows.instance.of(open).length;
    return _button(
      a.id,
      n > 1 ? '${a.name}, $n windows' : a.name,
      key: _keys.putIfAbsent(a.id, GlobalKey.new),
      tap: () => _tap(a),
      hold: open == null ? null : () => _hold(open),
      child: Stack(alignment: Alignment.center, children: [
        // The one in front is on a lighter field.
        AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          width: _wide - 3,
          height: kDuoDockHeight - 12,
          decoration: BoxDecoration(
              color: kDuoGlassInk.withOpacity(front ? 0.13 : 0),
              borderRadius: BorderRadius.circular(8)),
        ),
        _icon(a.id, DuoAppIcon(id: a.id, name: a.name, size: duoDockIcon - 4)),
        if (n > 1) Positioned(right: 1, top: 6, child: DuoCount(n)),
        if (open != null)
          Positioned(
            bottom: 8,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              width: front ? 18 : 7,
              height: 3,
              decoration: BoxDecoration(
                  color:
                      front ? kDuoWindowsBlue : kDuoGlassInk.withOpacity(0.5),
                  borderRadius: BorderRadius.circular(2)),
            ),
          ),
      ]),
    );
  }
}

/// An app that was opened while the dock is up: its place opens.
class _Comes extends StatelessWidget {
  final double width;
  final bool now;
  final Widget child;
  const _Comes(
      {super.key, required this.width, required this.now, required this.child});

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
        tween: Tween(begin: now ? 1 : 0, end: 1),
        duration: const Duration(milliseconds: 240),
        curve: Curves.easeOutCubic,
        builder: (_, t, child) => SizedBox(
            width: width * t,
            child: OverflowBox(
                maxWidth: width,
                child: Opacity(opacity: t.clamp(0, 1), child: child))),
        child: child,
      );
}

/// Four panes.
class DuoWindowsLogo extends CustomPainter {
  const DuoWindowsLogo();

  @override
  void paint(Canvas canvas, Size size) {
    final gap = size.width * 0.06, w = (size.width - gap) / 2;
    final paint = Paint()
      ..shader = const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFF6CD0FF), Color(0xFF0A7BE0)])
          .createShader(Offset.zero & size);
    for (final x in [0.0, w + gap]) {
      for (final y in [0.0, w + gap]) {
        canvas.drawRRect(
            RRect.fromRectAndRadius(
                Rect.fromLTWH(x, y, w, w), Radius.circular(w * 0.09)),
            paint);
      }
    }
  }

  @override
  bool shouldRepaint(DuoWindowsLogo old) => false;
}
