// DuoDesk: a button in the rail that scrolls the page under the pointer: hold it
// and slide up or down, the further the faster (the owner, 2026-12-27). Or hold it
// with one thumb and slide the other on the picture: the page goes along with
// that one, as with two fingers (the owner, 2026-12-27).
//
// In mouse mode only. On a regular iPhone in desktop mode always: two fingers
// move the picture there. On the Duo two fingers scroll, so it is only behind a
// setting, to try it ("probably won't make it into the final duo build").

import 'dart:math';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/duo/duo_actions.dart';
import 'package:flutter_hbb/duo/duo_desktop.dart';
import 'package:flutter_hbb/duo/duo_gesture_engine.dart';
import 'package:flutter_hbb/duo/duo_gestures.dart';
import 'package:flutter_hbb/duo/duo_island.dart';
import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_hbb/models/platform_model.dart';

const kDuoOptionScrollButton = 'duo-scroll-button'; // 'Y' = on the Duo too

bool? _onDuo;
bool get duoScrollOnDuo =>
    _onDuo ??= bind.mainGetLocalOption(key: kDuoOptionScrollButton) == 'Y';

Future<void> setDuoScrollOnDuo(bool on) async {
  _onDuo = on;
  await bind.mainSetLocalOption(
      key: kDuoOptionScrollButton, value: on ? 'Y' : '');
}

bool duoShowsScrollButton(FFI ffi) =>
    !ffi.ffiModel.touchMode &&
    (duoOnRegularPhone ? DuoDesktop.on : duoScrollOnDuo);

/// Points a second for a thumb that is [slid] points from where it came down.
/// Below it: down the page.
double duoScrollSpeed(double slid) {
  const still = 8, most = 3500.0;
  final d = slid.abs() - still;
  return d <= 0 ? 0 : slid.sign * min(most, 1.6 * pow(d, 1.5));
}

/// The button is held, and what another finger does meanwhile.
class DuoScrollHold {
  static bool _held = false, _other = false;

  /// Another finger comes down on the picture. True: it scrolls. The one on the
  /// button only holds from then on.
  static bool other() => _held && (_other = true);
}

class DuoScrollButton extends StatefulWidget {
  final FFI ffi;
  final DuoGestureSink? sink; // for tests
  const DuoScrollButton({super.key, required this.ffi, this.sink});

  @override
  State<DuoScrollButton> createState() => _DuoScrollButtonState();
}

class _DuoScrollButtonState extends State<DuoScrollButton>
    with SingleTickerProviderStateMixin {
  late final DuoGestureSink _sink = widget.sink ?? duoPageSink(widget.ffi);
  late final Ticker _ticker;
  Duration _last = Duration.zero;
  double _slid = 0;
  bool _held = false;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_tick);
  }

  void _tick(Duration now) {
    final dt = (now - _last).inMicroseconds / 1e6;
    _last = now;
    final v = DuoScrollHold._other ? 0.0 : duoScrollSpeed(_slid);
    if (v == 0 || dt <= 0) return;
    // As fingers that push the page up. The thumb means the direction itself,
    // whatever "natural" says.
    final by = -v * min(dt, 0.05);
    _sink.scroll(Offset(0, DuoGestureSettings.natural ? by : -by));
  }

  void _down(_) {
    DuoScrollHold._held = true;
    DuoScrollHold._other = false;
  }

  void _start(DragStartDetails d) {
    HapticFeedback.selectionClick();
    // Or the page that the other finger left gliding would stop.
    if (!DuoScrollHold._other) _sink.touched();
    _slid = 0;
    _last = Duration.zero;
    _ticker
      ..stop()
      ..start();
    setState(() => _held = true);
  }

  void _stop() {
    if (!_held) return;
    _ticker.stop();
    _sink.scrollEnd(Offset.zero); // it stops with the thumb
    if (!DuoScrollHold._other) _sink.touched();
    setState(() => _held = false);
  }

  void _slide(DragUpdateDetails d) {
    final was = duoScrollSpeed(_slid).sign;
    _slid += d.delta.dy;
    if (duoScrollSpeed(_slid).sign != was) setState(() {});
  }

  @override
  void dispose() {
    _ticker.dispose();
    DuoScrollHold._held = false;
    if (_held) _sink.touched();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final way = _held && !DuoScrollHold._other ? duoScrollSpeed(_slid).sign : 0;
    return Semantics(
      label: 'Scroll',
      button: true,
      child: Listener(
          onPointerDown: _down,
          onPointerUp: (_) => DuoScrollHold._held = false,
          onPointerCancel: (_) => DuoScrollHold._held = false,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            // Count from where the thumb came down.
            dragStartBehavior: DragStartBehavior.down,
            onTap: () {
              if (DuoScrollHold._other) return;
              showToast('Hold it and slide up or down to scroll');
            },
            onVerticalDragStart: _start,
            onVerticalDragUpdate: _slide,
            onVerticalDragEnd: (_) => _stop(),
            onVerticalDragCancel: _stop,
            child: SizedBox(
              width: kDuoCapsuleWidth,
              height: kDuoRailButtonHeight,
              child: Center(
                  child: DuoRailButton.materialIcon(way > 0
                      ? Icons.keyboard_double_arrow_down
                      : way < 0
                          ? Icons.keyboard_double_arrow_up
                          : Icons.unfold_more)),
            ),
          )),
    );
  }
}
