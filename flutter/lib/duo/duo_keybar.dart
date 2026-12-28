// DuoDesk: the row of glass buttons that sits on top of the iPhone keyboard, or
// of a keypad (duo_keypad.dart). the owner's Figma file, 2026-12-23:
//
//   [esc] [⇥] [⇧ ⌃ ⌥ ⌘] [paste] [edit text, or apps without a helper that can]
//
// ⇧ ⌃ ⌥ ⌘ (the owner): a tap latches one on, another tap lets it go. Held, it is on
// until the finger leaves. They apply to whatever you type or click meanwhile;
// a key on the iPhone's keyboard lets the latched ones go (the owner, 2026-12-24).
// A swipe down on the row puts the keyboard, or the keypad, away (the owner).
// Buttons come from duo_actions.dart.

import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/duo/duo_library.dart';
import 'package:flutter_hbb/duo/duo_actions.dart';
import 'package:flutter_hbb/duo/duo_apps.dart';
import 'package:flutter_hbb/duo/duo_editor.dart';
import 'package:flutter_hbb/duo/duo_hidden_field.dart';
import 'package:flutter_hbb/duo/duo_icons.dart';
import 'package:flutter_hbb/duo/duo_keyboard.dart';
import 'package:flutter_hbb/duo/duo_keypad.dart';
import 'package:flutter_hbb/duo/duo_rail.dart';
import 'package:flutter_hbb/duo/duo_screen_fit.dart';
import 'package:flutter_hbb/duo/duo_space_cursor.dart';
import 'package:flutter_hbb/models/model.dart';

/// Room the bar takes above the keyboard (for scrolling the desktop clear).
const double kDuoKeyBarSpace = kDuoGlassHeight + 16; // 8 above and below

/// What the keyboard (or a keypad in its place) and the bar over it take from the
/// bottom of the whole screen; 0 without one.
double duoKeyboardCut(BuildContext context) => !duoKeyboardUp(context)
    ? 0
    : kDuoKeyBarSpace +
        max(duoKeypadHeight(context),
            MediaQueryData.fromView(View.of(context)).viewInsets.bottom);

/// The desktop area plus the bar on top of the keyboard while it is up.
Widget duoWithKeyboardBar(FFI ffi, Widget desktop) {
  if (duoRailEnabled) {
    desktop = DuoResizeCover(child: desktop);
  }
  if (!duoKeyboardOverlay) return desktop;
  return Stack(children: [
    Positioned.fill(child: desktop),
    ValueListenableBuilder<DuoKeypad?>(
      valueListenable: duoKeypad,
      builder: (ctx, _, child) => Positioned(
          left: 8,
          right: 0, // the row ends where the rail's column begins
          bottom: 8 + duoKeypadHeight(ctx),
          child: child!),
      // The App Library's own search keyboard doesn't need these keys.
      child: ValueListenableBuilder<bool>(
        valueListenable: duoLibraryOpen,
        builder: (_, covered, child) =>
            Offstage(offstage: covered, child: child),
        child: DuoKeyBar(ffi: ffi),
      ),
    ),
  ]);
}

enum DuoMod { shift, ctrl, alt, cmd }

/// Which of the keys in the row are on, and why.
class DuoLatch {
  /// Longer than this is holding it, not a tap.
  static const tap = Duration(milliseconds: 300);

  final Set<DuoMod> _on = {};
  final Map<DuoMod, (DateTime, bool)> _held = {}; // since when; was it latched?

  bool on(DuoMod m) => _on.contains(m) || _held.containsKey(m);

  void down(DuoMod m, DateTime now) {
    _held[m] = (now, _on.contains(m));
    _on.add(m);
  }

  void up(DuoMod m, DateTime now) {
    final h = _held.remove(m);
    if (h == null) return;
    if (h.$2 || now.difference(h.$1) > tap) _on.remove(m);
  }

  /// VoiceOver's double tap.
  void toggle(DuoMod m) {
    if (!_on.remove(m)) _on.add(m);
  }

