// DuoDesk UI preview, option "split" (with "offline full picture"): answers the
// blue button's mode as DuoDisplay would, with a drawn window. "taken": another
// one is snapped at the right already.

import 'dart:math';

import 'package:flutter/widgets.dart';
import 'package:flutter_hbb/duo/duo_frame.dart';
import 'package:flutter_hbb/duo/duo_library.dart';
import 'package:flutter_hbb/duo/duo_lights.dart';
import 'package:flutter_hbb/duo/duo_split.dart';

class DuoSampleSplit {
  static const _all = Rect.fromLTWH(0, 0, 1, 1);

  /// The window in front and the one snapped across from it, as they are drawn.
  static final windows = ValueNotifier<(Rect, Rect?)>(
      (const Rect.fromLTWH(0.2, 0.2, 0.5, 0.5), null));

  final Size screen;
  final bool taken;
  DuoSampleSplit(this.screen, {required this.taken}) {
    if (taken) windows.value = (windows.value.$1, _strip(DuoSide.right, 0.4));
    DuoLibrary.instance
      ..features = {'move', 'resize', 'unfolded', 'split', 'snap-front'}
      ..send = _got;
    _tell();
  }

  DuoSide? _at;
  Rect _from = Rect.zero;
  Offset _finger = Offset.zero;
  bool _edge = false;

  static Rect _strip(DuoSide s, double z) => switch (s) {
        DuoSide.left => Rect.fromLTWH(0, 0, z, 1),
        DuoSide.right => Rect.fromLTWH(1 - z, 0, z, 1),
        DuoSide.top => Rect.fromLTWH(0, 0, 1, z),
        DuoSide.bottom => Rect.fromLTWH(0, 1 - z, 1, z),
      };
  static DuoSide _across(DuoSide s) => switch (s) {
        DuoSide.left => DuoSide.right,
        DuoSide.right => DuoSide.left,
        DuoSide.top => DuoSide.bottom,
        DuoSide.bottom => DuoSide.top,
      };
  static List<double> _list(Rect r) => [r.left, r.top, r.width, r.height];

  void _tell() {
    final (w, other) = windows.value;
    DuoFrame.instance.handle({
      'type': 'front-frame',
      'n': 1,
      'at': _list(w),
      'clear': [_list(w)],
      'behind': true,
      'can': ['close', 'min', 'full', 'resize'],
      if (_at != null) 'dock': _at!.name,
      'pair': _at != null && other != null,
    });
  }

  void _got(Map<String, dynamic> m) {
    if (m['cmd'] != 'move') return;
    final (w, other) = windows.value;
    if (m['snap'] == true) {
      DuoMove.instance
          .handle({'type': 'move', 'ok': true, 'w': screen.width.round()});
      _finger = const Offset(0, 0.2);
      return _drop(other);
    }
    if (m['begin'] == true) {
      _from = w;
      _edge = m['edge'] == true;
      DuoMove.instance
          .handle({'type': 'move', 'ok': true, 'w': screen.width.round()});
    } else if (m['x'] case final num x) {
      final by = Offset(x / screen.width, (m['y'] as num) / screen.height);
      if (m['finger'] case [final double fx, final double fy]) {
        _finger = Offset(fx, fy);
      }
      final at = _at;
      if (_edge && at != null) {
        final z = (at.across ? _from.width : _from.height) + at.outwards(by);
        final s = z.clamp(0.2, 0.8).toDouble();
        windows.value =
            (_strip(at, s), other == null ? null : _strip(_across(at), 1 - s));
      } else {
        if (_at != null) _from = const Rect.fromLTWH(0.2, 0.2, 0.5, 0.5);
        _at = null;
        windows.value = (_from.shift(by), other);
      }
      _tell();
    } else if (m['drop'] == true && !_edge) {
      _drop(other);
    } else if (m['fill'] != null && _at != null) {
      final rest = _at!.rest(_all, _at!.edge(w));
      _at = _across(_at!);
      windows.value = (rest, w);
      _tell();
    }
  }

  void _drop(Rect? other) {
    final wide = screen.width > screen.height, p = _finger;
    final side = p.dx > 0.06 && p.dx < 0.94
        ? null
        : wide
            ? (p.dx < 0.5 ? DuoSide.left : DuoSide.right)
            : (p.dy < 0.5 ? DuoSide.top : DuoSide.bottom);
    if (side == null) return;
    _at = side;
    final z =
        other == null ? 0.5 : 1 - (side.across ? other.width : other.height);
    windows.value = (_strip(side, z), other);
    _tell();
    DuoMove.instance.handle({
      'type': 'snapped',
      'n': 1,
      'to': side.name,
      'rest': _list(side.rest(_all, side.edge(windows.value.$1))),
      'taken': other != null,
    });
  }
}

/// The two windows, on the preview's desktop.
class DuoSampleSplitWindows extends StatelessWidget {
  const DuoSampleSplitWindows({super.key});

  @override
  Widget build(BuildContext context) => IgnorePointer(
        child: LayoutBuilder(
          builder: (_, c) => ValueListenableBuilder(
            valueListenable: DuoSampleSplit.windows,
            builder: (_, both, __) => Stack(children: [
              for (final (r, color) in [
                if (both.$2 case final o?) (o, const Color(0xFF7A5C46)),
                (both.$1, const Color(0xFF3E6A8F)),
              ])
                Positioned.fromRect(
                  rect: DuoFrame.on(r, Offset.zero & c.biggest),
                  child: Container(
                    decoration: BoxDecoration(
                        color: color,
                        borderRadius: BorderRadius.circular(
                            min(12, c.biggest.shortestSide / 4))),
                  ),
                ),
            ]),
          ),
        ),
      );
}
