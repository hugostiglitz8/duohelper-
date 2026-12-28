// DuoDesk: the rail's windows button, only there while the app in front has more
// than one window. Two sheets as for Safari's tabs on iOS, with the number of
// windows on a red badge. the owner's design:
//   tap         the next window slides in (duo_swap.dart)
//   double tap  the windows spread out in a row (duo_cards.dart), so a tap has
//               to wait a moment
//   hold        the windows as a column of pictures beside the rail, the first
//               one beside the button and the others above it. Slide along it:
//               the one at the finger grows. Further up the column comes
//               down, if there are more. Let go to switch.

import 'dart:math';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/duo/duo_actions.dart';
import 'package:flutter_hbb/duo/duo_apps.dart';
import 'package:flutter_hbb/duo/duo_cards.dart';
import 'package:flutter_hbb/duo/duo_icons.dart';
import 'package:flutter_hbb/duo/duo_rail.dart';
import 'package:flutter_hbb/duo/duo_swap.dart';
import 'package:flutter_hbb/duo/duo_windows.dart';
import 'package:flutter_hbb/models/model.dart';

/// Where the column goes: the first window beside the button at [base], the
/// others above it, up to [top]. More than fit there come down ([scroll]) while
/// the finger is further up.
class DuoWindowColumn {
  final int n;
  final double base, top, pitch;
  double scroll = 0;
  DuoWindowColumn(
      {required this.n,
      required this.base,
      required this.top,
      this.pitch = 112});

  static const double gap = 10;

  double middle(int i) => base - i * pitch + scroll;
  int at(double y) => ((base + scroll - y) / pitch).round().clamp(0, n - 1);

  /// Until the last one is all in view.
  double get maxScroll => max(0, top + pitch / 2 - (base - (n - 1) * pitch));

  /// Points per second with the finger at [y]: faster nearer the top, and back
  /// again near the button.
  double speed(double y) {
    if (maxScroll == 0) return 0;
    // From about the second window up (the owner: near the top was too far to
    // reach), slowly at first so those there can still be picked.
    final zone = min(330.0, (base - top) * 0.65);
    final up = ((top + zone - y) / zone).clamp(0.0, 1.0);
    if (up > 0) return (0.25 + 4.4 * up * sqrt(up)) * pitch;
    final low = min(130.0, pitch * 0.7);
    final down = ((y - (base - low)) / low).clamp(0.0, 1.0);
    return down > 0 ? -(0.6 + 4 * down) * pitch : 0;
  }

  /// [seconds] with the finger at [y].
  void run(double y, double seconds) =>
      scroll = (scroll + speed(y) * seconds).clamp(0.0, maxScroll);

  /// The one at the finger is a third bigger, its neighbours a little.
  double scale(int i, double y) {
    final d = (y - middle(i)) / pitch;
    return 1 + 0.34 * exp(-d * d * 1.6);
  }
}

/// The first window goes beside the button, unless that is so high up (folded
/// rail, open phone) that not even four fit above: then it goes lower.
double duoColumnBase(
        double button, int n, double pitch, double top, double height) =>
    min(max(button, top + (min(n, 4) - 0.5) * pitch), height - pitch / 2 - 4);

/// How far the others move aside for the one at the finger.
double duoColumnShift(DuoWindowColumn c, int i, double y) =>
    ((c.middle(i) - y) / c.pitch).clamp(-1.0, 1.0) * c.pitch * 0.2;

/// The open column, as it is drawn.
class _Slide extends ChangeNotifier {
  final List<DuoCard> all;
  final DuoWindowColumn column;
  final int now; // the window in use
  double y;
  double grow = 0; // 0 until the finger slides, then quickly 1
  bool moved = false;
  _Slide(this.all, this.column, this.now) : y = column.base;

  int get picked => moved ? column.at(y) : now;
  void changed() => notifyListeners();
}

class DuoWindowsButton extends StatefulWidget {
  final FFI ffi;
  const DuoWindowsButton({super.key, required this.ffi});

  @override
  State<DuoWindowsButton> createState() => _DuoWindowsButtonState();
}