  /// A key was typed with them. The ones being held stay.
  void typed() {
    _on.removeWhere((m) => !_held.containsKey(m));
    _held.updateAll((_, h) => (h.$1, true)); // letting go turns it off
  }

  void clear() {
    _on.clear();
    _held.clear();
  }

  /// A finger is on one to hold it, not to tap it.
  bool holding(DateTime now) =>
      _held.values.any((h) => now.difference(h.$1) > tap);
}

/// The one for the row, and for the arrow keypad's ⇧.
class DuoMods extends ChangeNotifier {
  final _latch = DuoLatch();

  bool on(DuoMod m) => _latch.on(m);
  bool get holding => _latch.holding(DateTime.now());

  void _tell(FFI ffi, DuoMod m) {
    final i = ffi.inputModel, on = _latch.on(m);
    switch (m) {
      case DuoMod.shift:
        i.shift = on;
      case DuoMod.ctrl:
        i.ctrl = on;
      case DuoMod.alt:
        i.alt = on;
      case DuoMod.cmd:
        i.command = on;
    }
  }

  void press(FFI ffi, DuoMod m, bool down) {
    final now = DateTime.now(), was = _latch.on(m);
    down ? _latch.down(m, now) : _latch.up(m, now);
    if (down || was != _latch.on(m)) HapticFeedback.selectionClick();
    _tell(ffi, m);
    notifyListeners();
  }

  void toggle(FFI ffi, DuoMod m) {
    _latch.toggle(m);
    _tell(ffi, m);
    notifyListeners();
  }

  void _drop(FFI ffi, VoidCallback how) {
    final on = DuoMod.values.where(_latch.on).toList();
    if (on.isEmpty) return;
    how();
    for (final m in on) {
      _tell(ffi, m);
    }
    notifyListeners();
  }

  void typed(FFI ffi) => _drop(ffi, _latch.typed);

  /// Nothing may stay on that can't be seen.
  void letGo(FFI ffi) => _drop(ffi, _latch.clear);
}

final duoMods = DuoMods();

class DuoKeyBar extends StatefulWidget {
  final FFI ffi;
  const DuoKeyBar({super.key, required this.ffi});

  @override
  State<DuoKeyBar> createState() => _DuoKeyBarState();
}

class _DuoKeyBarState extends State<DuoKeyBar> with WidgetsBindingObserver {
  final _appsKey = GlobalKey();
  bool _wasUp = false;

