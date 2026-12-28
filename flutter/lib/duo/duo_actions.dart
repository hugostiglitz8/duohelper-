// DuoDesk: the shared buttons ("assets") used by the side rail and the bar
// above the keyboard, so the same pieces can be rearranged per screen and
// orientation later (cover screen, inner screen, laptop mode...).
//
// - Actions: what a button does on the remote computer (duoPaste, duoUndo...).
//   Mac and Windows/Linux get their own key combinations.
// - Icons: the few that Material doesn't have (mouse pointer, arrow keys).
// - Looks: dark rail capsules (DuoRailCapsule/DuoRailButton) and light glass
//   buttons for the keyboard bar (DuoGlassCircle, DuoGlassPill/DuoGlassItem).

import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/duo/duo_library.dart';
import 'package:flutter_hbb/duo/duo_keyboard.dart'
    show DuoSpotlightView, duoBeforeEscape;
import 'package:flutter_hbb/models/model.dart';

// ---------------------------------------------------------------- actions

/// Mac shortcuts unless the remote computer is known to be something else.
bool duoIsMac(FFI ffi) {
  final p = ffi.ffiModel.pi.platform;
  return p == kPeerPlatformMacOS || p.isEmpty;
}

/// Control and an arrow on a Mac: Mission Control, the app's windows, the next
/// Space. RustDesk sends arrow keys without the fn mark a keyboard's have, and
/// macOS then does nothing. So DuoDisplay presses them (feature "spaces").
String? duoSpacesKey(String key,
        {required bool cmd,
        required bool ctrl,
        required bool alt,
        required bool shift}) =>
    !ctrl || cmd || alt || shift
        ? null
        : const {
            'VK_UP': 'mission',
            'VK_DOWN': 'windows',
            'VK_LEFT': 'left',
            'VK_RIGHT': 'right',
          }[key];

/// The remote (duo_remote.dart) has no session to send keys with, but a way of its
/// own.
void Function(String key)? duoKeyElsewhere;

/// With the modifiers that are on now. RustDesk's own way if DuoDisplay can't.
void duoInputKey(FFI ffi, String key) {
  final other = duoKeyElsewhere;
  if (other != null) return other(key);
  final m = ffi.inputModel;
  final k = duoIsMac(ffi) && m.keyboardPerm
      ? duoSpacesKey(key,
          cmd: m.command, ctrl: m.ctrl, alt: m.alt, shift: m.shift)
      : null;
  final lib = DuoLibrary.instance;
  if (k != null && lib.send != null && lib.features.contains('spaces')) {
    lib.send!({'cmd': 'gesture', 'k': k});
  } else {
    m.inputKey(key);
  }
}

/// Sends one key with the given modifiers, then restores the sticky
/// modifiers the user may have turned on in the keyboard bar.
void duoSend(FFI ffi, String key,
    {bool cmd = false,
    bool ctrl = false,
    bool alt = false,
    bool shift = false}) {
  final m = ffi.inputModel;
  final old = [m.command, m.ctrl, m.alt, m.shift];
  m.command = cmd || old[0];
  m.ctrl = ctrl || old[1];
  m.alt = alt || old[2];
  m.shift = shift || old[3];
  duoInputKey(ffi, key);
  m.command = old[0];
  m.ctrl = old[1];
  m.alt = old[2];
  m.shift = old[3];
  HapticFeedback.lightImpact();
}

class DuoShortcut {
  final String title;
  final String keys; // shown under the title, e.g. ⌘Z
  final String key; // RustDesk key name
  final bool cmd, ctrl, alt, shift;
  const DuoShortcut(this.title, this.keys, this.key,
      {this.cmd = false,
      this.ctrl = false,
      this.alt = false,
      this.shift = false});

  void send(FFI ffi) =>
      duoSend(ffi, key, cmd: cmd, ctrl: ctrl, alt: alt, shift: shift);
}

