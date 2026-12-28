// DuoDesk: keypads for the bottom of the screen, in the place of Apple's
// keyboard (the owner, 2026-12-23): the arrow keys with a Return key, a full number
// pad, and a trackpad.
//
// Hold the rail's keyboard button and their icons come up next to it. Slide to
// one and let go, or let go and tap one. A tap on the button is still Apple's
// keyboard, or closes the keypad. The row of keys above the keyboard
// (duo_keybar.dart) stays above a keypad too, so ⇧ goes with the arrows.
//
// To the rest of the session a keypad is a keyboard: duoKeyboardUp is true and
// the scroll preview is there.

import 'dart:async';
import 'dart:math';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/duo/duo_actions.dart';
import 'package:flutter_hbb/duo/duo_gesture_engine.dart';
import 'package:flutter_hbb/duo/duo_gestures.dart';
import 'package:flutter_hbb/duo/duo_icons.dart';
import 'package:flutter_hbb/duo/duo_keybar.dart';
import 'package:flutter_hbb/duo/duo_keyboard.dart';
import 'package:flutter_hbb/duo/duo_laptop.dart';
import 'package:flutter_hbb/duo/duo_library.dart';
import 'package:flutter_hbb/duo/duo_rail.dart';
import 'package:flutter_hbb/duo/duo_status.dart';
import 'package:flutter_hbb/models/model.dart';

/// [height] is without the strip at the bottom that belongs to iOS. The number
/// pad is as tall as Apple's keyboard on the closed phone; the trackpad there is
/// lower, to see more of the desktop.
enum DuoKeypad {
  arrows('Arrow keys', 148),
  numbers('Number pad', 280),
  trackpad('Trackpad', 280, closed: 214);

  final String label;
  final double _height;
  final double? closed;
  const DuoKeypad(this.label, this._height, {this.closed});

  double get height => duoPhoneOpen ? _height : closed ?? _height;
}

/// The one on the screen.
final duoKeypad = ValueNotifier<DuoKeypad?>(null);

double _low(BuildContext context) =>
    max(12, MediaQueryData.fromView(View.of(context)).viewPadding.bottom);

/// What it takes from the bottom of the screen; 0 without one.
double duoKeypadHeight(BuildContext context) {
  final k = duoKeypad.value;
  if (k == null) return 0;
  final h = MediaQuery.of(context).size.height;
  return min(
      k.height + _low(context), h * 0.55); // the closed phone on its side
}

void duoOpenKeypad(DuoKeypad? k) {
  if (k != null && duoLaptopOn) return; // has its own keys and trackpad
  duoKeypad.value = k;
  if (k != null && (DuoKeyboardHooks.isOpen?.call() ?? false)) {
    DuoKeyboardHooks.close?.call();
  }
}

// ---------------------------------------------------------------- keys

class DuoPadKey {
  final String cap;
  final String key; // RustDesk's name
  final IconData? icon;
  final bool repeat;
  final double x, y, w, h; // in keys
  final bool shift; // latches, with the one in the row above
  const DuoPadKey(this.cap, this.key, this.x, this.y,
      {this.w = 1,
      this.h = 1,
      this.icon,
      this.repeat = false,
      this.shift = false});
}

/// As on a keyboard, with Return at the right as on a number pad, and ⇧ at the
/// left with room for more above it (the owner, 2026-12-24).
const List<DuoPadKey> duoArrowKeys = [
  DuoPadKey('⇧', '', 0, 1, w: 1.25, shift: true),
  DuoPadKey('Up', 'VK_UP', 2.6, 0, icon: Icons.keyboard_arrow_up, repeat: true),
  DuoPadKey('Left', 'VK_LEFT', 1.6, 1,
      icon: Icons.keyboard_arrow_left, repeat: true),
  DuoPadKey('Down', 'VK_DOWN', 2.6, 1,
      icon: Icons.keyboard_arrow_down, repeat: true),
  DuoPadKey('Right', 'VK_RIGHT', 3.6, 1,
      icon: Icons.keyboard_arrow_right, repeat: true),
  DuoPadKey('Return', 'VK_RETURN', 4.95, 0, h: 2, icon: Icons.keyboard_return),
];

