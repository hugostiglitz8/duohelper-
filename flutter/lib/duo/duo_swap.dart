// DuoDesk: the rail's windows button swaps windows like iOS swaps apps: the one
// in use slides away as a card and the next one slides in beside it (the owner's
// idea). The Mac switches underneath meanwhile. What slides are pictures: the
// desktop as we just saw it, and the next window as we last saw it, or as
// DuoDisplay photographed it (asked for ahead, see [DuoSwap.ahead]). They stay
// until the computer's own picture has changed, then clear.

import 'dart:async';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_hbb/duo/duo_freeze.dart';
import 'package:flutter_hbb/duo/duo_rail_hide.dart';
import 'package:flutter_hbb/duo/duo_shots.dart';
import 'package:flutter_hbb/duo/duo_windows.dart';
import 'package:flutter_hbb/models/model.dart';

/// One side of the swap: the whole desktop, or only the window.
class DuoSwapPicture {
  final ui.Image? desktop;
  final DuoShot? window;
  const DuoSwapPicture({this.desktop, this.window});
  bool get isEmpty => desktop == null && window == null;
}

class DuoSwap extends ChangeNotifier {
  static final DuoSwap instance = DuoSwap._();
  DuoSwap._();

  static const _slide = Duration(milliseconds: 380);

  /// Never in the way for longer than this, whatever the computer does.
  static const _longest = Duration(milliseconds: 1300);
  static const _kept = 8;

  late final move = AnimationController(vsync: const DuoVsync());
  late final clear = AnimationController(
      vsync: const DuoVsync(), duration: const Duration(milliseconds: 150));

  DuoSwapPicture? from, to;
  int direction = 1; // 1: the new one comes from the right
  Rect? desktop; // where the picture is, in the desktop's area

  /// How each window looked when we left it, the last one at the end.
  final Map<int, ui.Image> _seen = {};
  ui.Image? _live; // ours to dispose
  ImageModel? _images;
  int _run = 0, _target = 0;
  bool _confirmed = false, _changed = false, _slid = false;
  Timer? _limit, _ahead;

  bool get active => to != null;

  /// Call before the switch itself. Without pictures nothing moves.
  void start(FFI ffi, DuoCard was, DuoCard next, {int direction = 1}) {
    if (was.n == next.n) return;
    final windows = DuoWindows.instance;
    // Tapped again on the way: what was coming in is what leaves now.
    final coming = active && _target == was.n ? to : null;
    _stop();
    ui.Image? live;
    if (coming == null) {
      try {
        live = ffi.imageModel.image?.clone();
      } catch (_) {} // none yet
    }
    final out =
        coming ?? DuoSwapPicture(desktop: live, window: windows.shot(was));
    final seen = _seen[next.n];
    final size = live ?? out.desktop;
    // From before the screen changed its shape: no use any more.
    final fits = seen != null &&
        (size == null ||
            (seen.width / seen.height - size.width / size.height).abs() < 0.02);
    final into =
        DuoSwapPicture(desktop: fits ? seen : null, window: windows.shot(next));
    if (live != null) _remember(was.n, live);
    if (out.isEmpty || into.isEmpty) {
      live?.dispose();
      return;
    }
    _live = live;
    from = out;
    to = into;
    _target = next.n;
    this.direction = direction;
    desktop = duoPictureRect(ffi);
    final run = ++_run;
    _confirmed = windows.sample;
    _changed = _slid = false;
    _images = ffi.imageModel..addListener(_newPicture);
    clear.value = 0;
    move
      ..duration = _slide
      ..forward(from: 0).whenComplete(() {
        if (run != _run) return;
        _slid = true;
        _maybeDone();
      });
    _limit = Timer(_longest, () {
      if (run == _run) _done();
    });
    notifyListeners();
  }

  void _newPicture() {
    _changed = true;
    _maybeDone();
  }

  /// The computer says which window is in front.
  void inFront(int n) {
    if (!active || n != _target) return;
    _confirmed = true;
    _maybeDone();
  }

  void _maybeDone() {
    if (!_slid || !_confirmed || !(_changed || DuoWindows.instance.sample)) {
      return;
    }
    // The word travels faster than the picture.
    final run = _run;
    Timer(const Duration(milliseconds: 120), () {
      if (run == _run) _done();
    });
  }

  void _done() {
    if (!active || clear.isAnimating) return;
    final run = _run;
    clear.forward(from: 0).whenComplete(() {
      if (run == _run) _stop();
    });
  }