List<DuoShortcut> duoFunctionShortcuts(FFI ffi) => duoIsMac(ffi)
    ? const [
        DuoShortcut('Mission Control', '⌃↑', 'VK_UP', ctrl: true),
        DuoShortcut('App Windows', '⌃↓', 'VK_DOWN', ctrl: true),
        DuoShortcut('Undo', '⌘Z', 'VK_Z', cmd: true),
        DuoShortcut('Redo', '⇧⌘Z', 'VK_Z', cmd: true, shift: true),
        DuoShortcut('Select All', '⌘A', 'VK_A', cmd: true),
        DuoShortcut('Find', '⌘F', 'VK_F', cmd: true),
        DuoShortcut('Save', '⌘S', 'VK_S', cmd: true),
      ]
    : const [
        DuoShortcut('Task View', 'Win+Tab', 'VK_TAB', cmd: true),
        DuoShortcut('Show Desktop', 'Win+D', 'VK_D', cmd: true),
        DuoShortcut('Undo', 'Ctrl+Z', 'VK_Z', ctrl: true),
        DuoShortcut('Redo', 'Ctrl+Y', 'VK_Y', ctrl: true),
        DuoShortcut('Select All', 'Ctrl+A', 'VK_A', ctrl: true),
        DuoShortcut('Find', 'Ctrl+F', 'VK_F', ctrl: true),
        DuoShortcut('Save', 'Ctrl+S', 'VK_S', ctrl: true),
      ];

List<DuoShortcut> duoAppShortcuts(FFI ffi) => duoIsMac(ffi)
    ? const [
        DuoShortcut('Previous App', '⌘Tab', 'VK_TAB', cmd: true),
        DuoShortcut('App Windows', '⌃↓', 'VK_DOWN', ctrl: true),
        DuoShortcut('Mission Control', '⌃↑', 'VK_UP', ctrl: true),
        DuoShortcut('Next Window', '⌘`', '`', cmd: true),
        DuoShortcut('Quit App', '⌘Q', 'VK_Q', cmd: true),
      ]
    : const [
        DuoShortcut('Previous App', 'Alt+Tab', 'VK_TAB', alt: true),
        DuoShortcut('Task View', 'Win+Tab', 'VK_TAB', cmd: true),
        DuoShortcut('Show Desktop', 'Win+D', 'VK_D', cmd: true),
        DuoShortcut('Close Window', 'Alt+F4', 'VK_F4', alt: true),
      ];

void duoSpotlight(FFI ffi) {
  duoIsMac(ffi)
      ? duoSend(ffi, 'VK_SPACE', cmd: true)
      : duoSend(ffi, 'VK_S', cmd: true); // Windows search
  DuoSpotlightView.instance.opened(ffi);
}

void duoPaste(FFI ffi) => duoIsMac(ffi)
    ? duoSend(ffi, 'VK_V', cmd: true)
    : duoSend(ffi, 'VK_V', ctrl: true);

void duoUndo(FFI ffi) => duoIsMac(ffi)
    ? duoSend(ffi, 'VK_Z', cmd: true)
    : duoSend(ffi, 'VK_Z', ctrl: true);

void duoRedo(FFI ffi) => duoIsMac(ffi)
    ? duoSend(ffi, 'VK_Z', cmd: true, shift: true)
    : duoSend(ffi, 'VK_Y', ctrl: true);

void duoMissionControl(FFI ffi) => duoIsMac(ffi)
    ? duoSend(ffi, 'VK_UP', ctrl: true)
    : duoSend(ffi, 'VK_TAB', cmd: true); // Task View

void duoAppWindows(FFI ffi) => duoIsMac(ffi)
    ? duoSend(ffi, 'VK_DOWN', ctrl: true)
    : duoSend(ffi, 'VK_D', cmd: true); // Show Desktop

void duoEsc(FFI ffi) {
  duoBeforeEscape();
  duoSend(ffi, 'VK_ESCAPE');
}

void duoTab(FFI ffi) => duoSend(ffi, 'VK_TAB');

/// Move the pointer to the bottom edge, which shows a hidden Dock/taskbar.
void duoShowDock(FFI ffi) {
  final d = ffi.ffiModel.pi.tryGetDisplayIfNotAllDisplay();
  if (d == null) return;
  ffi.inputModel.moveMouse(d.x + d.width / 2, d.y + d.height - 1);
  HapticFeedback.lightImpact();
}

