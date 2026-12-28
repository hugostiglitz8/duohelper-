// DuoDesk: from touch to mouse mode the pointer comes to where it is easy to
// find: the middle of the screen's width, halfway between the top and the
// middle. It glides there with a glow around it, which then goes (the owner,
// 2026-12-24). [DuoPointerShow.visit]: to the finger and back, when taps look
// as if they were meant for touch mode (duo_mode_hint.dart).

import 'dart:async';
import 'dart:math';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_hbb/duo/duo_landing.dart';
import 'package:flutter_hbb/duo/duo_laptop.dart';
import 'package:flutter_hbb/duo/duo_mode_hint.dart';
import 'package:flutter_hbb/duo/duo_monitor.dart';
import 'package:flutter_hbb/models/model.dart';

/// On what shows of the screen: the keyboard covers its lower part.
Offset duoPointerHome(Size screen, double keyboard) =>
    Offset(screen.width / 2, (screen.height - keyboard) / 4);

class DuoPointerShow {
  /// The UI preview's pretend pointer.
  static Offset Function()? sampleAt;
  static void Function(Offset)? sampleMove;

  static OverlayEntry? _entry;

  static void start(BuildContext context, FFI ffi) {
    // There the desktop isn't under the finger, or not on the phone at all.
    if (duoLaptopOn || DuoMonitor.instance.active) return;
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null) return;
    stop();
    DuoModeHint.instance.forget(); // mouse mode begins
    final mq = MediaQuery.of(context);
    final to = duoPointerHome(mq.size, mq.viewInsets.bottom);
    var from = at(ffi);
    // Not from somewhere that doesn't show.
    if (!(Offset.zero & mq.size).contains(from)) from = to;
    _entry = OverlayEntry(
        builder: (_) => _Glow(from: from, to: to, move: _move(ffi)));
    overlay.insert(_entry!);
  }

  /// To the finger at [to] and back. The click that was just sent goes first.
  static void visit(BuildContext context, FFI ffi, Offset to) {
    if (duoLaptopOn || DuoMonitor.instance.active) return;
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null) return;
    stop();
    final screen = Offset.zero & MediaQuery.of(context).size;
    void go() {
      _notSoon();
      final from = at(ffi);
      if (!overlay.mounted || !screen.contains(from)) return;
      final move = _move(ffi);
      _return = () {
        move(from);
        DuoLanding.moved(); // the next click waits for that
      };
      _entry = OverlayEntry(
          builder: (_) => _Glow(from: from, to: to, move: move, back: true));
      overlay.insert(_entry!);
    }

    _soon = Timer(const Duration(milliseconds: 250), go);
    GestureBinding.instance.pointerRouter.addGlobalRoute(_touched);
  }

  static Timer? _soon;

  /// While it is away: what is clicked next is still where the pointer was. Not
  /// from a dispose: moving it tells widgets to build.
  static VoidCallback? _return;

  /// The finger wants something else already.
  static void _touched(PointerEvent e) {
    if (e is PointerDownEvent) _notSoon();
  }

  static void _notSoon() {
    if (_soon == null) return;
    _soon!.cancel();
    _soon = null;
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_touched);
  }

  /// The pointer on the phone.
  static Offset at(FFI ffi) {
    final c = ffi.canvasModel, p = ffi.cursorModel;
    return sampleAt?.call() ??
        Offset(c.x + p.x * c.scale, c.y + c.getAdjustY() + p.y * c.scale);
  }

  static void stop() {
    _notSoon();
    final back = _return;
    _return = null;
    back?.call();
    _entry?.remove();
    _entry = null;
  }

  /// One after the other, and only the last place counts: the network can be
  /// slower than the animation.
  static void Function(Offset) _move(FFI ffi) {
    final sample = sampleMove;
    if (sample != null) return sample;
    Offset? next;
    var busy = false;
    return (p) async {
      next = p;
      if (busy) return;
      busy = true;
      try {
        while (next != null) {
          final n = next!;
          next = null;
          await ffi.cursorModel.move(n.dx, n.dy);
        }
      } finally {
        busy = false;
      }
    };
  }
}