  FFI get ffi => widget.ffi;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    DuoSpaceCursor.instance.listen(ffi);
    duoViewChanged.addListener(didChangeMetrics);
    duoKeypad.addListener(didChangeMetrics);
    duoTyped.addListener(_typed);
    duoMods.addListener(didChangeMetrics);
    DuoLibrary.instance.addListener(didChangeMetrics);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    duoViewChanged.removeListener(didChangeMetrics);
    duoKeypad.removeListener(didChangeMetrics);
    duoTyped.removeListener(_typed);
    duoMods.removeListener(didChangeMetrics);
    DuoLibrary.instance.removeListener(didChangeMetrics);
    super.dispose();
  }

  @override
  void didChangeMetrics() {
    if (mounted) setState(() {});
  }

  void _typed() => duoMods.typed(ffi);

  double? _pull; // how far down the finger is; null: not a swipe

  void _pulled(double by) {
    final pull = _pull;
    if (pull == null) return;
    _pull = pull + by;
    if (_pull! < 12) return; // after the first bit that makes it a swipe
    _pull = null;
    HapticFeedback.selectionClick();
    duoMods.letGo(ffi); // the swipe may have begun on one
    duoKeypad.value != null
        ? duoOpenKeypad(null)
        : DuoKeyboardHooks.close?.call();
  }

  DuoGlassItem _mod(DuoMod m, String label, {Widget? icon, String? text}) =>
      DuoGlassItem(
          icon: icon,
          text: text,
          textStyle: m == DuoMod.shift
              ? const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)
              : null,
          label: label,
          active: duoMods.on(m),
          onPress: (down) => duoMods.press(ffi, m, down),
          onTap: () => duoMods.toggle(ffi, m));

  // (left edge, button), measured in the owner's Figma file.
  List<(double, Widget)> _row() {
    const w = 42.0;
    final mac = duoIsMac(ffi);
    return [
      (
        0,
        DuoGlassCircle(
            width: w,
            item: DuoGlassItem(
                text: 'esc',
                label: 'Escape',
                onLift: true,
                onTap: () => duoEsc(ffi)))
      ),
      (
        49.4,
        DuoGlassCircle(
            width: w,
            item: DuoGlassItem(
                icon: const Icon(Icons.keyboard_tab, size: kDuoGlassIcon),
                label: 'Tab',
                onLift: true,
                onTap: () => duoTab(ffi)))
      ),
      (
        105,
        DuoGlassPill(itemWidth: 41, items: [
          _mod(DuoMod.shift, 'Shift', text: '⇧'),
          _mod(DuoMod.ctrl, 'Control',
              icon: const DuoBoldIcon(Icons.keyboard_control_key,
                  size: 21.9, outline: 0.44)),
          _mod(DuoMod.alt, mac ? 'Option' : 'Alt',
              icon: mac
                  ? const DuoBoldIcon(Icons.keyboard_option_key,
                      size: 19.9, outline: 0.4)
                  : null,
              text: mac ? null : 'alt'),
          _mod(DuoMod.cmd, mac ? 'Command' : 'Windows key',
              icon: Icon(mac ? Icons.keyboard_command_key : Icons.window,
                  size: 19.9)),
        ])
      ),
      (
        282.6,
        DuoGlassCircle(
            width: w,
            item: DuoGlassItem(
                icon: const DuoSvgIcon(DuoSvg.paste, width: kDuoGlassIcon),
                label: 'Paste',
                onLift: true,
                onTap: () => duoPaste(ffi)))
      ),
      (
        331.1,
        DuoFieldText.instance.available
            ? DuoGlassCircle(
                width: w,
                item: DuoGlassItem(
                    icon: duoEditIcon(),
                    label: 'Edit this text',
                    onLift: true,
                    onTap: () => duoOpenEditor(context)))
            : DuoGlassCircle(
                key: _appsKey,
                width: w,
                item: DuoGlassItem(
                    icon: const Icon(Icons.apps, size: kDuoGlassIcon),
                    label: 'Apps',
                    onLift: true,
                    onTap: () => duoOpenApps(context, _appsKey, ffi)))
      ),
    ];
  }

  static const double _width = 373.1;

  @override
  Widget build(BuildContext context) {
    final up = duoKeyboardUp(context);
    if (_wasUp && !up) {
      WidgetsBinding.instance.addPostFrameCallback((_) => duoMods.letGo(ffi));
    }
    _wasUp = up;
    if (!up) return const SizedBox.shrink();
    return LayoutBuilder(builder: (ctx, box) {
      // Full screen: stop where the side rail's column starts, as in the
      // side-rail view.
      final inset =
          duoFullScreen ? duoRailColumnWidth(MediaQuery.of(context)) : 0.0;
      final row = GestureDetector(
        behavior: HitTestBehavior.opaque, // between the buttons too
        onVerticalDragStart: (_) => _pull = duoMods.holding ? null : 0,
        onVerticalDragUpdate: (d) => _pulled(d.delta.dy),
        child: SizedBox(
          width: _width,
          height: kDuoGlassHeight,
          child: Stack(children: [
            for (final (left, w) in _row())
              Positioned(left: left, top: 0, child: w),
          ]),
        ),
      );
      // Only on a screen narrower than the design does it shrink.
      return Padding(
        padding: EdgeInsets.only(right: inset),
        child: Align(
          alignment: Alignment.centerLeft,
          heightFactor: 1,
          child: _width <= box.maxWidth - inset
              ? row
              : FittedBox(fit: BoxFit.scaleDown, child: row),
        ),
      );
    });
  }
}
