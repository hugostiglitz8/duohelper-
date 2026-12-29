// The dock with more apps than fit: it never comes to rest with whole icons
// only (the owner: "too clean", nothing tells there are more). On each side with
// more apps, one shows in part and fades towards the edge.

import 'dart:math';

import 'package:flutter/physics.dart';
import 'package:flutter/widgets.dart';

/// How much of a cell shows of the last app when the dock is at one end.
const double _kPeek = 0.7;

/// The row in the dock: how wide each part is and what fits.
class DuoDockRow {
  static const double pad = 10;

  /// Widths from right to left, the way it scrolls (0 = its right end, which is
  /// what shows first; from left to right in the one for Windows); [icon] says which are no separator line.
  List<double> widths = const [];
  List<bool> icon = const [];
  double view = 0;

  double get content => widths.fold(pad * 2, (a, w) => a + w);
  double get end => max(0, content - view);

  /// The width of an app, near [cell], with which a part of one shows at the
  /// edge. [cell] itself if everything fits.
  static double cellFor(double cell, double view, int apps, double rest) {
    if (apps * cell + rest + pad * 2 <= view) return cell;
    final room = view - pad;
    final whole = max(1, (room / cell - _kPeek).round());
    return room / (whole + _kPeek);
  }

  /// Scrolled to [at]: is an app cut off well on each side that has more?
  bool peeks(double at) {
    final right = at + view;
    var left = pad;
    for (var i = 0; i < widths.length; i++) {
      final w = widths[i], next = left + w;
      bool well(double shown) =>
          icon[i] && shown >= w * 0.33 && shown <= w * 0.75;
      if (at > 1 && left <= at && at < next && !well(next - at)) return false;
      if (at < end - 1 &&
          left < right &&
          right <= next &&
          !well(right - left)) {
        return false;
      }
      left = next;
    }
    return true;
  }

  /// The place nearest to [at] to stop at.
  double rest(double at) {
    at = at.clamp(0.0, end);
    for (final e in [0.0, end]) {
      if ((at - e).abs() < 14) return e;
    }
    for (var d = 0.0; d < 60; d++) {
      for (final x in [at - d, at + d]) {
        if (x > 0 && x < end && peeks(x)) return x;
      }
      if (at - d <= 0) return 0;
      if (at + d >= end) return end;
    }
    return at;
  }
}

/// Glides as usual, but stops where [row] says. The row is changed in place:
/// a scroll view keeps its first physics.
class DuoDockPhysics extends BouncingScrollPhysics {
  final DuoDockRow row;
  const DuoDockPhysics(this.row, {super.parent});

  @override
  DuoDockPhysics applyTo(ScrollPhysics? ancestor) =>
      DuoDockPhysics(row, parent: buildParent(ancestor));

  @override
  Simulation? createBallisticSimulation(ScrollMetrics p, double velocity) {
    final usual = super.createBallisticSimulation(p, velocity);
    if (p.outOfRange || row.end <= 0) return usual;
    final fast = velocity.abs() >= minFlingVelocity;
    final to =
        fast ? FrictionSimulation(0.135, p.pixels, velocity).finalX : p.pixels;
    // All the way, with the bounce.
    if (to <= p.minScrollExtent || to >= p.maxScrollExtent) return usual;
    final stop = row.rest(to);
    final tolerance = toleranceFor(p);
    if ((stop - p.pixels).abs() < tolerance.distance) return null;
    if (fast && (stop - p.pixels) * velocity > 0) {
      return FrictionSimulation.through(
          p.pixels, stop, velocity, tolerance.velocity * velocity.sign);
    }
    return ScrollSpringSimulation(spring, p.pixels, stop, velocity,
        tolerance: tolerance);
  }
}

/// Fades the row at the sides that have more.
class DuoDockFade extends StatelessWidget {
  final ScrollController scroll;
  final DuoDockRow row;
  final Widget child;

  /// It scrolls from its left end.
  final bool fromLeft;
  const DuoDockFade(
      {super.key,
      required this.scroll,
      required this.row,
      this.fromLeft = false,
      required this.child});

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: scroll,
        child: child,
        builder: (_, child) => ShaderMask(
          blendMode: BlendMode.dstIn,
          shaderCallback: (r) {
            final at = scroll.hasClients && scroll.position.hasPixels
                ? scroll.offset
                : 0.0;
            // Comes and goes over the first points of the way.
            Color edge(double more) =>
                Color.fromRGBO(255, 255, 255, 1 - (more / 12).clamp(0.0, 1.0));
            final (left, right) =
                fromLeft ? (at, row.end - at) : (row.end - at, at);
            final w = max(80.0, r.width);
            return LinearGradient(
              colors: [
                edge(left),
                const Color(0xFFFFFFFF),
                const Color(0xFFFFFFFF),
                edge(right),
              ],
              // The left end is round, so its fade starts a little further in.
              stops: [4 / w, 30 / w, 1 - 26 / w, 1],
            ).createShader(r);
          },
          child: child,
        ),
      );
}
