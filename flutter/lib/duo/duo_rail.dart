// DuoDesk: the side rail for the remote session, built to the owner's Figma file
// "DuoDesk UI" (2026-12-23; measurements in the notes folder,
// figma-handoff/build-103/design-changes.md).
//
// Two views. With the phone open it is always full screen; closed, it is
// picked in the settings:
//  - Side rail: the desktop stops at iOS's status column (clock, signal),
//    which is black, and the rail sits in it under the signal icon.
//  - Full screen: the desktop runs to the edge and the rail floats over it in
//    light glass. It can be swiped off the screen (duo_rail_hide.dart).
// Top to bottom, each group at a height of its own ([duoRailTops]):
//   [menus] [microphone, pointer, keyboard] [windows, window] [dock]
//   (the owner's wish to try, 2026-12-28); windows only if the app in front has
//   several, so the window button stays where it is when that one comes
//   keyboard up: [window] [pointer, hide keyboard] scroll preview, all in one
//   group with the menus
// the owner's names (docs/names.md): window = App, windows = Window.
// The open apps are behind the dock button, held (duo_apps_button.dart). Search
// takes the microphone's place if a swipe down doesn't bring it.
// Holding the keyboard button brings up the keypads (duo_keypad.dart).
// The keys are in the row on top of the keyboard (duo_keybar.dart).
// Buttons and their actions come from duo_actions.dart. Laptop mode
// (duo_laptop.dart) hides the rail.
//
// The microphone: duo_mic.dart.

import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/widgets/dialog.dart' show clientClose;
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/duo/duo_display_size.dart';
import 'package:flutter_hbb/duo/duo_library.dart';
import 'package:flutter_hbb/duo/duo_actions.dart';
import 'package:flutter_hbb/duo/duo_apps.dart';
import 'package:flutter_hbb/duo/duo_apps_button.dart';
import 'package:flutter_hbb/duo/duo_context.dart';
import 'package:flutter_hbb/duo/duo_desktop.dart';
import 'package:flutter_hbb/duo/duo_dock.dart';
import 'package:flutter_hbb/duo/duo_frame.dart';
import 'package:flutter_hbb/duo/duo_freeze.dart';
import 'package:flutter_hbb/duo/duo_gesture_engine.dart';
import 'package:flutter_hbb/duo/duo_gestures.dart';
import 'package:flutter_hbb/duo/duo_hd.dart';
import 'package:flutter_hbb/duo/duo_icon_bar.dart';
import 'package:flutter_hbb/duo/duo_icons.dart';
import 'package:flutter_hbb/duo/duo_keybar.dart';
import 'package:flutter_hbb/duo/duo_keyboard.dart';
import 'package:flutter_hbb/duo/duo_keypad.dart';
import 'package:flutter_hbb/duo/duo_island.dart';
import 'package:flutter_hbb/duo/duo_laptop.dart';
import 'package:flutter_hbb/duo/duo_lights.dart';
import 'package:flutter_hbb/duo/duo_menus.dart';
import 'package:flutter_hbb/duo/duo_mic.dart';
import 'package:flutter_hbb/duo/duo_hifi_settings.dart';
import 'package:flutter_hbb/duo/duo_pad.dart';
import 'package:flutter_hbb/duo/duo_picture.dart';
import 'package:flutter_hbb/duo/duo_picture_pick.dart';
import 'package:flutter_hbb/duo/duo_pill.dart';
import 'package:flutter_hbb/duo/duo_pill_edit.dart';
import 'package:flutter_hbb/duo/duo_pointer_show.dart';
import 'package:flutter_hbb/duo/duo_rail_hide.dart';
import 'package:flutter_hbb/duo/duo_setting_pictures.dart';
import 'package:flutter_hbb/duo/duo_sidebar.dart';
import 'package:flutter_hbb/duo/duo_swap.dart';
import 'package:flutter_hbb/duo/duo_toolbar.dart';
import 'package:flutter_hbb/duo/duo_windows.dart';
import 'package:flutter_hbb/duo/duo_windows_button.dart';
import 'package:flutter_hbb/duo/duo_remote.dart';
import 'package:flutter_hbb/duo/duo_terminal.dart';
import 'package:flutter_hbb/duo/duo_screen_fit.dart';
import 'package:flutter_hbb/duo/duo_scroll_button.dart';
import 'package:flutter_hbb/duo/duo_status.dart';
import 'package:flutter_hbb/duo/duo_touches.dart';
import 'package:flutter_hbb/duo/duo_window.dart';
import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_hbb/models/platform_model.dart';

const kDuoOptionRail = 'duo-rail';

/// Rail width when iOS gives no status column on the right (e.g. the status
/// bar is at the top).
const double kDuoRailWidth = 64;

bool? _railCache;

/// Tests don't run on iOS.
@visibleForTesting
bool duoRailForTest = false;

@visibleForTesting
DuoHd? duoRailHdForTest;

/// Rail on (default) on iOS.
bool get duoRailEnabled {
  if (duoRailForTest) return true;
  if (!isIOS) return false;
  return _railCache ??= bind.mainGetLocalOption(key: kDuoOptionRail) != 'N';
}

const kDuoOptionView = 'duo-view'; // 'full' = full screen, else side rail

bool? _fullCache;

/// The iPhone Duo is open: its big screen (669x951 pt) is in use, not the
/// cover screen (466x678 pt).
bool duoIsOpenSize(Size points) => points.shortestSide >= 560;

bool get duoPhoneOpen {
  final views = WidgetsBinding.instance.platformDispatcher.views;
  if (views.isEmpty) return false;
  final v = views.first;
  return duoIsOpenSize(v.physicalSize / v.devicePixelRatio);
}

bool? _wasOpen;

/// Opening or closing the phone can change the view.
void _checkOpen() {
  final open = duoPhoneOpen;
  if (open == _wasOpen) return;
  _wasOpen = open;
  duoTellPosture();
  duoApplyStatusIcon(otherwise: false);
  duoViewChanged.value++;
}

