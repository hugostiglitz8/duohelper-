// DuoDesk: swiping the floating buttons away (full screen only).
//
// Swipe right on the buttons: they follow the finger off the screen. Swipe
// left from the right edge: they come back the same way. A swipe right from the
// left edge brings in the button for the app's sidebar (duo_sidebar.dart).
// The gesture layer (duo_gestures.dart) watches the edges, so taps, scrolling
// and holds there still reach the computer; only a swipe inwards is taken.

import 'dart:math';

import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_hbb/duo/duo_rail.dart';
import 'package:flutter_hbb/duo/duo_sidebar.dart';

/// How far from the edge a swipe can start.
const double kDuoEdgeZone = 24;

/// How far from the buttons, towards the middle, a swipe that puts them away can
/// start (the owner: right on them was too hard).
const double kDuoRailReach = 44;

class DuoVsync implements TickerProvider {
  const DuoVsync();
  @override
  Ticker createTicker(TickerCallback onTick) => Ticker(onTick);
}

final duoRailHide = DuoHide(); // the buttons, off to the right

/// Something that can be swiped off its edge of the screen. Distances and
/// speeds are towards that edge.
class DuoHide {
  /// 0 = on the screen, 1 = off it.
  late final position = AnimationController(
      vsync: const DuoVsync(), duration: const Duration(milliseconds: 260));

  bool _hidden = false;

  /// Swiped away (or on the way out).
  bool get hidden => _hidden;

  /// The finger moved [dx] outwards; the buttons travel [width].
  void drag(double dx, double width) {
    position.value += dx / max(1.0, width);
  }

  /// The finger lifted, moving outwards at [speed] points per second.
  /// A fifth of the way, or a small flick, is enough: there is little room
  /// between the buttons and the edge of the screen.
  void drop(double speed) {
    if (speed.abs() > 150) {
      set(speed > 0);
    } else {
      set(position.value > (_hidden ? 0.8 : 0.2));
    }
  }

  void set(bool hide) {
    if (hide != _hidden) HapticFeedback.selectionClick();
    _hidden = hide;
    position.animateTo(hide ? 1 : 0, curve: Curves.easeOutCubic);
  }

  /// A new session starts with the buttons on the screen.
  void reset() {
    _hidden = false;
    position.value = 0;
  }
}

enum DuoEdge { waiting, pull, leave }

/// One finger that landed at an edge a swipe can start from.
class DuoEdgeFinger {
  final int pointer;
  final Offset start;
  final Duration at;
  final Duration hold; // resting this long means press and drag instead
  final bool left; // which edge
  final bool back; // towards that edge, from further in
  final bool away; // the same, for the right edge
  double _last;
  VelocityTracker? _speed;
  DuoEdge state = DuoEdge.waiting;

  DuoEdgeFinger(PointerDownEvent e, this.hold,
      {this.left = false, this.back = false, this.away = false})
      : pointer = e.pointer,
        start = e.localPosition,
        at = e.timeStamp,
        _last = e.localPosition.dx;

  static bool inZone(Offset p, double width) => p.dx >= width - kDuoEdgeZone;
  static bool inLeftZone(Offset p) => p.dx <= kDuoEdgeZone;

  /// Decides what the finger is doing. Returns how far it moved sideways
  /// since the last time while pulling.
  double move(PointerMoveEvent e) {
    if (state == DuoEdge.waiting) {
      final d = e.localPosition - start;
      if (d.distance < 8) return 0;
      state = (left && !back || away ? d.dx > 0 : d.dx < 0) &&
              d.dx.abs() > d.dy.abs() &&
              e.timeStamp - at < hold
          ? DuoEdge.pull
          : DuoEdge.leave;
    }
    if (state != DuoEdge.pull) return 0;
    (_speed ??= VelocityTracker.withKind(e.kind))
        .addPosition(e.timeStamp, e.localPosition);
    final dx = e.localPosition.dx - _last;
    _last = e.localPosition.dx;
    return dx;
  }

  double get speed => _speed?.getVelocity().pixelsPerSecond.dx ?? 0;
}

/// For when RustDesk's own touch handling is on (a mouse is connected, a
/// phone as host): a strip at the edge that only looks for the swipe.
class DuoEdgeStrip extends StatelessWidget {
  final Widget child;
  const DuoEdgeStrip({super.key, required this.child});

  @override
  Widget build(BuildContext context) => Stack(children: [
        Positioned.fill(child: child),
        for (final left in const [false, true])
          Positioned(
            top: 0,
            bottom: 0,
            left: left ? 0 : null,
            right: left ? null : 0,
            width: kDuoEdgeZone,
            child: left ? const _SidebarStrip() : _strip(),
          ),
      ]);

  Widget _strip() => AnimatedBuilder(
        animation: duoRailHide.position,
        builder: (ctx, _) {
          final on = duoFullScreen && duoRailHide.hidden;
          final w = duoRailColumnWidth(MediaQuery.of(ctx));
          return GestureDetector(
            behavior: HitTestBehavior.translucent,
            onHorizontalDragUpdate:
                on ? (d) => duoRailHide.drag(d.delta.dx, w) : null,
            onHorizontalDragEnd: on
                ? (d) => duoRailHide.drop(d.velocity.pixelsPerSecond.dx)
                : null,
          );
        },
      );
}

class _SidebarStrip extends StatelessWidget {
  const _SidebarStrip();

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: DuoSidebar.instance,
        builder: (_, __) {
          final on = DuoSidebar.instance.usable;
          return GestureDetector(
            behavior: HitTestBehavior.translucent,
            onHorizontalDragUpdate:
                on ? (d) => DuoSidebar.instance.drag(d.delta.dx) : null,
            onHorizontalDragEnd: on
                ? (d) => DuoSidebar.instance.drop(d.velocity.pixelsPerSecond.dx)
                : null,
            onHorizontalDragCancel: on ? DuoSidebar.instance.cancel : null,
          );
        },
      );
}