// ---------------------------------------------------------------- icons

/// A macOS-style mouse pointer arrow.
class DuoPointerIcon extends StatelessWidget {
  final double size;
  final Color? color; // default: the surrounding icon colour
  const DuoPointerIcon({super.key, this.size = 24, this.color});

  @override
  Widget build(BuildContext context) => CustomPaint(
      size: Size.square(size),
      painter: _PointerPainter(
          color ?? IconTheme.of(context).color ?? Colors.white));
}

class _PointerPainter extends CustomPainter {
  final Color color;
  _PointerPainter(this.color);

  @override
  void paint(Canvas canvas, Size s) {
    final w = s.width, h = s.height;
    final p = Path()
      ..moveTo(w * 0.24, h * 0.08)
      ..lineTo(w * 0.24, h * 0.84)
      ..lineTo(w * 0.42, h * 0.66)
      ..lineTo(w * 0.56, h * 0.94)
      ..lineTo(w * 0.68, h * 0.88)
      ..lineTo(w * 0.54, h * 0.61)
      ..lineTo(w * 0.80, h * 0.61)
      ..close();
    canvas.drawPath(p, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_PointerPainter old) => old.color != color;
}

/// Inverted-T arrow keys in outline, like a laptop keyboard.
class DuoArrowKeysIcon extends StatelessWidget {
  final double size;
  final Color color;
  const DuoArrowKeysIcon(
      {super.key, this.size = 26, this.color = Colors.black});

  @override
  Widget build(BuildContext context) => CustomPaint(
      size: Size(size * 1.25, size), painter: _ArrowKeysPainter(color));
}

class _ArrowKeysPainter extends CustomPainter {
  final Color color;
  _ArrowKeysPainter(this.color);

  @override
  void paint(Canvas canvas, Size s) {
    final k = s.width / 3; // key width
    final kh = s.height / 2;
    final line = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = s.height * 0.07
      ..strokeJoin = StrokeJoin.round;
    final outline = Path()
      ..moveTo(k, kh)
      ..lineTo(k, 0)
      ..lineTo(2 * k, 0)
      ..lineTo(2 * k, kh)
      ..lineTo(3 * k, kh)
      ..lineTo(3 * k, s.height)
      ..lineTo(0, s.height)
      ..lineTo(0, kh)
      ..close();
    canvas.drawPath(outline, line);
    void chevron(Offset c, double dx, double dy) {
      final a = kh * 0.22;
      final p = Path()
        ..moveTo(c.dx - a * dy - a * dx, c.dy - a * dx - a * dy)
        ..lineTo(c.dx + a * dx, c.dy + a * dy)
        ..lineTo(c.dx + a * dy - a * dx, c.dy + a * dx - a * dy);
      canvas.drawPath(p, line);
    }

    chevron(Offset(1.5 * k, kh * 0.5), 0, -1);
    chevron(Offset(0.5 * k, kh * 1.5), -1, 0);
    chevron(Offset(1.5 * k, kh * 1.5), 0, 1);
    chevron(Offset(2.5 * k, kh * 1.5), 1, 0);
  }

  @override
  bool shouldRepaint(_ArrowKeysPainter old) => old.color != color;
}

// ---------------------------------------------------------------- liquid glass

/// Apple's Liquid Glass (UIGlassEffect, iOS 26+; a blur on older iOS) drawn
/// natively behind the buttons. Flutter draws the icons on top.
/// See AppDelegate.swift (DuoGlassView).
bool get duoNativeGlass => duoGlassForTest ?? Platform.isIOS;
@visibleForTesting
bool? duoGlassForTest;

/// What a swipe down from the top brings lies over everything, with a blur.
/// Each piece of native glass costs a layer as large as the screen, 22 MB when
/// unfolded, and iOS makes the blur anew for each one in every frame of the
/// pull. With the keyboard up that was too much: 39 layers, and the app no
/// longer answered (the owner, build 118: it crashed). So what is under the blur
/// has no native glass meanwhile. Set by DuoIconBar.
final duoGlassCovered = ValueNotifier<bool>(false);

/// Around what is on top of that blur: keeps its glass.
class DuoGlassOnTop extends InheritedWidget {
  const DuoGlassOnTop({super.key, required super.child});

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<DuoGlassOnTop>() != null;