/// Full-screen view: desktop to the edge, glass rail floating over it.
/// Always, when the phone is open; the side rail is for the cover screen. A
/// regular iPhone is too narrow for it (the owner, 2026-12-27).
bool get duoFullScreen =>
    duoRailEnabled &&
    (duoPhoneOpen || duoOnRegularPhone || duoOnPad || _fullChosen);

/// What is picked for the closed phone.
bool get _fullChosen =>
    (_fullCache ??= bind.mainGetLocalOption(key: kDuoOptionView) == 'full');

/// Bumped when the view changes, so the session page rebuilds.
final duoViewChanged = ValueNotifier<int>(0);

Future<void> setDuoFullScreen(bool on, FFI ffi) async {
  _fullCache = on;
  await bind.mainSetLocalOption(key: kDuoOptionView, value: on ? 'full' : '');
  duoApplyStatusIcon(otherwise: false);
  duoViewChanged.value++;
  duoRefitDesktop();
}

/// The rail's column on the right: iOS's status column (clock, signal) on
/// the cover screen, or a plain band when there is none.
double duoRailColumnWidth(MediaQueryData mq) =>
    max(mq.padding.right, kDuoRailWidth);

/// Width taken from the desktop by the rail, in logical pixels. None in
/// full screen, where the rail floats over the desktop.
double duoRailBandWidth(MediaQueryData mq) {
  if (!duoRailEnabled || duoFullScreen) return 0;
  return duoRailColumnWidth(mq);
}

/// Where the text editor's buttons start, in the rail's column.
double duoEditorTop(MediaQueryData mq) => mq.padding.right < 40
    ? mq.padding.top + 12
    : duoBelowStatus(162, duoStatusBottom.value, mq.size.height);

/// The buttons' left edge in the column. In the status column they line up with
/// iOS's signal icon, whose centre is 36.17 pt into the 84 pt column; on the
/// open phone they end 10.9 from the edge (Figma).
double duoRailLeft(MediaQueryData mq) {
  if (mq.padding.right < 40) {
    return duoRailColumnWidth(mq) - 10.9 - kDuoCapsuleWidth;
  }
  return mq.padding.right * 36.17 / 84 - kDuoCapsuleWidth / 2;
}

/// How the rail's groups lie: the button heights the owner set by hand on the closed
/// phone, and the same on the open one. Keyboard down.
class DuoRailTops {
  final double menus, input, dock;
  const DuoRailTops._(this.menus, this.input, this.dock);
  static const full = DuoRailTops._(148.3, 290.3, 596.3);
  static const side = DuoRailTops._(169.3, 290.3, 597.2);

  /// The dock button right above the dock, 678 tall: that would cover it.
  static const dockUp = 535.3;

  /// Between the dock button and the window button's group over it.
  static const gap = 13.0;
}

/// Keeps groups of these [heights] apart and between [start] and [end], as near
/// to where they belong as they can be. Null: there is no room for them.
List<double>? duoRailFit(
    List<double> tops, List<double> heights, double start, double end) {
  const gap = 10.0;
  final need = heights.fold(0.0, (double a, h) => a + h) +
      gap * max(0, heights.length - 1);
  if (need > end - start) return null;
  final out = List.of(tops);
  var from = start;
  for (var i = 0; i < out.length; i++) {
    out[i] = max(out[i], from);
    from = out[i] + heights[i] + gap;
  }
  var to = end;
  for (var i = out.length - 1; i >= 0; i--) {
    out[i] = min(out[i], to - heights[i]);
    to = out[i] - gap;
  }
  return out;
}

/// Height taken from the desktop by laptop mode's keyboard, in points.
double duoLaptopCut(Size screen) {
  final split = duoLaptop.value;
  return split == null ? 0 : max(0, screen.height - split.top);
}

/// Puts [rail] to the right of [desktop], or over it in full screen; in laptop
/// mode the keyboard goes under it. [padSink] is for the UI preview.
Widget duoWithRail(DuoRail rail, Widget desktop, {DuoGestureSink? padSink}) {
  if (!duoRailEnabled) return desktop;
  return AnimatedBuilder(
    animation: Listenable.merge([duoViewChanged, duoLaptop, duoKeypad]),
    // The same widgets in both views, so opening or closing the phone doesn't
    // start the session page over.
    builder: (ctx, __) => AnnotatedRegion<SystemUiOverlayStyle>(
      // White status icon: the side rail is black.
      value: SystemUiOverlayStyle.light,
      child: DuoDockHost(
          ffi: rail.ffi,
          child: Stack(children: [
            Positioned(
              left: 0,
              top: 0,
              bottom: duoLaptopCut(MediaQuery.of(ctx).size),
              right: duoRailBandWidth(MediaQuery.of(ctx)),
              child: desktop,
            ),
            Positioned(
              left: 0,
              top: 0,
              bottom: duoLaptopCut(MediaQuery.of(ctx).size),
              right: duoRailBandWidth(MediaQuery.of(ctx)),
              child: const DuoFreezeLayer(),
            ),
            Positioned(
              left: 0,
              top: 0,
              bottom: duoLaptopCut(MediaQuery.of(ctx).size),
              right: duoRailBandWidth(MediaQuery.of(ctx)),
              child: const DuoContextStill(),
            ),
            Positioned(
              left: 0,
              top: 0,
              bottom: duoLaptopCut(MediaQuery.of(ctx).size),
              right: duoRailBandWidth(MediaQuery.of(ctx)),
              child: DuoBlurLayer(ffi: rail.ffi),
            ),
            Positioned(
              left: 0,
              top: 0,
              bottom: duoLaptopCut(MediaQuery.of(ctx).size),
              right: duoRailBandWidth(MediaQuery.of(ctx)),
              child: const DuoSwapLayer(),
            ),
            Positioned(
                top: 0,
                bottom: duoKeypadHeight(ctx),
                right: 0,
                child: Offstage(offstage: duoLaptopOn, child: rail)),
            // Keys and mouse buttons to hold, on the left.
            Positioned.fill(
                right: duoRailBandWidth(MediaQuery.of(ctx)),
                child: DuoPillLayer(ffi: rail.ffi)),
            const Positioned.fill(child: DuoSidebarHandle()),
            Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: DuoKeypadLayer(ffi: rail.ffi, sink: padSink)),
            if (duoLaptop.value case final split?)
              Positioned(
                left: 0,
                right: 0,
                top: split.bottom,
                bottom: 0,
                child: DuoLaptopDeck(
                    ffi: rail.ffi,
                    showRustDeskToolbar: rail.showRustDeskToolbar,
                    sink: padSink),
              ),
          ])),
    ),
  );
}