class _Glow extends StatefulWidget {
  final Offset from, to;
  final void Function(Offset) move;
  final bool back; // and back again
  const _Glow(
      {required this.from,
      required this.to,
      required this.move,
      this.back = false});

  @override
  State<_Glow> createState() => _GlowState();
}

class _GlowState extends State<_Glow> with SingleTickerProviderStateMixin {
  static const _glide = 0.36; // of the whole time
  static const _turns = 0.5, _home = 0.8; // on the way back

  late final _run = AnimationController(
      vsync: this, duration: Duration(milliseconds: widget.back ? 1600 : 1400))
    ..addListener(_tick)
    ..addStatusListener((s) {
      if (s == AnimationStatus.completed) DuoPointerShow.stop();
    });
  bool _there = false;

  @override
  void initState() {
    super.initState();
    GestureBinding.instance.pointerRouter.addGlobalRoute(_touch);
    _mine; // now, not at the first tick
    _run.forward();
  }

  @override
  void dispose() {
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_touch);
    _run.dispose();
    super.dispose();
  }

  /// The pointer is the finger's from now on.
  void _touch(PointerEvent e) {
    if (e is PointerDownEvent) scheduleMicrotask(DuoPointerShow.stop);
  }

  Offset get _at {
    final t = _run.value;
    final away = widget.back && t > _turns
        ? 1.0 - min(1.0, (t - _turns) / (_home - _turns))
        : min(1.0, t / _glide);
    return Offset.lerp(
        widget.from, widget.to, Curves.easeInOutCubic.transform(away))!;
  }

  // Stopped, it still ticks once before it is taken down.
  late final OverlayEntry? _mine = DuoPointerShow._entry;

  void _tick() {
    if (_there || !identical(_mine, DuoPointerShow._entry)) return;
    _there = _run.value >= (widget.back ? _home : _glide);
    widget.move(_at);
    if (_there) DuoPointerShow._return = null;
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(
        child: AnimatedBuilder(
            animation: _run,
            builder: (_, __) => CustomPaint(
                size: Size.infinite,
                painter: _GlowPainter(_at + const Offset(5, 8), _run.value,
                    fades: widget.back ? 0.8 : 0.6))),
      );
}

class _GlowPainter extends CustomPainter {
  final Offset at; // the middle of the arrow, not its tip
  final double t, fades;
  const _GlowPainter(this.at, this.t, {this.fades = 0.6});

  static const _blue = Color(0xFF0A84FF);

  @override
  void paint(Canvas canvas, Size size) {
    final up = Curves.easeOut.transform(min(1, t / 0.2));
    final down = t < fades
        ? 1.0
        : 1 - Curves.easeIn.transform((t - fades) / (1 - fades));
    final a = up * down;
    canvas.drawCircle(
        at,
        58,
        Paint()
          ..shader = RadialGradient(colors: [
            // The arrow is under this and has to show.
            Colors.white.withOpacity(0.12 * a),
            Colors.white.withOpacity(0.3 * a),
            _blue.withOpacity(0.7 * a),
            _blue.withOpacity(0),
          ], stops: const [
            0,
            0.2,
            0.42,
            1
          ]).createShader(Rect.fromCircle(center: at, radius: 58)));
    // Two rings go out once it is there.
    for (final start in const [0.34, 0.5]) {
      final r = (t - start) / 0.42;
      if (r <= 0 || r >= 1) continue;
      canvas.drawCircle(
          at,
          18 + 66 * Curves.easeOutCubic.transform(r),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 3 * (1 - r) + 0.5
            ..color = _blue.withOpacity(0.9 * (1 - r)));
    }
  }

  @override
  bool shouldRepaint(_GlowPainter old) => old.t != t || old.at != at;
}