  @override
  bool updateShouldNotify(DuoGlassOnTop old) => false;
}

/// Light glass becomes dark grey glass with white icons in here: for our own
/// pages in dark mode. Over the computer's picture it stays light.
class DuoGlassDark extends InheritedWidget {
  final bool dark;
  const DuoGlassDark({super.key, required this.dark, required super.child});

  static const tint = Color(0xCC3A3A3C);
  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<DuoGlassDark>()?.dark ?? false;

  @override
  bool updateShouldNotify(DuoGlassDark old) => old.dark != dark;
}

class DuoGlassShape extends StatelessWidget {
  final bool dark;
  final double radius; // 0 = capsule
  final Color? tint;
  final Widget child;
  const DuoGlassShape(
      {super.key,
      required this.child,
      this.dark = false,
      this.radius = 0,
      this.tint});

  @override
  Widget build(BuildContext context) {
    final glass = IgnorePointer(
      child: UiKitView(
        key: ValueKey((dark, tint)), // iOS reads these only once
        viewType: 'duo/glass',
        creationParams: {
          'dark': dark,
          'radius': radius,
          if (tint != null) 'tint': tint!.value,
        },
        creationParamsCodec: const StandardMessageCodec(),
      ),
    );
    return Stack(children: [
      Positioned.fill(
        child: DuoGlassOnTop.of(context)
            ? glass
            : ValueListenableBuilder<bool>(
                valueListenable: duoGlassCovered,
                child: glass,
                // Not painted is not on the screen, but still there: it is
                // back at once.
                builder: (_, covered, glass) => Stack(children: [
                  Positioned.fill(
                      child: Offstage(offstage: covered, child: glass)),
                  if (covered) Positioned.fill(child: _painted()),
                ]),
              ),
      ),
      child,
    ]);
  }

  /// The same shape in about the same colour.
  Widget _painted() => IgnorePointer(
        child: DecoratedBox(
          decoration: ShapeDecoration(
            color: tint ?? (dark ? const Color(0xCC2C2C2E) : kDuoRailGlass),
            shape: radius == 0
                ? const StadiumBorder()
                : RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(radius)),
          ),
        ),
      );
}

// ---------------------------------------------------------------- rail look
// Sizes from the owner's Figma file (DuoDesk UI, 2026-12-23): every button is
// 48 x 48, and so are the ends of a group.

const double kDuoCapsuleWidth = 48;
const double kDuoRailButtonHeight = 48;
const double kDuoRailIconSize = 24;

/// Two that look even with those at other sizes (the owner, 2026-12-24: at 36 the
/// app with the lights was too big, at 24 the flat toolbar too small).
const double kDuoFrontAppSize = 28;
const double kDuoToolbarIconSize = 28;

/// Rail colours: dark on the black band, light "liquid glass" when the rail
/// floats over a full-screen desktop.
const Color kDuoRailDark = Color(0xFF2C2C2E);
const Color kDuoRailGlass = Color(0xE0D4D4D9); // #D4D4D9 at 88 %

class DuoRailSurface extends StatelessWidget {
  final bool glass;
  final double radius;
  final bool capsule; // native glass: fully round ends instead of [radius]
  final Widget child;
  const DuoRailSurface(
      {super.key,
      required this.glass,
      required this.radius,
      this.capsule = true,
      required this.child});