/// A list of shortcuts in a popover next to [anchor].
void duoShortcutMenu(
    BuildContext context, GlobalKey anchor, FFI ffi, List<DuoShortcut> items) {
  duoPopover(context, anchor,
      width: 260,
      builder: (close) => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final s in items)
                InkWell(
                  onTap: () {
                    close();
                    s.send(ffi);
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 20, vertical: 10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(s.title,
                            style: const TextStyle(
                                color: Colors.white, fontSize: 19)),
                        Text(s.keys,
                            style: const TextStyle(
                                color: Colors.white54, fontSize: 14)),
                      ],
                    ),
                  ),
                ),
            ],
          ));
}

// ---------------------------------------------------------------- rail

class DuoRail extends StatefulWidget {
  final FFI ffi;
  final VoidCallback toggleKeyboard;
  final VoidCallback showRustDeskToolbar;
  const DuoRail(
      {super.key,
      required this.ffi,
      required this.toggleKeyboard,
      required this.showRustDeskToolbar});

  @override
  State<DuoRail> createState() => _DuoRailState();
}

class _DuoRailState extends State<DuoRail> with WidgetsBindingObserver {
  final _menuKey = GlobalKey();

  /// It changes groups with the keyboard, and what it opened has to stay.
  final _windowKey = GlobalKey();