class _DuoWindowsButtonState extends State<DuoWindowsButton>
    with SingleTickerProviderStateMixin {
  OverlayEntry? _entry;
  _Slide? _slide;
  late final Ticker _ticker;
  Duration _ticked = Duration.zero;
  Offset _from = Offset.zero;

  DuoWindows get windows => DuoWindows.instance;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_tick);
  }

  void _start(LongPressStartDetails d) {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || windows.frontAll.length < 2) return;
    final all = windows.frontAll.take(16).toList(); // pictures of 16, too
    final mq = MediaQuery.of(context);
    final at = box.localToGlobal(Offset.zero) & box.size;
    final pitch = duoPhoneOpen ? 124.0 : 104.0;
    final slide = _slide = _Slide(
        all,
        DuoWindowColumn(
            n: all.length,
            base: duoColumnBase(
                at.center.dy, all.length, pitch, 12, mq.size.height),
            top: 12,
            pitch: pitch),
        max(0, all.indexWhere((c) => c.n == windows.front)));
    _from = d.globalPosition;
    HapticFeedback.mediumImpact();
    windows.askFrontShots();
    final right = mq.size.width - at.left + 12;
    _entry = OverlayEntry(
        builder: (_) => IgnorePointer(
              child: Material(
                type: MaterialType.transparency,
                child: _Column(slide: slide, right: right),
              ),
            ));
    Overlay.of(context, rootOverlay: true).insert(_entry!);
  }

  void _move(LongPressMoveUpdateDetails d) {
    final s = _slide;
    if (s == null) return;
    // Letting go without sliding changes nothing.
    if (!s.moved && (d.globalPosition - _from).distance < 8) return;
    final was = s.picked;
    if (!s.moved) {
      s.moved = true;
      _ticked = Duration.zero;
      _ticker.start();
    }
    s.y = d.globalPosition.dy;
    _show(s, was);
  }

  /// Keeps going while the finger rests further up.
  void _tick(Duration t) {
    final s = _slide;
    if (s == null) return;
    final dt = min(0.05, (t - _ticked).inMicroseconds / 1e6);
    _ticked = t;
    final was = s.picked, scroll = s.column.scroll, grow = s.grow;
    s.column.run(s.y, dt);
    s.grow = min(1, grow + dt / 0.13);
    if (s.column.scroll != scroll || s.grow != grow) _show(s, was);
  }

  void _show(_Slide s, int was) {
    if (s.picked != was) HapticFeedback.selectionClick();
    s.changed();
  }

  void _end({bool pick = true}) {
    final s = _slide;
    if (s == null) return;
    _slide = null;
    _ticker.stop();
    _entry?.remove();
    _entry = null;
    final c = s.all[s.picked];
    if (pick && s.moved && c.n != windows.front) {
      _swapTo(c, s.picked > s.now ? 1 : -1);
    }
  }

  void _swapTo(DuoCard c, int direction) {
    final was = windows.inUse;
    if (was != null && !MediaQuery.of(context).disableAnimations) {
      DuoSwap.instance.start(widget.ffi, was, c, direction: direction);
    }
    windows.activate(c);
  }

  late final _taps = DuoTaps()
    ..single = () {
      if (!mounted) return;
      HapticFeedback.selectionClick();
      final next = windows.nextUp;
      if (next != null) _swapTo(next, 1);
    }
    ..double = () => duoOpenCards(context, widget.ffi, app: windows.frontApp);

  @override
  void dispose() {
    _taps.dispose();
    // Its last window but one closed under the finger.
    final e = _entry;
    _entry = null;
    _slide = null;
    _ticker.dispose();
    if (e != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => e.remove());
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final n = windows.frontAll.length;
    return Semantics(
      label: '$n windows',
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
                    ..onTap = _taps.tap),
          LongPressGestureRecognizer:
              GestureRecognizerFactoryWithHandlers<LongPressGestureRecognizer>(
                  () => LongPressGestureRecognizer(
                      duration: const Duration(milliseconds: 320)),
                  (r) => r
                    ..onLongPressStart = _start
                    ..onLongPressMoveUpdate = _move
                    ..onLongPressEnd = ((_) => _end())
                    ..onLongPressCancel = (() => _end(pick: false))),
        },
        child: SizedBox(
          width: kDuoCapsuleWidth,
          height: kDuoCapsuleWidth,
          child:
              Center(child: ExcludeSemantics(child: DuoWindowsIcon(count: n))),
        ),
      ),
    );
  }
}