  @override
  Widget build(BuildContext context) {
    final dark = DuoGlassDark.of(context);
    final ink = glass && !dark ? kDuoGlassInk : Colors.white;
    if (duoNativeGlass) {
      return DuoGlassShape(
        dark: !glass || dark,
        radius: capsule ? 0 : radius,
        // The side rail keeps its dark grey, as glass.
        tint: !glass
            ? const Color(0xCC2C2C2E)
            : dark
                ? DuoGlassDark.tint
                : null,
        child: IconTheme(data: IconThemeData(color: ink), child: child),
      );
    }
    final box = Container(
      decoration: BoxDecoration(
        color: !glass
            ? kDuoRailDark
            : dark
                ? DuoGlassDark.tint
                : kDuoRailGlass,
        borderRadius: BorderRadius.circular(radius),
      ),
      child: IconTheme(data: IconThemeData(color: ink), child: child),
    );
    if (!glass) return box;
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: BackdropFilter(
          filter: ui.ImageFilter.blur(sigmaX: 18, sigmaY: 18), child: box),
    );
  }
}

/// A rounded column of rail buttons, spaced as the owner drew groups of two, three
/// and four.
class DuoRailCapsule extends StatelessWidget {
  final List<Widget> children;
  final bool glass;
  const DuoRailCapsule({super.key, required this.children, this.glass = false});

  static double _padding(int n) => n < 3 ? 0 : 4; // top and bottom
  static double _gap(int n) => n < 4 ? 6 : 0; // between buttons
  static double heightOf(int n) =>
      n * kDuoRailButtonHeight + 2 * _padding(n) + (n - 1) * _gap(n);

  double get height => heightOf(children.length);

  @override
  Widget build(BuildContext context) => DuoRailSurface(
        glass: glass,
        radius: kDuoCapsuleWidth / 2,
        child: Container(
          width: kDuoCapsuleWidth,
          padding: EdgeInsets.symmetric(vertical: _padding(children.length)),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            for (var i = 0; i < children.length; i++) ...[
              if (i > 0) SizedBox(height: _gap(children.length)),
              children[i],
            ]
          ]),
        ),
      );
}

/// A round rail button on its own (the expand / collapse chevron).
class DuoRailCircle extends StatelessWidget {
  final Widget icon;
  final String label;
  final VoidCallback onTap;
  final bool glass;
  const DuoRailCircle(
      {super.key,
      required this.icon,
      required this.label,
      required this.onTap,
      this.glass = false});

  @override
  Widget build(BuildContext context) => DuoRailSurface(
        glass: glass,
        radius: kDuoCapsuleWidth / 2,
        child: SizedBox.square(
          dimension: kDuoCapsuleWidth,
          child: DuoRailButton(
              icon: icon, label: label, onTap: onTap, square: true),
        ),
      );
}

/// Tells one tap from two. Flutter's own waits 0.3 s after every single tap;
/// the owner wants 0.2.
class DuoTaps {
  static const wait = Duration(milliseconds: 200);
  VoidCallback? single, double;
  Timer? _timer;
  bool _second = false;

  void down() {
    if (!(_timer?.isActive ?? false)) return;
    _timer!.cancel();
    _second = true;
  }

  void tap() {
    if (double == null) {
      single?.call();
    } else if (_second) {
      _second = false;
      double!();
    } else {
      _timer = Timer(wait, () => single?.call());
    }
  }

  /// The second finger did something else: the first tap was a single one.
  void cancel() {
    if (!_second) return;
    _second = false;
    single?.call();
  }

  void dispose() => _timer?.cancel();
}

class DuoRailButton extends StatefulWidget {
  final Widget icon;
  final String label;
  final VoidCallback onTap;
  final VoidCallback? onHold, onDoubleTap; // the last makes a tap wait a bit
  final bool square;
  const DuoRailButton(
      {super.key,
      required this.icon,
      required this.label,
      required this.onTap,
      this.onHold,
      this.onDoubleTap,
      this.square = false});

  /// A Material icon in the rail's size (colour comes from the capsule).
  static Widget materialIcon(IconData i) => Icon(i, size: kDuoRailIconSize);

  @override
  State<DuoRailButton> createState() => _DuoRailButtonState();
}

class _DuoRailButtonState extends State<DuoRailButton> {
  final _taps = DuoTaps();