  FFI get ffi => widget.ffi;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    ffi.ffiModel.addListener(_changed);
    duoViewChanged.addListener(_changed);
    duoControlsTap.addListener(_controlsTap);
    duoStatusBottom.addListener(_changed);
    duoStatusEnd.addListener(_changed);
    duoLibraryOpen.addListener(_changed);
    DuoLibrary.instance.addListener(_changed);
    DuoAppsLink.instance.addListener(_changed);
    DuoWindows.instance.addListener(_windowsChanged);
    DuoPhoneDock.instance.addListener(_dockChanged);
    duoKeypad.addListener(_changed);
    ffi.ffiModel.addListener(_mode);
    duoLaptop.addListener(_mode);
    _mode();
    DuoMove.instance.snapped.addListener(_changed);
    DuoMic.instance.addListener(_changed);
    DuoMenus.instance.settings = _settings;
    duoWatchStatus();
    _wasOpen = duoPhoneOpen;
  }

  /// The Mac's menu bar can hide for a finger only.
  void _mode() => DuoMenus.instance.touchIs(!DuoPhoneDock.pointerMode(ffi));

  int _windows = 0;

  /// Not for every picture that comes in.
  void _windowsChanged() {
    final w = DuoWindows.instance;
    final n = w.showButton ? w.frontAll.length : 0;
    if (n == _windows) return;
    _windows = n;
    _changed();
  }

  bool _dockUp = false;

  void _dockChanged() {
    final up = DuoPhoneDock.instance.isOpen;
    if (up == _dockUp) return;
    _dockUp = up;
    _changed();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    ffi.ffiModel.removeListener(_changed);
    duoViewChanged.removeListener(_changed);
    duoControlsTap.removeListener(_controlsTap);
    duoStatusBottom.removeListener(_changed);
    duoStatusEnd.removeListener(_changed);
    duoLibraryOpen.removeListener(_changed);
    DuoLibrary.instance.removeListener(_changed);
    DuoAppsLink.instance.removeListener(_changed);
    DuoWindows.instance.removeListener(_windowsChanged);
    DuoPhoneDock.instance.removeListener(_dockChanged);
    duoKeypad.removeListener(_changed);
    ffi.ffiModel.removeListener(_mode);
    duoLaptop.removeListener(_mode);
    DuoMove.instance.snapped.removeListener(_changed);
    DuoMic.instance.removeListener(_changed);
    if (DuoMenus.instance.settings == _settings) {
      DuoMenus.instance.settings = null;
    }
    super.dispose();
  }

  @override
  void didChangeMetrics() {
    _checkOpen();
    duoLaptopCheck();
    _changed();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  /// Four-finger tap: the floating rail comes back if it was swiped away,
  /// else it goes; the side rail is always there, so it opens the
  /// session panel.
  void _controlsTap() {
    if (!mounted || duoLaptopOn || duoKeyboardUp(context)) return;
    if (duoFullScreen && duoRailHide.hidden) {
      duoRailHide.set(false);
    } else if (duoFullScreen) {
      duoRailHide.set(true);
    } else {
      _settings();
    }
  }

  void _settings() => showDuoSessionPanel(context, _menuKey, ffi,
      showRustDeskToolbar: widget.showRustDeskToolbar);

  void _toggleTouch() {
    ffi.ffiModel.toggleTouchMode();
    bind.mainSetLocalOption(
        key: kOptionTouchMode, value: ffi.ffiModel.touchMode ? 'Y' : 'N');
    HapticFeedback.selectionClick();
    if (!ffi.ffiModel.touchMode) DuoPointerShow.start(context, ffi);
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final up = duoKeyboardUp(context);
    final glass = duoFullScreen;
    final touch = ffi.ffiModel.touchMode;
    Widget icon(IconData i) => DuoRailButton.materialIcon(i);
    Widget svg(String s) => DuoSvgIcon(s, width: kDuoRailIconSize);

    final searches = !DuoIconBar.instance.usable;
    final pointer = DuoRailButton(
        icon: touch
            ? icon(Icons.pan_tool_alt_outlined)
            : const DuoPointerIcon(size: kDuoRailIconSize),
        label: touch ? 'Touch mode' : 'Mouse mode',
        onTap: _toggleTouch);
    final keyboard = DuoKeyboardButton(toggle: widget.toggleKeyboard, up: up);

    // Above the pointer; on the Duo in the microphone's place (the owner,
    // 2026-12-27). One that is on stays, or it couldn't be turned off.
    final scrolls = duoShowsScrollButton(ffi);
    final scroll = [if (scrolls) DuoScrollButton(ffi: ffi)];
    final noMic =
        scrolls && !searches && !duoOnRegularPhone && !DuoMic.instance.on;

    final menus = DuoMenus.instance.available;
    // The front app to one half, another one beside it. Upright there is much
    // room for it; on its side only the way back (the owner, 2026-12-27).
    final snapped = DuoMove.instance.snapped.value;
    final tallPhone = mq.size.height > mq.size.width;
    // Unfolded there is room either way.
    final snap = !up &&
        DuoMove.instance.hasButton &&
        (tallPhone || snapped || duoPhoneOpen);
    // The menus and settings are in what a swipe down brings, and so does this
    // button (the owner, 2026-12-27, in place of the big toolbar's). A computer that
    // can't do that has them in a list beside it.
    final bar = DuoIconBar.instance;
    final old = !menus || !bar.usable;
    final pulls = !old && bar.usable && (tallPhone || !snapped);
    final window = DuoWindowButton(
        key: _windowKey,
        ffi: ffi,
        child: SizedBox(
            width: kDuoCapsuleWidth,
            height: kDuoRailButtonHeight,
            child: Center(
                child: DuoFrontAppIcon(
                    size: kDuoFrontAppSize,
                    plain: kDuoRailIconSize,
                    glass: glass))));
    final top = [
      if (pulls)
        DuoRailButton(
            key: _menuKey,
            icon: svg(DuoSvg.menu),
            label: 'Menus',
            onTap: () {
              if (bar.isOpen) return bar.hide();
              DuoPhoneDock.instance.hide();
              bar.show();
            },
            onHold: _settings), // (the owner, 2026-12-27)
      if (snap)
        DuoRailButton(
            icon: svg(snapped ? DuoSvg.unsnap : DuoSvg.snap),
            label: snapped ? 'Full screen again' : 'Snap',
            onTap: () => DuoMove.instance.snapButton(Overlay.of(context), ffi)),
      if (old)
        DuoRailButton(
            key: _menuKey,
            icon: svg(DuoSvg.menu),
            label: menus ? 'Menus' : 'Settings',
            onTap: () => menus
                ? showDuoMenus(context, _menuKey, settings: _settings)
                : _settings(),
            onHold: menus ? _settings : null),
    ];
    final input = [
      if (!noMic)
        searches
            // Else it is at the top of what a swipe down brings, as on an iPhone.
            ? DuoRailButton(
                icon: icon(Icons.search),
                label: 'Search',
                onTap: () => duoSpotlight(ffi))
            : DuoRailButton(
                icon: ListenableBuilder(
                    listenable: DuoMic.instance,
                    builder: (_, __) => DuoMic.instance.on
                        ? const Icon(Icons.mic,
                            size: kDuoRailIconSize, color: kDuoMicOn)
                        : icon(Icons.mic_none)),
                label: 'Microphone',
                onTap: DuoAppsLink.instance.toggleMic),
      ...scroll,
      pointer,
      keyboard,
    ];
    final dock = DuoDockButton(
        ffi: ffi,
        child: SizedBox(
            width: kDuoCapsuleWidth,
            height: kDuoRailButtonHeight,
            child: Center(child: svg(DuoSvg.showDock))));
    final windows = DuoWindowsButton(ffi: ffi);

    final left = max(0.0, duoRailLeft(mq));
    final width = duoRailColumnWidth(mq);

    /// Name, top, buttons. [h]: down to the keyboard, if that is up.
    List<(String, double, List<Widget>)> groups(double h) {
      if (up) {
        // On the Duo there is no microphone here either.
        final keys = duoOnRegularPhone ? scroll : const <Widget>[];
        // Measured up from the keyboard, which is at 374 in the drawing.
        return top.isNotEmpty
            ? [
                (
                  'window',
                  h - 282.7 - 48 * keys.length,
                  [window, ...top, ...keys, pointer, keyboard]
                )
              ]
            : [
                ('window', h - 257.7, [window]),
                ('input', h - 184.7, [...keys, pointer, keyboard]),
              ];
      }
      final t = glass ? DuoRailTops.full : DuoRailTops.side;
      final several = DuoWindows.instance.showButton;
      // A regular iPhone is taller: as far from the bottom as on the closed Duo,
      // for the thumb.
      // An iPad is held at the middle of its side.
      final tall = duoOnRegularPhone
          ? max(0.0, h - 678)
          : duoOnPad
              ? max(0.0, (h - 678) / 2)
              : 0.0;
      final low = min(0.0, h - 678) + tall;
      // Where the dock lies over the dock button. Not in the side rail, the
      // dock stops beside that (the owner, 2026-12-24).
      final covered = glass &&
          DuoPhoneDock.instance.isOpen &&
          h - kDuoDockMargin - kDuoDockHeight < t.dock + tall + 48;
      final dockTop = covered ? DuoRailTops.dockUp + low : t.dock + tall;
      // The windows button comes and goes below the window button, which always
      // stays where it is with both (the owner, 2026-12-28).
      final app = [window, if (several) windows];
      final appTop = dockTop - DuoRailTops.gap - DuoRailCapsule.heightOf(2);
      // More buttons than on the Duo, or the dock below: upwards.
      final inputTop = min(t.input + tall - 36 * max(0, input.length - 3),
          appTop - 10 - DuoRailCapsule.heightOf(input.length));
      return [
        if (top.isNotEmpty)
          ('menus', t.menus + tall - 62 * max(0, top.length - 1), top),
        ('input', inputTop, input),
        ('app', appTop, app),
        ('dock', dockTop, [dock]),
      ];
    }

    // Full screen: the buttons can be swiped off to the right, and make room
    // for what a swipe down brings.
    Widget slides(Widget child) => AnimatedBuilder(
          animation: Listenable.merge(
              [duoRailHide.position, DuoIconBar.instance.position]),
          child: child,
          builder: (_, child) {
            final x = glass
                ? max(duoRailHide.position.value,
                    DuoIconBar.instance.position.value)
                : 0.0;
            return Offstage(
              offstage: x >= 1,
              child: Transform.translate(
                  offset: Offset(x * (width + 8), 0), child: child),
            );
          },
        );
    Widget swipes(Widget child) => GestureDetector(
          // Count from where the finger landed: every bit is needed here.
          dragStartBehavior: DragStartBehavior.down,
          onHorizontalDragUpdate:
              glass ? (d) => duoRailHide.drag(d.delta.dx, width) : null,
          onHorizontalDragEnd: glass
              ? (d) => duoRailHide.drop(d.velocity.pixelsPerSecond.dx)
              : null,
          child: child,
        );
    final hd = isIOS && DuoHd.available ? DuoHd.of(ffi) : duoRailHdForTest;
    Widget capsule(List<Widget> buttons, bool topmost) {
      final it = DuoRailCapsule(glass: glass, children: buttons);
      return hd == null || !topmost ? it : DuoWifiWarning(hd: hd, child: it);
    }

    return Container(
      width: width,
      color: glass ? null : Colors.black,
      child: LayoutBuilder(
        builder: (ctx, box) {
          final h = box.maxHeight;
          // On its side, the closed phone has the camera at the bottom.
          final (_, end) =
              duoRailSpan(0, duoStatusBottom.value, duoStatusEnd.value, h);
          // Below a tall status icon (Now Playing). Not shown with the keyboard.
          final start = up ? 8.0 : duoBelowStatus(8, duoStatusBottom.value, h);
          const previewW = 43.5, previewH = 59.6;
          final all = groups(h);
          final heights = [
            for (final g in all) DuoRailCapsule.heightOf(g.$3.length)
          ];
          final tops = [for (final g in all) g.$2];
          final low = up ? end - previewH - 5 - 10 : end - 6;
          // No room for both: the preview goes.
          var fit = duoRailFit(tops, heights, start, low);
          final preview = up && fit != null;
          if (up) fit ??= duoRailFit(tops, heights, start, end - 6);
          final covered = duoLibraryOpen.value;
          return Stack(clipBehavior: Clip.none, children: [
            if (fit != null)
              for (final (i, g) in all.indexed)
                AnimatedPositioned(
                  key: ValueKey(g.$1),
                  duration: const Duration(milliseconds: 250),
                  curve: Curves.easeOut,
                  top: fit[i],
                  left: left,
                  child: Offstage(
                      offstage: covered,
                      child: slides(swipes(capsule(g.$3, i == 0)))),
                )
            else
              Positioned(
                top: start,
                left: left,
                child: Offstage(
                  offstage: covered,
                  child: slides(swipes(ConstrainedBox(
                    constraints:
                        BoxConstraints(maxHeight: max(60, end - 6 - start)),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.topCenter,
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        for (final (i, g) in all.indexed) ...[
                          if (i > 0) const SizedBox(height: 10),
                          capsule(g.$3, i == 0),
                        ]
                      ]),
                    ),
                  ))),
                ),
              ),
            // Lives while the keyboard is down too (draws nothing): it
            // scrolls the pointer into view when the keyboard opens.
            Positioned(
              key: const ValueKey('preview'),
              bottom: 5,
              left: left + (kDuoCapsuleWidth - previewW) / 2,
              child: Offstage(
                offstage: covered || (up && !preview),
                child: slides(DuoScrollPreview(
                    ffi: ffi,
                    glass: glass,
                    width: previewW,
                    visibleHeight: h - kDuoKeyBarSpace)),
              ),
            ),
          ]);
        },
      ),
    );
  }
}