/// Safari's two sheets, with the number on a red badge as iOS puts it on a
/// button: over the icon's top right corner (the owner's screenshot).
class DuoWindowsIcon extends StatelessWidget {
  final int count;
  const DuoWindowsIcon({super.key, required this.count});

  @override
  Widget build(BuildContext context) {
    const size = kDuoRailIconSize;
    return SizedBox.square(
      dimension: size,
      child: Stack(clipBehavior: Clip.none, children: [
        const DuoSvgIcon(DuoSvg.windows, width: size),
        Positioned(
          // 15 round, at 27.25, 6 in the 48 x 48 button (the owner's Figma).
          right: -6.25,
          top: -6,
          child: Container(
            height: 15,
            constraints: const BoxConstraints(minWidth: 15),
            padding: const EdgeInsets.symmetric(horizontal: 4),
            alignment: Alignment.center,
            decoration: BoxDecoration(
                color: const Color(0xFFFF3B30),
                borderRadius: BorderRadius.circular(9)),
            child: Text('$count',
                textScaler: TextScaler.noScaling,
                style: const TextStyle(
                    height: 1,
                    color: Colors.white,
                    fontSize: 11,
                    fontWeight: FontWeight.w600)),
          ),
        ),
      ]),
    );
  }
}

class _Column extends StatelessWidget {
  final _Slide slide;
  final double right;
  const _Column({required this.slide, required this.right});

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 1),
        duration: const Duration(milliseconds: 170),
        curve: Curves.easeOutCubic,
        builder: (_, t, child) => Opacity(
          opacity: t,
          child: Transform.translate(
              offset: Offset(24 * (1 - t), 0), child: child),
        ),
        child: AnimatedBuilder(
          animation: Listenable.merge([slide, DuoWindows.instance]),
          builder: (context, _) {
            final sel = slide.picked;
            // The one at the finger lies on top.
            final order = [for (var i = 0; i < slide.all.length; i++) i]
              ..sort((a, b) => (b - sel).abs().compareTo((a - sel).abs()));
            return Stack(children: [
              const Positioned.fill(child: ColoredBox(color: Colors.black38)),
              for (final i in order) _tile(context, i, i == sel),
            ]);
          },
        ),
      );

  Widget _tile(BuildContext context, int i, bool on) {
    final column = slide.column, y = slide.y, grow = slide.grow;
    final c = slide.all[i], shot = DuoWindows.instance.shot(c);
    final k = 1 + (column.scale(i, y) - 1) * grow;
    final screen = MediaQuery.of(context).size;
    final h = (column.pitch - DuoWindowColumn.gap) * k;
    final shape =
        shot == null ? screen.aspectRatio : shot.width / max(1, shot.height);
    // Not over the whole screen for a wide window.
    final w = (h * shape)
        .clamp(h * 0.6, max(h * 0.6, min(h * 1.7, screen.width - right - 12)))
        .toDouble();
    return Positioned(
      right: right,
      top: column.middle(i) + duoColumnShift(column, i, y) * grow - h / 2,
      width: w,
      height: h,
      child: Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: const Color(0xFF2A2C32),
          borderRadius: BorderRadius.circular(10 * k),
          boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 12)],
        ),
        foregroundDecoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10 * k),
          border: Border.all(
              color: on
                  ? Colors.white
                  : i == slide.now
                      ? Colors.white60
                      : Colors.white24,
              width: on ? 2 : 0.7),
        ),
        child: Stack(fit: StackFit.expand, children: [
          if (shot != null)
            Image.memory(shot.jpg,
                fit: BoxFit.cover,
                alignment: Alignment.topCenter,
                gaplessPlayback: true,
                filterQuality: FilterQuality.medium)
          else
            Center(
                child: DuoAppIcon(
                    id: c.app.id, name: c.app.name, size: min(34, h * 0.5))),
          if (c.title.isNotEmpty && h > 40)
            Align(
              alignment: Alignment.bottomCenter,
              child: Container(
                width: double.infinity,
                color: Colors.black.withOpacity(on ? 0.75 : 0.5),
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                child: Text(c.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                        color: Colors.white,
                        fontSize: on ? 13 : 10,
                        fontWeight: FontWeight.w500)),
              ),
            ),
        ]),
      ),
    );
  }
}