  @override
  void dispose() {
    _taps.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Semantics(
        label: widget.label,
        button: true,
        child: InkResponse(
          onTapDown: (_) => _taps.down(),
          onTapCancel: _taps.cancel,
          onTap: () => (_taps
                ..single = widget.onTap
                ..double = widget.onDoubleTap)
              .tap(),
          onLongPress: widget.onHold,
          radius: 24,
          child: SizedBox(
            width: kDuoCapsuleWidth,
            height: widget.square ? kDuoCapsuleWidth : kDuoRailButtonHeight,
            child: Center(child: widget.icon),
          ),
        ),
      );
}

// ---------------------------------------------------------------- glass look
// Key bar, from the Figma file: every button and pill is 36.3 high, radius
// 18.2, #D4D4D9 at 88 %, a 0.5 white (38 %) edge and a background blur.

const double kDuoGlassHeight = 36.3;
const Color kDuoGlassInk = Color(0xFF1C1C1E);
const Color kDuoGlassFill = Color(0xE0D4D4D9);
const double kDuoGlassIcon = 20.8;

/// Light frosted background shared by the keyboard-bar buttons.
class DuoGlass extends StatelessWidget {
  final Widget child;
  final double width;
  const DuoGlass({super.key, required this.child, required this.width});

  @override
  Widget build(BuildContext context) {
    final dark = DuoGlassDark.of(context);
    final ink = dark ? Colors.white : kDuoGlassInk;
    return duoNativeGlass
        ? DuoGlassShape(
            dark: dark,
            tint: dark ? DuoGlassDark.tint : null,
            child: SizedBox(
              width: width,
              height: kDuoGlassHeight,
              child: IconTheme(
                  data: IconThemeData(color: ink, size: kDuoGlassIcon),
                  child: child),
            ),
          )
        : ClipRRect(
            borderRadius: BorderRadius.circular(kDuoGlassHeight / 2),
            child: BackdropFilter(
              filter: ui.ImageFilter.blur(sigmaX: 16, sigmaY: 16),
              child: Container(
                width: width,
                height: kDuoGlassHeight,
                decoration: BoxDecoration(
                  color: dark ? DuoGlassDark.tint : kDuoGlassFill,
                  borderRadius: BorderRadius.circular(kDuoGlassHeight / 2),
                ),
                // Drawn on top so it doesn't take room from the buttons.
                foregroundDecoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(kDuoGlassHeight / 2),
                  border: Border.all(
                      color: dark
                          ? const Color(0x26FFFFFF)
                          : const Color(0x61FFFFFF),
                      width: 0.5),
                ),
                child: IconTheme(
                    data: IconThemeData(color: ink, size: kDuoGlassIcon),
                    child: child),
              ),
            ),
          );
  }
}

/// What goes inside a glass button: an icon (or any widget), or short text.
class DuoGlassItem {
  final Widget? icon;
  final String? text;
  final TextStyle? textStyle;
  final String label;
  final VoidCallback onTap;
  final bool repeat; // keep sending while held (arrow keys)
  final bool active; // e.g. a modifier that is on

  /// For a key that can be held: the finger landed (true) or left. Then [onTap]
  /// is for VoiceOver only.
  final void Function(bool down)? onPress;

  /// [onTap] when the finger lifts, not when it lands: a swipe that starts on
  /// the button must not press it.
  final bool onLift;
  const DuoGlassItem(
      {this.icon,
      this.text,
      this.textStyle,
      required this.label,
      required this.onTap,
      this.repeat = false,
      this.active = false,
      this.onPress,
      this.onLift = false});
}

class _GlassTap extends StatefulWidget {
  final DuoGlassItem item;
  final double width;
  const _GlassTap({required this.item, required this.width});

  @override
  State<_GlassTap> createState() => _GlassTapState();
}

class _GlassTapState extends State<_GlassTap> {
  Timer? _hold;
  bool _down = false;
  int? _finger; // on a key that can be held