// ---------------------------------------------------------------- popover

/// A dark glass panel beside the rail, level with [anchor].
void duoPopover(BuildContext context, GlobalKey anchor,
    {required double width,
    required Widget Function(VoidCallback close) builder}) {
  final box = anchor.currentContext?.findRenderObject() as RenderBox?;
  final anchorRect =
      box == null ? null : box.localToGlobal(Offset.zero) & box.size;
  showGeneralDialog(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Close',
    barrierColor: Colors.black26,
    transitionDuration: const Duration(milliseconds: 150),
    pageBuilder: (ctx, _, __) {
      final mq = MediaQuery.of(ctx);
      final close = () => Navigator.of(ctx).pop();
      final band = duoRailColumnWidth(mq);
      final w = width.clamp(200.0, mq.size.width - band - 24.0);
      // In the rail: beside it, level with the button's bottom.
      // Elsewhere (the keyboard bar): above the button.
      final inRail =
          anchorRect == null || anchorRect.left >= mq.size.width - band - 1;
      final bottomOfAnchor = anchorRect?.bottom ?? mq.size.height / 2;
      final all = mq.size.height - mq.padding.vertical - 24;
      // The pill at the top: under it.
      final under = !inRail && anchorRect.bottom < mq.size.height / 3;
      // Level with the button, but with room for a useful height above.
      final lowest = mq.padding.bottom + 12;
      final bottom = inRail
          ? (mq.size.height - bottomOfAnchor)
              .clamp(lowest, lowest + max(0.0, all - 420))
          : mq.size.height - anchorRect.top + 8;
      // Never off the top of the screen.
      final maxH = max(
          120.0,
          under
              ? mq.size.height - anchorRect.bottom - 8 - lowest
              : mq.size.height - bottom - mq.padding.top - 12);
      return Stack(children: [
        Positioned(
          right: inRail ? band + 4 : null,
          left: inRail
              ? null
              : anchorRect.left.clamp(8.0, mq.size.width - band - w - 8),
          top: under ? anchorRect.bottom + 8 : null,
          bottom: under ? null : bottom,
          width: w,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: maxH),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(34),
              child: BackdropFilter(
                filter: ui.ImageFilter.blur(sigmaX: 24, sigmaY: 24),
                child: Material(
                  color: const Color(0xCC3A3A3C),
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: builder(close),
                  ),
                ),
              ),
            ),
          ),
        ),
      ]);
    },
    transitionBuilder: (ctx, anim, _, child) =>
        FadeTransition(opacity: anim, child: child),
  );
}

