// DuoDesk: Show Touches, a developer setting (the owner, 2026-12-28). A translucent
// circle under every finger, which goes with it and fades when it lifts, for
// screen recordings and for seeing what a gesture did.
//
// It only looks on: DuoIslandBinding shows it each event as iOS gives it, before
// anything is done with it, and the circles take no touches. So they are where the
// finger is on the glass, also beside the session on a regular iPhone. Fingers on
// iOS's own keyboard don't come to the app, so there is nothing to show for them.

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_hbb/duo/duo_island.dart';
import 'package:flutter_hbb/models/platform_model.dart';

const kDuoOptionShowTouches = 'duo-show-touches'; // 'Y' = on

/// The `device` of a tap that the app makes itself: no finger is there.
const kDuoNoFinger = -1;

class DuoTouches extends ChangeNotifier {
  DuoTouches._();
  static final instance = DuoTouches._();

  static const fade = Duration(milliseconds: 300);

  final on = ValueNotifier<bool>(false);

  void load() => on.value =
      bind.mainGetLocalOption(key: kDuoOptionShowTouches) == 'Y';

  Future<void> setOn(bool v) async {
    _fingers.clear();
    on.value = v;
    await bind.mainSetLocalOption(
        key: kDuoOptionShowTouches, value: v ? 'Y' : '');
  }

  final _fingers = <int, DuoFinger>{};
  Iterable<DuoFinger> get fingers => _fingers.values;
  bool get fading => _fingers.values.any((f) => f.lifted);

  /// An event with its place on the glass.
  void saw(PointerEvent e) {
    if (!on.value || e.device == kDuoNoFinger) return;
    if (e.kind != PointerDeviceKind.touch &&
        e.kind != PointerDeviceKind.stylus) {
      return;
    }
    final f = _fingers[e.pointer];
    if (e is PointerDownEvent) {
      _fingers[e.pointer] = DuoFinger(e.position);
    } else if (f == null || f.lifted) {
      return;
    } else if (e is PointerMoveEvent) {
      f.at = e.position;
    } else if (e is PointerUpEvent) {
      f.at = e.position;
      f.lifted = true;
    } else if (e is PointerCancelEvent) {
      f.lifted = true; // iOS took it, and says no place
    } else {
      return;
    }
    notifyListeners();
  }

  void _fadeBy(Duration time) {
    _fingers.removeWhere((_, f) {
      if (f.lifted) f.shows -= time.inMicroseconds / fade.inMicroseconds;
      return f.shows <= 0;
    });
    notifyListeners();
  }
}

class DuoFinger {
  Offset at;
  bool lifted = false;
  double shows = 1; // down to 0 after lifting
  DuoFinger(this.at);
}

/// The app, with the circles over all of it.
class DuoTouchCircles extends StatefulWidget {
  final Widget child;
  const DuoTouchCircles({super.key, required this.child});

  @override
  State<DuoTouchCircles> createState() => _DuoTouchCirclesState();
}

class _DuoTouchCirclesState extends State<DuoTouchCircles>
    with SingleTickerProviderStateMixin {
  final _touches = DuoTouches.instance;
  late final Ticker _ticker = createTicker(_tick);
  Duration _last = Duration.zero;

  @override
  void initState() {
    super.initState();
    _ticker; // now: dispose is too late to make it
    _touches.load();
    _touches.addListener(_changed);
  }

  @override
  void dispose() {
    _touches.removeListener(_changed);
    _ticker.dispose();
    super.dispose();
  }

  void _changed() {
    if (_ticker.isActive || !_touches.fading) return;
    _last = Duration.zero;
    _ticker.start();
  }

  void _tick(Duration now) {
    final by = now - _last;
    _last = now;
    _touches._fadeBy(by);
    if (!_touches.fading) _ticker.stop();
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
        valueListenable: _touches.on,
        child: widget.child,
        // The app stays the first of the stack, so that it doesn't start over.
        builder: (_, on, child) => Stack(
          alignment: Alignment.topLeft,
          fit: StackFit.passthrough,
          clipBehavior: Clip.none,
          children: [
            child!,
            if (on)
              Positioned.fill(
                child: IgnorePointer(
                  child: RepaintBoundary(
                    child: CustomPaint(painter: _Circles(_touches)),
                  ),
                ),
              ),
          ],
        ),
      );
}

class _Circles extends CustomPainter {
  final DuoTouches touches;
  _Circles(this.touches) : super(repaint: touches);

  static const radius = 24.0;

  @override
  void paint(Canvas canvas, Size size) {
    final room = duoIslandNow.topLeft;
    for (final f in touches.fingers) {
      final at = f.at - room;
      Color c(int rgb, double opacity) =>
          Color(rgb).withOpacity(opacity * f.shows.clamp(0, 1));
      // Gray with a light and a dark ring: seen on white and on black.
      canvas.drawCircle(at, radius, Paint()..color = c(0xFF8E8E93, 0.45));
      canvas.drawCircle(
          at,
          radius,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2
            ..color = c(0xFFFFFFFF, 0.8));
      canvas.drawCircle(
          at,
          radius + 1.5,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1
            ..color = c(0xFF000000, 0.35));
    }
  }

  @override
  bool shouldRepaint(_Circles old) => false;
}

/// The switch, in DuoDesk Settings and in the remote's.
class DuoShowTouchesSwitch extends StatelessWidget {
  const DuoShowTouchesSwitch({super.key});

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
        valueListenable: DuoTouches.instance.on,
        builder: (_, on, __) => SwitchListTile.adaptive(
          contentPadding: const EdgeInsets.symmetric(horizontal: 20),
          title: const Text('Show Touches',
              style: TextStyle(color: Colors.white, fontSize: 17)),
          subtitle: const Text('Developer: a circle under each finger',
              style: TextStyle(color: Colors.white60, fontSize: 13)),
          value: on,
          onChanged: DuoTouches.instance.setOn,
        ),
      );
}