  @override
  void dispose() {
    _hold?.cancel();
    // The bar went away under the finger.
    final press = widget.item.onPress;
    if (_finger != null && press != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => press(false));
    }
    super.dispose();
  }

  void _press(PointerDownEvent e) {
    if (_finger != null) return;
    _finger = e.pointer;
    setState(() => _down = true);
    widget.item.onPress!(true);
  }

  void _lift(PointerEvent e) {
    if (e.pointer != _finger) return;
    _finger = null;
    setState(() => _down = false);
    widget.item.onPress?.call(false);
  }

  void _start() {
    setState(() => _down = true);
    if (widget.item.onLift) return;
    widget.item.onTap();
    if (widget.item.repeat) {
      _hold = Timer(const Duration(milliseconds: 400), () {
        _hold = Timer.periodic(
            const Duration(milliseconds: 70), (_) => widget.item.onTap());
      });
    }
  }

  void _end() {
    _hold?.cancel();
    _hold = null;
    if (mounted) setState(() => _down = false);
  }

  @override
  Widget build(BuildContext context) {
    final it = widget.item;
    final dark = DuoGlassDark.of(context);
    final ink = it.active
        ? const Color(0xFF0A84FF)
        : dark
            ? Colors.white
            : kDuoGlassInk;
    final Widget content = IconTheme.merge(
      data: IconThemeData(color: ink),
      child: it.icon ??
          Text(it.text ?? '',
              style: (it.textStyle ??
                      const TextStyle(
                          fontSize: 16.4, fontWeight: FontWeight.w500))
                  .copyWith(color: ink)),
    );
    final Widget face = AnimatedContainer(
      duration: const Duration(milliseconds: 80),
      width: widget.width,
      height: kDuoGlassHeight,
      decoration: BoxDecoration(
        color: !_down
            ? Colors.transparent
            : dark
                ? Colors.white24
                : Colors.black12,
        borderRadius: BorderRadius.circular(kDuoGlassHeight / 2),
      ),
      alignment: Alignment.center,
      child: content,
    );
    if (it.onPress != null) {
      return Semantics(
        label: it.label,
        button: true,
        toggled: it.active,
        onTap: it.onTap,
        // Not a tap recogniser: the key stays down whatever the finger does.
        child: Listener(
            behavior: HitTestBehavior.opaque,
            onPointerDown: _press,
            onPointerUp: _lift,
            onPointerCancel: _lift,
            child: face),
      );
    }
    return Semantics(
      label: it.label,
      button: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => _start(),
        onTapUp: (_) {
          _end();
          if (it.onLift) it.onTap();
        },
        onTapCancel: _end,
        child: face,
      ),
    );
  }
}

/// A single glass button ([width] 42.6 for icons, 58.1 for text).
class DuoGlassCircle extends StatelessWidget {
  final DuoGlassItem item;
  final double width;
  const DuoGlassCircle({super.key, required this.item, this.width = 42.6});

  @override
  Widget build(BuildContext context) =>
      DuoGlass(width: width, child: _GlassTap(item: item, width: width));
}

/// Several glass buttons joined into one pill (e.g. undo | redo).
class DuoGlassPill extends StatelessWidget {
  final List<DuoGlassItem> items;
  final double itemWidth;
  final double padding; // left and right
  const DuoGlassPill(
      {super.key,
      required this.items,
      required this.itemWidth,
      this.padding = 0});

  double get width => items.length * itemWidth + 2 * padding;

  @override
  Widget build(BuildContext context) => DuoGlass(
        width: width,
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: padding),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            for (final it in items) _GlassTap(item: it, width: itemWidth),
          ]),
        ),
      );
}

/// A Material icon drawn a little heavier (Figma adds a thin outline to the
/// Control and Option icons).
class DuoBoldIcon extends StatelessWidget {
  final IconData icon;
  final double size;
  final double outline;
  const DuoBoldIcon(this.icon,
      {super.key, required this.size, this.outline = 0.4});

  @override
  Widget build(BuildContext context) {
    final c = IconTheme.of(context).color ?? kDuoGlassInk;
    final o = outline / 2;
    return Icon(icon, size: size, color: c, shadows: [
      for (final d in [
        Offset(o, 0),
        Offset(-o, 0),
        Offset(0, o),
        Offset(0, -o)
      ])
        Shadow(color: c, offset: d),
    ]);
  }
}