// ---------------------------------------------------------------- session panel

void showDuoSessionPanel(BuildContext context, GlobalKey anchor, FFI ffi,
    {required VoidCallback showRustDeskToolbar}) {
  showGeneralDialog(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Close',
    barrierColor: Colors.black38,
    transitionDuration: const Duration(milliseconds: 180),
    pageBuilder: (ctx, _, __) {
      final mq = MediaQuery.of(ctx);
      return Stack(children: [
        Positioned.fromRect(
          rect: duoSettingsPlace(mq.size, mq.padding, duoRailColumnWidth(mq)),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(34),
            child: BackdropFilter(
              filter: ui.ImageFilter.blur(sigmaX: 24, sigmaY: 24),
              child: Material(
                color: const Color(0xD9323336),
                child: _SessionPanel(
                    ffi: ffi,
                    close: () => Navigator.of(ctx).pop(),
                    showRustDeskToolbar: showRustDeskToolbar),
              ),
            ),
          ),
        ),
      ]);
    },
    transitionBuilder: (_, a, __, child) =>
        FadeTransition(opacity: a, child: child),
  );
}

/// All of the screen beside the rail (the owner: it was a small panel up in the
/// corner), but not so wide that it falls apart.
Rect duoSettingsPlace(Size screen, EdgeInsets padding, double rail) {
  const edge = 12.0;
  final top = max(edge, padding.top), low = max(edge, padding.bottom);
  final room = screen.width - rail - 4 - edge;
  final w = min(room, 900.0);
  return Rect.fromLTWH(
      edge + (room - w) / 2, top, w, max(120, screen.height - top - low));
}

class _SessionPanel extends StatefulWidget {
  final FFI ffi;
  final VoidCallback close;
  final VoidCallback showRustDeskToolbar;
  const _SessionPanel(
      {required this.ffi,
      required this.close,
      required this.showRustDeskToolbar});

  @override
  State<_SessionPanel> createState() => _SessionPanelState();
}

class _SessionPanelState extends State<_SessionPanel> {
  bool _audioOff = false;

  FFI get ffi => widget.ffi;

  @override
  void initState() {
    super.initState();
    if (duoDockAvailable) duoDock(); // it may have changed on the Mac
    if (DuoMenus.instance.canHideBar) DuoMenus.instance.connected();
    _audioOff = bind.sessionGetToggleOptionSync(
        sessionId: ffi.sessionId, arg: 'disable-audio');
  }