  void _stop() {
    _run++;
    _limit?.cancel();
    _images?.removeListener(_newPicture);
    _images = null;
    move.stop();
    clear.stop();
    from = to = null;
    notifyListeners();
    // Still being drawn in this frame.
    final old = _live;
    _live = null;
    if (old != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
    }
  }

  /// Half the size is plenty for something that moves.
  Future<void> _remember(int n, ui.Image image) async {
    final rec = ui.PictureRecorder();
    final w = image.width ~/ 2, h = image.height ~/ 2;
    if (w < 1 || h < 1) return;
    Canvas(rec).drawImageRect(
        image,
        Rect.fromLTWH(0, 0, image.width * 1.0, image.height * 1.0),
        Rect.fromLTWH(0, 0, w * 1.0, h * 1.0),
        Paint()..filterQuality = FilterQuality.medium);
    final picture = rec.endRecording();
    try {
      final small = await picture.toImage(w, h);
      _drop(n);
      _seen[n] = small;
      while (_seen.length > _kept) {
        _drop(_seen.keys.first);
      }
    } finally {
      picture.dispose();
    }
  }

  void _drop(int n) {
    final old = _seen.remove(n);
    if (old == null) return;
    if (identical(from?.desktop, old) || identical(to?.desktop, old)) return;
    WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
  }

  /// The windows in front changed: get the picture of the one a tap would
  /// bring, once things are quiet.
  void ahead() {
    _ahead?.cancel();
    _ahead = Timer(const Duration(milliseconds: 700), () {
      final w = DuoWindows.instance;
      final next = w.nextUp;
      if (next != null) w.askShot(next);
    });
  }

  void reset() {
    _ahead?.cancel();
    _stop();
    for (final n in _seen.keys.toList()) {
      _drop(n);
    }
  }
}

/// Lies over the desktop, under the buttons.
class DuoSwapLayer extends StatelessWidget {
  const DuoSwapLayer({super.key});

  @override
  Widget build(BuildContext context) {
    final swap = DuoSwap.instance;
    return IgnorePointer(
      child: AnimatedBuilder(
        animation: Listenable.merge([swap, swap.move, swap.clear]),
        builder: (context, _) {
          final from = swap.from, to = swap.to;
          if (from == null || to == null) return const SizedBox.shrink();
          return Opacity(
            opacity: 1 - swap.clear.value,
            child: ClipRect(
              child: LayoutBuilder(builder: (context, box) {
                final area = Offset.zero & box.biggest;
                final at = swap.desktop ?? area;
                final t = Curves.easeInOutCubic.transform(swap.move.value);
                // Both step back a little on the way.
                final back = sin(pi * t);
                final step = (area.width + 28) * swap.direction;
                return Stack(clipBehavior: Clip.none, children: [
                  const Positioned.fill(
                      child: ColoredBox(color: Color(0xFF101217))),
                  _card(from, at, area, -step * t, back),
                  _card(to, at, area, step * (1 - t), back),
                ]);
              }),
            ),
          );
        },
      ),
    );
  }

  Widget _card(DuoSwapPicture p, Rect at, Rect area, double dx, double back) =>
      Positioned.fromRect(
        rect: area,
        child: Transform.translate(
          offset: Offset(dx * (1 - 0.1 * back), 0),
          child: Transform.scale(
            scale: 1 - 0.1 * back,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(30 * back),
              child: Stack(clipBehavior: Clip.none, children: [
                const Positioned.fill(
                    child: ColoredBox(color: Color(0xFF24262C))),
                Positioned.fromRect(rect: at, child: _picture(p)),
              ]),
            ),
          ),
        ),
      );

  Widget _picture(DuoSwapPicture p) {
    final desktop = p.desktop, window = p.window;
    if (desktop != null) {
      return RawImage(
          image: desktop,
          fit: BoxFit.fill,
          filterQuality: FilterQuality.medium);
    }
    // A window fills the desktop, or will when it is in front: a picture from
    // before that has another shape, and would leave a gap. A small one (these
    // pictures are at 2x, the big ones 1400 on their long side) stays small.
    final long = max(window!.width, window.height);
    final small =
        long < 1390 && (long - 900).abs() > 2 && (long - 480).abs() > 2;
    return Image.memory(window.jpg,
        fit: small ? BoxFit.none : BoxFit.cover,
        scale: small ? 2 : 1,
        alignment: small ? Alignment.center : Alignment.topCenter,
        gaplessPlayback: true,
        filterQuality: FilterQuality.medium);
  }
}