/// A Mac's number pad, with delete, tab and Return in a column of their own.
const List<DuoPadKey> duoNumberKeys = [
  DuoPadKey('clear', 'VK_CLEAR', 0, 0),
  DuoPadKey('=', 'VK_PLUS', 1, 0),
  DuoPadKey('/', 'VK_DIVIDE', 2, 0),
  DuoPadKey('×', 'VK_MULTIPLY', 3, 0),
  DuoPadKey('Delete', 'VK_BACK', 4, 0,
      icon: Icons.backspace_outlined, repeat: true),
  DuoPadKey('7', 'VK_NUMPAD7', 0, 1),
  DuoPadKey('8', 'VK_NUMPAD8', 1, 1),
  DuoPadKey('9', 'VK_NUMPAD9', 2, 1),
  DuoPadKey('−', 'VK_SUBTRACT', 3, 1),
  DuoPadKey('Tab', 'VK_TAB', 4, 1, icon: Icons.keyboard_tab),
  DuoPadKey('4', 'VK_NUMPAD4', 0, 2),
  DuoPadKey('5', 'VK_NUMPAD5', 1, 2),
  DuoPadKey('6', 'VK_NUMPAD6', 2, 2),
  DuoPadKey('+', 'VK_ADD', 3, 2, h: 3),
  DuoPadKey('Return', 'VK_RETURN', 4, 2, h: 3, icon: Icons.keyboard_return),
  DuoPadKey('1', 'VK_NUMPAD1', 0, 3),
  DuoPadKey('2', 'VK_NUMPAD2', 1, 3),
  DuoPadKey('3', 'VK_NUMPAD3', 2, 3),
  DuoPadKey('0', 'VK_NUMPAD0', 0, 4, w: 2),
  DuoPadKey('.', 'VK_DECIMAL', 2, 4),
];

/// The keys of the arrow pad or the number pad, within reach of the thumbs on
/// the open phone.
class DuoKeypadKeys extends StatelessWidget {
  final FFI ffi;
  final DuoKeypad pad;
  const DuoKeypadKeys({super.key, required this.ffi, required this.pad});

  @override
  Widget build(BuildContext context) => ConstrainedBox(
        constraints:
            BoxConstraints(maxWidth: pad == DuoKeypad.arrows ? 400 : 460),
        child: _Keys(
            ffi: ffi,
            keys: pad == DuoKeypad.arrows ? duoArrowKeys : duoNumberKeys),
      );
}

class _Keys extends StatelessWidget {
  final FFI ffi;
  final List<DuoPadKey> keys;
  const _Keys({required this.ffi, required this.keys});

  static const double _gap = 5; // as laptop mode's

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (_, box) {
        final cols = keys.map((k) => k.x + k.w).reduce(max);
        final rows = keys.map((k) => k.y + k.h).reduce(max);
        final w = (box.maxWidth + _gap) / cols;
        final h = (box.maxHeight + _gap) / rows;
        return Stack(children: [
          for (final k in keys)
            Positioned(
              left: k.x * w,
              top: k.y * h,
              width: k.w * w - _gap,
              height: k.h * h - _gap,
              child: _Key(ffi: ffi, k: k),
            ),
        ]);
      });
}

class _Key extends StatefulWidget {
  final FFI ffi;
  final DuoPadKey k;
  const _Key({required this.ffi, required this.k});

  @override
  State<_Key> createState() => _KeyState();
}

class _KeyState extends State<_Key> {
  int? _finger;
  Timer? _repeat;

  void _send() => duoSend(widget.ffi, widget.k.key);

  void _down(PointerDownEvent e) {
    if (_finger != null) return;
    setState(() => _finger = e.pointer);
    if (widget.k.shift) return duoMods.press(widget.ffi, DuoMod.shift, true);
    HapticFeedback.lightImpact();
    _send();
    if (!widget.k.repeat) return;
    _repeat = Timer(const Duration(milliseconds: 400), () {
      _repeat =
          Timer.periodic(const Duration(milliseconds: 70), (_) => _send());
    });
  }