  Widget _section(String title, Widget child) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 10, 20, 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title,
                style: const TextStyle(
                    color: Colors.white,
                    fontSize: 20,
                    fontWeight: FontWeight.w600)),
            const SizedBox(height: 10),
            child,
          ],
        ),
      );

  Widget _button(String text, IconData icon, VoidCallback onTap,
          {Color color = Colors.white}) =>
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 6, 20, 6),
        child: Material(
          color: Colors.white10,
          borderRadius: BorderRadius.circular(22),
          child: InkWell(
            borderRadius: BorderRadius.circular(22),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 14),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon, color: color),
                  const SizedBox(width: 10),
                  Text(text, style: TextStyle(color: color, fontSize: 18)),
                ],
              ),
            ),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final fit = duoAutoFitEnabled;
    final header = Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 12, 4),
      child: Row(children: [
        const Expanded(
          child: Text('DuoDesk Settings',
              style: TextStyle(
                  color: Colors.white,
                  fontSize: 24,
                  fontWeight: FontWeight.w600)),
        ),
        TextButton(
          onPressed: widget.close,
          style: TextButton.styleFrom(
            backgroundColor: Colors.white12,
            shape: const StadiumBorder(),
            padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 12),
          ),
          child: const Text('Done',
              style: TextStyle(color: Colors.white, fontSize: 18)),
        ),
      ]),
    );
    final all = [
      if (duoIsMac(ffi))
        _button('Use as a Remote', Icons.touch_app_outlined, () {
          widget.close();
          duoSwitchToRemote();
        }),
      _button('Open a Terminal', Icons.terminal, () {
        widget.close();
        duoSwitchToTerminal();
      }),
      if (!duoPhoneOpen &&
          !duoOnRegularPhone &&
          !duoOnPad) // always full screen
        _section(
            'View',
            DuoPictureChoice(
              choices: const [
                (DuoPicture.sideRail, 'Fixed Vertical Bar'),
                (DuoPicture.fullScreen, 'Floating Buttons')
              ],
              selected: duoFullScreen ? 1 : 0,
              onChanged: (i) async {
                widget.close();
                await setDuoFullScreen(i == 1, ffi);
              },
            )),
      // Regular iPhones switch with it between one app and all of the desktop;
      // on the Duo the computer keeps its own screen (the owner's words, 2026-12-27).
      _section(
          'Screen Size',
          DuoPictureChoice(
            choices: [
              (
                duoOnRegularPhone ? DuoPicture.oneApp : DuoPicture.fitsPhone,
                '$duoDeviceWord Optimized'
              ),
              (
                duoOnRegularPhone ? DuoPicture.desktop : DuoPicture.asIs,
                'Full Desktop'
              )
            ],
            selected: fit && !DuoDesktop.on ? 0 : 1,
            onChanged: (i) async {
              if (duoOnRegularPhone) {
                widget.close();
                if (!fit) await setDuoAutoFit(true);
                DuoDesktop.set(i == 1);
                return;
              }
              await setDuoAutoFit(i == 0);
              if (mounted) setState(() {});
            },
          )),
      if (DuoDesktop.on)
        _section(
            'Move the Picture',
            DuoPictureChoice(
              choices: const [
                (DuoPicture.oneFinger, 'One Finger'),
                (DuoPicture.twoFingers, 'Two Fingers')
              ],
              selected: DuoDesktop.oneFinger ? 0 : 1,
              onChanged: (i) async {
                await DuoDesktop.setOneFinger(i == 0);
                if (mounted) setState(() {});
              },
            )),
      if (fit)
        _section('Display Size', DuoDisplaySizePicker(onChanged: () {
          Future.microtask(() {
            if (mounted) setState(() {});
          });
        })),
      _section(
          'Dock',
          DuoPictureChoice(
            choices: const [
              (DuoPicture.dockByButton, 'Dock Button'),
              (DuoPicture.swipeDock, 'Swipe Up Dock')
            ],
            selected: DuoPhoneDock.instance.on ? 1 : 0,
            onChanged: (i) {
              DuoPhoneDock.instance.setOn(i == 1);
              setState(() {});
            },
          )),
      _section(
          'Modifier Pill',
          DuoPictureChoice(
            choices: [
              (DuoPicture.pillOff, 'Off'),
              if (!duoOnPad) (DuoPicture.pillUnfolded, 'Unfolded'),
              (DuoPicture.pillAlways, duoOnPad ? 'On' : 'Always')
            ],
            selected: duoOnPad
                ? min(DuoPill.instance.when.index, 1)
                : DuoPill.instance.when.index,
            onChanged: (i) => setState(() => DuoPill.instance
                .setWhen(DuoPillWhen.values[duoOnPad && i == 1 ? 2 : i])),
          )),
      _button('Pill Buttons', Icons.keyboard_command_key, () {
        final nav = Navigator.of(context, rootNavigator: true).context;
        widget.close();
        showDuoPillSheet(nav, ffi);
      }),
      if (duoLaptopPossible || duoLaptopOn)
        _section(
            'Laptop Mode',
            DuoPictureChoice(
              choices: const [
                (DuoPicture.laptopOff, 'Off'),
                (DuoPicture.laptopOn, 'Keyboard Below')
              ],
              selected: duoLaptopOn ? 1 : 0,
              onChanged: (i) {
                widget.close();
                setDuoLaptop(i == 1);
              },
            )),
      if (DuoMenus.instance.canHideBar)
        _section(
            'Menu Bar',
            ValueListenableBuilder<bool?>(
              valueListenable: DuoMenus.instance.barHidden,
              builder: (_, hidden, __) => DuoPictureChoice(
                choices: const [
                  (DuoPicture.barShown, 'Show'),
                  (DuoPicture.barHidden, 'Hide')
                ],
                selected: hidden == null
                    ? -1
                    : (DuoMenus.instance.wantsBarHidden ? 1 : 0),
                onChanged: (i) => DuoMenus.instance.setBarHidden(i == 1),
              ),
            )),
      if (DuoMenus.instance.canHideBar)
        _section(
            'Hide Menu Bar for Touch',
            DuoPictureChoice(
              choices: const [
                (DuoPicture.barShown, 'Off'),
                (DuoPicture.barHidden, 'On')
              ],
              selected: DuoMenus.instance.hidesForTouch ? 1 : 0,
              onChanged: (i) async {
                await DuoMenus.instance.setHidesForTouch(i == 1);
                if (mounted) setState(() {});
              },
            )),
      if (!duoOnRegularPhone) // there it comes with the desktop
        _section(
            'Scroll Button in Mouse Mode',
            DuoPictureChoice(
              choices: const [
                (DuoPicture.scrollOff, 'Off'),
                (DuoPicture.scrollOn, 'On')
              ],
              selected: duoScrollOnDuo ? 1 : 0,
              onChanged: (i) => setState(() {
                setDuoScrollOnDuo(i == 1);
                duoViewChanged.value++;
              }),
            )),
      if (DuoToolbar.instance.available)
        _section(
            'Touch Toolbar',
            DuoPictureChoice(
              choices: const [
                (DuoPicture.toolbarOff, 'Off'),
                (DuoPicture.toolbarOn, 'On')
              ],
              selected: DuoToolbar.instance.on ? 1 : 0,
              onChanged: (i) => setState(() {
                DuoToolbar.instance.setOn(i == 1);
                duoViewChanged.value++;
              }),
            )),
      if (DuoToolbar.instance.available && DuoToolbar.instance.on)
        const DuoToolbarLeast(),
      if (duoCanHideBanners)
        _section(
            'Mac Notifications',
            DuoPictureChoice(
              choices: const [
                (DuoPicture.bannerShown, 'Show'),
                (DuoPicture.bannerHidden, 'Hide')
              ],
              selected: duoBannersHidden ? 1 : 0,
              onChanged: (i) async {
                await setDuoBannersHidden(i == 1);
                if (mounted) setState(() {});
              },
            )),
      if (duoDockAvailable)
        _section(
            ffi.ffiModel.pi.platform == kPeerPlatformWindows
                ? 'Taskbar'
                : (duoIsMac(ffi) ? 'Mac Dock' : 'Dock'),
            ValueListenableBuilder<bool?>(
              valueListenable: duoDockHidden,
              builder: (_, hidden, __) => DuoPictureChoice(
                choices: const [
                  (DuoPicture.dockShown, 'Show'),
                  (DuoPicture.dockHidden, 'Hide')
                ],
                selected: hidden == null ? -1 : (hidden ? 1 : 0),
                onChanged: (i) => setDuoDockHidden(i == 1),
              ),
            )),
      if (!duoDockAvailable || duoDockHidden.value == true)
        _button(duoIsMac(ffi) ? 'Peek at Dock' : 'Peek at Taskbar',
            Icons.call_to_action_outlined, () {
          widget.close();
          duoShowDock(ffi);
        }),
      _section(
          'Picture',
          ListenableBuilder(
            listenable: DuoPictureQuality.of(ffi)?.changes ??
                const AlwaysStoppedAnimation(null),
            builder: (_, __) {
              final picture = DuoPictureQuality.of(ffi);
              return DuoPicturePick(
                picks: DuoPictureMode.picks,
                mode: picture?.mode,
                onPick: (m) {
                  picture?.pick(m);
                  // It has things to say, like its PIN.
                  if (m == DuoPictureMode.hifi) widget.close();
                },
              );
            },
          )),
      if (isIOS && DuoHd.available) ...[
        _button('HiFi Settings', Icons.tune, () {
          widget.close();
          duoHifiSettings(ffi);
        }),
        _section(
            'Picture Details',
            DuoSegmented(
              labels: const ['Hide', 'Show'],
              selected: ffi.qualityMonitorModel.show ? 1 : 0,
              onChanged: (i) async {
                if ((i == 1) == ffi.qualityMonitorModel.show) return;
                await bind.sessionToggleOption(
                    sessionId: ffi.sessionId, value: 'show-quality-monitor');
                await ffi.qualityMonitorModel
                    .checkShowQualityMonitor(ffi.sessionId);
                if (mounted) setState(() {});
              },
            )),
      ],
      _section(
          'Sound',
          DuoSegmented(
            labels: ['On $duoDeviceWord', 'Off'],
            selected: _audioOff ? 1 : 0,
            onChanged: (i) async {
              if ((i == 1) != _audioOff) {
                await bind.sessionToggleOption(
                    sessionId: ffi.sessionId, value: 'disable-audio');
                setState(() => _audioOff = !_audioOff);
              }
            },
          )),
      _section(
          'Keyboard',
          DuoPictureChoice(
            choices: const [
              (DuoPicture.keyboardOpens, 'Opens for Text'),
              (DuoPicture.keyboardManual, 'Manual')
            ],
            selected: duoAutoKeyboard ? 0 : 1,
            onChanged: (i) async {
              await setDuoAutoKeyboard(i == 0);
              setState(() {});
            },
          )),
      _section(
          'Touch',
          DuoPictureChoice(
            choices: const [
              (DuoPicture.trackpad, 'Trackpad'),
              (DuoPicture.direct, 'Direct')
            ],
            selected: ffi.ffiModel.touchMode ? 1 : 0,
            onChanged: (i) {
              if ((i == 1) != ffi.ffiModel.touchMode) {
                ffi.ffiModel.toggleTouchMode();
                bind.mainSetLocalOption(
                    key: kOptionTouchMode, value: i == 1 ? 'Y' : 'N');
                if (i == 0) DuoPointerShow.start(context, ffi);
              }
              setState(() {});
            },
          )),
      const SizedBox(height: 8),
      _button('Gestures', Icons.touch_app_outlined, () {
        final nav = Navigator.of(context, rootNavigator: true).context;
        widget.close();
        showDuoGestureSheet(nav, ffi);
      }),
      _button('More RustDesk Tools', Icons.tune, () {
        widget.close();
        widget.showRustDeskToolbar();
      }),
      const DuoShowTouchesSwitch(),
      _button('Disconnect', Icons.close, () {
        widget.close();
        clientClose(ffi.sessionId, ffi);
      }, color: const Color(0xFFFF6961)),
    ];
    return Column(
      children: [
        const SizedBox(height: 10),
        header,
        Expanded(
          child: LayoutBuilder(builder: (_, box) {
            Widget column(List<Widget> some) => Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: some);
            // Read down the left one first.
            final half = (all.length / 2).ceil();
            return SingleChildScrollView(
              padding: const EdgeInsets.only(bottom: 16),
              child: box.maxWidth < 560
                  ? column(all)
                  : Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                          Expanded(child: column(all.sublist(0, half))),
                          Expanded(child: column(all.sublist(half))),
                        ]),
            );
          }),
        ),
      ],
    );
  }
}

