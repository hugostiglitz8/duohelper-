// DuoDesk on an iPad: the unfolded Duo's design (the owner, 2026-12-24), with what
// is different there:
//
//  - The sizes on the computer come from the iPad's own (duo_display_size.dart).
//  - In a small window beside another app it is like the closed Duo, always with
//    the floating buttons. There is no Dynamic Island to keep clear of, whatever
//    shape the window has.
//  - The buttons are in the middle of the side, where the hand is.
//  - A trackpad or mouse: the pointer is the computer's only over its picture
//    ([DuoMouseRegion]), and a real keyboard keeps iOS's from coming up, except
//    with the Keyboard button.
//  - iPadOS's own pointer stays visible everywhere. RustDesk's page asks for none
//    (SystemMouseCursors.none), but Flutter's iOS side (3.24.5) has no code for
//    cursors. If a later Flutter has it, our buttons need one of their own.

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_hbb/common.dart' show isIOS;
import 'package:flutter_hbb/common/widgets/remote_input.dart';
import 'package:flutter_hbb/duo/duo_monitor.dart';
import 'package:flutter_hbb/duo/duo_screen_fit.dart' show duoEdgeToEdge;
import 'package:flutter_hbb/models/input_model.dart';

bool? _pad; // what iOS says

@visibleForTesting
set duoPadForTest(bool? v) => _pad = v;

/// Asks iOS what this is; before the first session.
Future<void> duoPadAsk() async {
  if (!isIOS || _pad != null) return;
  try {
    _pad = await const MethodChannel('duo/edge').invokeMethod<bool>('pad');
  } catch (_) {
    // By its size then.
  }
}

/// This is an iPad. The unfolded Duo is 669 points wide, the smallest iPad 744;
/// a window beside another app can have any size, so iOS has to say it.
bool get duoOnPad {
  final known = _pad;
  if (known != null) return known;
  final views = WidgetsBinding.instance.platformDispatcher.views;
  if (views.isEmpty) return false;
  final v = views.first;
  return (v.physicalSize / v.devicePixelRatio).shortestSide >= 700;
}

/// For texts.
String get duoDeviceWord => duoOnPad ? 'iPad' : 'iPhone';

/// With a real keyboard iOS's doesn't come up by itself. Only on an iPad, whose
/// keyboard is mostly its cover.
bool get duoHasKeys => duoOnPad && DuoMonitor.instance.keyboard;

/// The last mouse event that reached the computer's picture.
PointerEvent? _onPicture;

PointerEvent _same(PointerEvent e) => e.original ?? e;

/// Around the computer's picture, inside [DuoMouseRegion]. What lies over it,
/// like our buttons, keeps the event from getting here.
class DuoMousePicture extends StatelessWidget {
  final Widget child;
  const DuoMousePicture({super.key, required this.child});

  static void _mark(PointerEvent e) => _onPicture = _same(e);

  @override
  Widget build(BuildContext context) => Listener(
        behavior: HitTestBehavior.opaque,
        onPointerHover: _mark,
        onPointerDown: _mark,
        onPointerMove: _mark,
        onPointerUp: _mark,
        onPointerSignal: _mark,
        onPointerPanZoomStart: _mark,
        onPointerPanZoomUpdate: _mark,
        onPointerPanZoomEnd: _mark,
        child: child,
      );
}

/// RustDesk's [RawPointerMouseRegion] sends all that a mouse does anywhere on the
/// page to the computer: a click on one of our buttons also was one behind it.
/// This one leaves those out. It also undoes the room for iOS's bars that
/// RustDesk takes off, as our picture goes to the edge.
class DuoMouseRegion extends RawPointerMouseRegion {
  DuoMouseRegion(
      {required super.inputModel, required super.child, super.cursor});

  @visibleForTesting
  static bool taken(PointerEvent e) => identical(_onPicture, _same(e));

  static T _moved<T extends PointerEvent>(T e) {
    if (!duoEdgeToEdge) return e;
    final v = WidgetsBinding.instance.platformDispatcher.views.first;
    final p = EdgeInsets.fromViewPadding(v.padding, v.devicePixelRatio);
    // (0, 0) is iOS's way to say that the mouse is gone.
    return p.topLeft == Offset.zero || e.position == Offset.zero
        ? e
        : e.copyWith(position: e.position + p.topLeft) as T;
  }

  @override
  Widget build(BuildContext context) {
    final InputModel m = inputModel;
    void Function(T) ours<T extends PointerEvent>(void Function(T) send) =>
        (e) {
          // Fingers have their own way there, and only end the mouse's time.
          if (e.kind == PointerDeviceKind.touch) return send(e);
          if (taken(e)) send(_moved(e));
        };
    return Listener(
      onPointerHover: ours(m.onPointHoverImage),
      onPointerDown: ours(m.onPointDownImage),
      onPointerUp: ours(m.onPointUpImage),
      onPointerMove: ours(m.onPointMoveImage),
      onPointerSignal: ours(m.onPointerSignalImage),
      onPointerPanZoomStart: ours(m.onPointerPanZoomStart),
      onPointerPanZoomUpdate: ours(m.onPointerPanZoomUpdate),
      onPointerPanZoomEnd: ours(m.onPointerPanZoomEnd),
      child: MouseRegion(
          cursor: m.isViewOnly
              ? MouseCursor.defer
              : (cursor ?? MouseCursor.defer),
          child: child),
    );
  }
}