  void _up(PointerEvent e) {
    if (e.pointer != _finger) return;
    _repeat?.cancel();
    if (widget.k.shift) duoMods.press(widget.ffi, DuoMod.shift, false);
    setState(() => _finger = null);
  }

  @override
  void dispose() {
    _repeat?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final k = widget.k, down = _finger != null;
    if (!k.shift) return _face(k, down, false);
    return ListenableBuilder(
        listenable: duoMods,
        builder: (_, __) => _face(k, down, duoMods.on(DuoMod.shift)));
  }

  Widget _face(DuoPadKey k, bool down, bool on) {
    final ink = on ? Colors.black : Colors.white;
    return Semantics(
      label: k.shift ? 'Shift' : k.cap,
      button: true,
      selected: on,
      excludeSemantics: true,
      onTap: k.shift ? () => duoMods.toggle(widget.ffi, DuoMod.shift) : _send,
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: _down,
        onPointerUp: _up,
        onPointerCancel: _up,
        child: AnimatedContainer(
          duration: Duration(milliseconds: down ? 0 : 120),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: on
                ? Colors.white
                : down
                    ? const Color(0xFF5A5D66)
                    : kDuoKeyColor,
            borderRadius: BorderRadius.circular(9),
          ),
          child: k.icon != null
              ? Icon(k.icon, size: 22, color: ink)
              : Text(k.cap,
                  textScaler: TextScaler.noScaling,
                  style: TextStyle(
                      color: ink,
                      fontSize: k.cap.length > 1 ? 14 : 20,
                      fontWeight: k.cap.length > 1
                          ? FontWeight.w500
                          : FontWeight.w400)),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------- on the screen

class DuoKeypadLayer extends StatefulWidget {
  final FFI ffi;

  /// UI preview: where the trackpad's gestures go.
  final DuoGestureSink? sink;
  const DuoKeypadLayer({super.key, required this.ffi, this.sink});

  @override
  State<DuoKeypadLayer> createState() => _DuoKeypadLayerState();
}

class _DuoKeypadLayerState extends State<DuoKeypadLayer>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    duoKeypad.addListener(_changed);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    duoKeypad.removeListener(_changed);
    duoKeypad.value = null; // the session is over
    super.dispose();
  }

  /// Apple's keyboard came up: only one of them.
  @override
  void didChangeMetrics() {
    if (!mounted || duoKeypad.value == null) return;
    if (View.of(context).viewInsets.bottom > 0 &&
        (DuoKeyboardHooks.isOpen?.call() ?? false)) {
      duoKeypad.value = null;
    }
  }

  void _changed() {
    if (!mounted) return;
    setState(() {});
    if (duoKeyElsewhere != null) return; // the remote shows no desktop
    final typing = DuoKeyboardHooks.isOpen?.call() ?? false;
    duoApplyStatusIcon(otherwise: typing);
    // The desktop back to its place, as RustDesk does after a keyboard.
    if (duoKeypad.value == null && !typing && widget.sink == null) {
      widget.ffi.canvasModel.updateViewStyle();
    }
  }

  @override
  Widget build(BuildContext context) {
    final k = duoKeypad.value;
    return ValueListenableBuilder<bool>(
      valueListenable: duoLibraryOpen,
      builder: (_, covered, child) => Offstage(offstage: covered, child: child),
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 220),
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeInCubic,
        layoutBuilder: (now, was) => Stack(
            alignment: Alignment.bottomCenter,
            children: [...was, if (now != null) now]),
        transitionBuilder: (child, a) => SlideTransition(
            position:
                Tween(begin: const Offset(0, 1), end: Offset.zero).animate(a),
            child: child),
        child: k == null
            ? const SizedBox.shrink(key: ValueKey('none'))
            : SizedBox(
                key: ValueKey(k),
                height: duoKeypadHeight(context),
                child: _panel(context, k)),
      ),
    );
  }

  Widget _panel(BuildContext context, DuoKeypad k) {
    // Black, as laptop mode's half (the owner, 2026-12-24).
    const round = BorderRadius.vertical(top: Radius.circular(26));
    return ClipRRect(
      borderRadius: round,
      child: Container(
        color: Colors.black,
        padding: EdgeInsets.fromLTRB(12, 14, 12, _low(context)),
        alignment: Alignment.center,
        child: k == DuoKeypad.trackpad
            ? ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 620), child: _pad())
            : DuoKeypadKeys(ffi: widget.ffi, pad: k),
      ),
    );
  }

  Widget _pad() => ClipRRect(
        borderRadius: BorderRadius.circular(18),
        child: Container(
          width: double.infinity,
          foregroundDecoration: BoxDecoration(
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: Colors.white12)),
          color: const Color(0xFF17181C),
          child: DuoGestureRegion(
              ffi: widget.ffi,
              sink: widget.sink,
              trackpad: true,
              child: const SizedBox.expand()),
        ),
      );
}