class DuoSegmented extends StatelessWidget {
  final List<String> labels;
  final int selected;
  final ValueChanged<int> onChanged;

  /// Can't be picked now.
  final int? off;

  /// Why, under its name.
  final String offNote;
  const DuoSegmented(
      {required this.labels,
      required this.selected,
      required this.onChanged,
      this.off,
      this.offNote = ''});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          color: Colors.white10,
          borderRadius: BorderRadius.circular(26),
        ),
        child: Row(children: [
          for (var i = 0; i < labels.length; i++)
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: i == off
                    ? null
                    : () {
                        HapticFeedback.selectionClick();
                        onChanged(i);
                      },
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 150),
                  // As high as the others with the note in it.
                  padding: EdgeInsets.symmetric(vertical: i == off ? 5 : 12),
                  decoration: BoxDecoration(
                    color: i == selected ? Colors.white24 : Colors.transparent,
                    borderRadius: BorderRadius.circular(22),
                  ),
                  alignment: Alignment.center,
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    Text(labels[i],
                        style: TextStyle(
                            color: i == off
                                ? Colors.white24
                                : (i == selected
                                    ? Colors.white
                                    : Colors.white70),
                            fontSize: 17)),
                    if (i == off && offNote.isNotEmpty)
                      Text(offNote,
                          maxLines: 1,
                          style: const TextStyle(
                              color: Colors.white54, fontSize: 11)),
                  ]),
                ),
              ),
            ),
        ]),
      );
}