// ---------------------------------------------------------------- the button

/// The circles next to the button at [button], nearest first.
class DuoKeypadPlace {
  static const double size = 48, pitch = 60;
  final List<Offset> centers;

  /// [up]: above the buttons beside it.
  DuoKeypadPlace(Rect button, {double up = 0})
      : centers = [
          for (var i = 0; i < DuoKeypad.values.length; i++)
            Offset(
                button.left - 14 - size / 2 - i * pitch, button.center.dy - up)
        ];

  /// The one at the finger, or none: still on the button, or far away.
  int? at(Offset p) {
    for (final (i, c) in centers.indexed) {
      if ((p.dx - c.dx).abs() <= pitch / 2 && (p.dy - c.dy).abs() < 70) {
        return i;
      }
    }
    return null;
  }
}

class DuoKeyboardButton extends StatefulWidget {
  final VoidCallback toggle; // Apple's keyboard
  final bool up;

  /// Laptop mode's: how it looks, the keypad there and how to pick one.
  final Widget? child;
  final DuoKeypad? Function()? current;
  final void Function(DuoKeypad?)? pick;
  const DuoKeyboardButton(
      {super.key,
      required this.toggle,
      required this.up,
      this.child,
      this.current,
      this.pick});

  @override
  State<DuoKeyboardButton> createState() => _DuoKeyboardButtonState();
}

class _DuoKeyboardButtonState extends State<DuoKeyboardButton> {
  OverlayEntry? _entry;
  late DuoKeypadPlace _place;
  final _hot = ValueNotifier<int?>(null);
  final _stays = ValueNotifier<bool>(false);
  Offset _from = Offset.zero;
  bool _slid = false;

  DuoKeypad? get _now =>
      widget.current == null ? duoKeypad.value : widget.current!();

  void _tap() {
    if (widget.pick != null || duoKeypad.value == null) return widget.toggle();
    HapticFeedback.selectionClick();
    duoOpenKeypad(null);
  }

  void _open(Offset at, {bool stays = false}) {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || _entry != null) return;
    final button = box.localToGlobal(Offset.zero) & box.size;
    _place = DuoKeypadPlace(button, up: widget.child == null ? 0 : 54);
    _from = at;
    _slid = false;
    _hot.value = null;
    _stays.value = stays;
    HapticFeedback.mediumImpact();
    _entry = OverlayEntry(
        builder: (_) => _Choices(
            place: _place,
            from: button.center,
            hot: _hot,
            stays: _stays,
            now: _now,
            pick: _pick,
            close: _close));
    Overlay.of(context, rootOverlay: true).insert(_entry!);
  }

  void _close() {
    _entry?.remove();
    _entry = null;
  }

  void _pick(int i) {
    _close();
    HapticFeedback.selectionClick();
    final k = DuoKeypad.values[i];
    (widget.pick ?? duoOpenKeypad)(_now == k ? null : k);
  }

  void _move(Offset p) {
    if (_entry == null || !_slid && (p - _from).distance < 10) return;
    _slid = true;
    final now = _place.at(p);
    if (now == _hot.value) return;
    if (now != null) HapticFeedback.selectionClick();
    _hot.value = now;
  }

  void _end() {
    if (_entry == null) return;
    final i = _hot.value;
    if (i != null) {
      _pick(i);
    } else if (_slid) {
      _close();
    } else {
      _stays.value = true;
    }
  }

  @override
  void dispose() {
    final e = _entry;
    _entry = null;
    if (e != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => e.remove());
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Semantics(
        label: widget.up ? 'Hide keyboard' : 'Keyboard',
        hint: 'Hold for keypads',
        button: true,
        onTap: _tap,
        onLongPress: () => _open(Offset.zero, stays: true),
        child: RawGestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          gestures: {
            TapGestureRecognizer:
                GestureRecognizerFactoryWithHandlers<TapGestureRecognizer>(
                    TapGestureRecognizer.new, (r) => r.onTap = _tap),
            LongPressGestureRecognizer: GestureRecognizerFactoryWithHandlers<
                    LongPressGestureRecognizer>(
                () => LongPressGestureRecognizer(
                    duration: const Duration(milliseconds: 320)),
                (r) => r
                  ..onLongPressStart = ((d) => _open(d.globalPosition))
                  ..onLongPressMoveUpdate = ((d) => _move(d.globalPosition))
                  ..onLongPressEnd = ((_) => _end())
                  ..onLongPressCancel = () {
                    if (!_stays.value) _close();
                  }),
          },
          child: widget.child ??
              SizedBox(
                width: kDuoCapsuleWidth,
                height: kDuoRailButtonHeight,
                child: Center(
                    child: DuoRailButton.materialIcon(widget.up
                        ? Icons.keyboard_hide_outlined
                        : Icons.keyboard_outlined)),
              ),
        ),
      );
}

Widget duoKeypadIcon(DuoKeypad k) => switch (k) {
      DuoKeypad.arrows =>
        const DuoSvgIcon(DuoSvg.arrowKeys, width: 28.1, height: 22.5),
      DuoKeypad.numbers => const Icon(Icons.dialpad, size: kDuoRailIconSize),
      DuoKeypad.trackpad =>
        const DuoSvgIcon(DuoSvg.trackpad, width: kDuoRailIconSize),
    };

class _Choices extends StatelessWidget {
  final DuoKeypadPlace place;
  final Offset from;
  final ValueNotifier<int?> hot;
  final ValueNotifier<bool> stays;
  final DuoKeypad? now;
  final void Function(int) pick;
  final VoidCallback close;
  const _Choices(
      {required this.place,
      required this.from,
      required this.hot,
      required this.stays,
      required this.now,
      required this.pick,
      required this.close});

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
        valueListenable: stays,
        builder: (_, stays, child) =>
            IgnorePointer(ignoring: !stays, child: child),
        child: Material(
          type: MaterialType.transparency,
          child: TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: 1),
            duration: const Duration(milliseconds: 150),
            curve: Curves.easeOutCubic,
            builder: (_, t, __) => Stack(children: [
              Positioned.fill(
                child: Semantics(
                  label: 'Close',
                  button: true,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: close,
                    child:
                        ColoredBox(color: Colors.black.withOpacity(0.25 * t)),
                  ),
                ),
              ),
              for (final (i, k) in DuoKeypad.values.indexed)
                Positioned.fromRect(
                  rect: Rect.fromCenter(
                      center: Offset.lerp(from, place.centers[i], t)!,
                      width: DuoKeypadPlace.size,
                      height: DuoKeypadPlace.size),
                  child: _choice(i, k),
                ),
            ]),
          ),
        ),
      );

  Widget _choice(int i, DuoKeypad k) => Semantics(
        label: k.label,
        button: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => pick(i),
          child: ValueListenableBuilder<int?>(
            valueListenable: hot,
            builder: (_, hot, child) => AnimatedScale(
                scale: hot == i ? 1.25 : 1,
                duration: const Duration(milliseconds: 110),
                child: child),
            child: DuoRailSurface(
              glass: duoFullScreen,
              radius: DuoKeypadPlace.size / 2,
              child: SizedBox.square(
                dimension: DuoKeypadPlace.size,
                child: Center(
                  child: now == k
                      ? IconTheme.merge(
                          data: const IconThemeData(color: Color(0xFF0A84FF)),
                          child: duoKeypadIcon(k))
                      : duoKeypadIcon(k),
                ),
              ),
            ),
          ),
        ),
      );
}
