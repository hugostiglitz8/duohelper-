// DuoDesk: what comes down from the top edge with the finger (the owner's layout):
//
//   search, and the way to DuoDesk's own settings, always at the top
//   page 1   the File Menu: the front app's menus, File, Edit... (duo_menus.dart)
//   page 2   the menu icons: what apps keep at the right of the Mac's menu bar
//            (RustDesk, ChatGPT...)
//
// Pages as in the iPhone's Control Center (the owner, 2026-12-25), over the blurred
// desktop: swipe up for the next one, down for the one before, or tap the signs
// at the right. A swipe up on the last one closes it all, and so does a tap
// beside it. More pages can be added in _PulledState.build.
//
// In full screen in the middle, and the rail's buttons go away; beside the rail
// in side rail mode.
//
//   an icon with a menu     its menu opens as our own list (duo_menus.dart)
//   any other icon          clicked on the Mac, whatever it opens shows there
//
// DuoDisplay sends the icons with their menus when we ask (feature "extras").
// With the menu bar hidden that brings it down on the Mac for a second, behind
// our bar, so we only ask when the bar is opened.
//
// iOS uses the same edge for Siri and Notification Center. As with the dock,
// DuoViewController (AppDelegate.swift) asks for the first swipe; the next one
// is iOS's.

import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/duo/duo_actions.dart';
import 'package:flutter_hbb/duo/duo_dock.dart';
import 'package:flutter_hbb/duo/duo_freeze.dart';
import 'package:flutter_hbb/duo/duo_keybar.dart';
import 'package:flutter_hbb/duo/duo_keyboard.dart';
import 'package:flutter_hbb/duo/duo_keypad.dart';
import 'package:flutter_hbb/duo/duo_gesture_engine.dart';
import 'package:flutter_hbb/duo/duo_library.dart';
import 'package:flutter_hbb/duo/duo_menus.dart';
import 'package:flutter_hbb/duo/duo_rail.dart';
import 'package:flutter_hbb/duo/duo_rail_hide.dart';
import 'package:flutter_hbb/duo/duo_status.dart';
import 'package:flutter_hbb/models/model.dart';

/// Clear of the little arrow iOS draws at the top after the first swipe.
const double kDuoIconBarMargin = 36;
const double kDuoSearchHeight = 46;
const double _kRow = 48;
const double _kGap = 20;
const double _kSide = 8;
const double _kSigns = 34; // the column that shows the pages
const double _kSignsGap = 6;
const double kDuoPullWidth = 330; // in full screen it clears the camera
const double _kTravel = 90;

/// How the menu icons lie in a group [width] wide.
class DuoIconGrid {
  final int columns, rows; // that show; more of them scroll
  const DuoIconGrid._(this.columns, this.rows);

  factory DuoIconGrid(double width, int icons, {int most = 5}) {
    final columns = max(1, ((width - _kSide * 2) / _kCell).floor());
    final rows = max(1, (icons / columns).ceil());
    return DuoIconGrid._(columns, min(rows, most));
  }
  double get height => rows * _kRow + 12;
  double cell(double width) => (width - _kSide * 2) / columns;
}

/// How much bigger than on the Mac.
const double _kIconScale = 1.25;
const double _kCell = 58; // wide enough for the widest so far

class DuoMenuBarIcon {
  final String app, name;
  final int n; // an app can have more than one
  final Uint8List? png;
  final double width, height; // on the Mac
  final List<Map<String, dynamic>> menu; // empty: opens something of its own
  const DuoMenuBarIcon(this.app, this.n, this.name,
      {this.png, this.width = 24, this.height = 24, this.menu = const []});

  factory DuoMenuBarIcon.of(Map<String, dynamic> m) =>
      DuoMenuBarIcon(m['app'] as String, m['n'] as int, m['name'] as String,
          png: base64Decode(m['png'] as String),
          width: (m['w'] as num).toDouble(),
          height: (m['h'] as num).toDouble(),
          menu: duoMenuItems(m['menu']));

  String get id => '$app $n';
}

List<Map<String, dynamic>> duoMenuItems(dynamic list) =>
    (list as List? ?? const []).cast<Map<String, dynamic>>();

/// What is at [path] in a menu that came with everything below it ("items").
List<DuoMenuItem>? duoMenuAt(List<Map<String, dynamic>> menu, List<int> path) {
  var at = menu;
  for (final i in path) {
    final it = at.where((m) => m['i'] == i).firstOrNull;
    if (it == null) return null;
    at = duoMenuItems(it['items']);
  }
  return [for (final m in at) DuoMenuItem.of(m)];
}

/// Whether letting go leaves the bar open: [down] points from the edge, moving
/// down at [speed].
bool duoIconBarStays(double down, double speed) =>
    speed >= -250 && (down > _kTravel * 0.4 || speed > 200);

class DuoIconBar extends ChangeNotifier implements DuoEdgePull {
  static final DuoIconBar instance = DuoIconBar._();
  DuoIconBar._();

  static const _edge = MethodChannel('duo/edge');

  /// Set by the UI preview: made-up icons instead of a Mac's.
  List<DuoMenuBarIcon>? sample;

  List<DuoMenuBarIcon>? _icons;

  /// Null = not known yet.
  List<DuoMenuBarIcon>? get icons => sample ?? _icons;
  bool _failed = false;
  bool get failed => _failed;
  Timer? _waiting;

  bool get usable =>
      duoRailEnabled &&
      (sample != null || DuoLibrary.instance.features.contains('extras'));

  /// 0 = out of sight, 1 = down.
  late final AnimationController position = AnimationController(
      vsync: const DuoVsync(), duration: const Duration(milliseconds: 260))
    ..addListener(() => duoGlassCovered.value = position.value > 0);
  bool _open = false;
  bool get isOpen => _open;

  void show() {
    if (!_open) {
      HapticFeedback.selectionClick();
      _ask();
    }
    _open = true;
    position.animateTo(1, curve: Curves.easeOutCubic);
    notifyListeners();
  }

  void hide() {
    if (!_open && position.value == 0) return;
    _open = false;
    position.animateTo(0, curve: Curves.easeOutCubic);
    notifyListeners();
  }

  // ------------------------------------------------------------- the finger

  DuoEdgeSwipe? _finger;

  @override
  bool down(PointerDownEvent e) {
    if (_finger != null ||
        !usable ||
        _open ||
        _sessions == 0 ||
        e.kind != PointerDeviceKind.touch ||
        duoLibraryOpen.value ||
        DuoPhoneDock.instance.isOpen ||
        !DuoEdgeSwipe.inTopZone(e.position)) {
      return false;
    }
    _finger = DuoEdgeSwipe(e, DuoTuning.hold.time, fromTop: true);
    return true;
  }

  @override
  bool has(int pointer) => _finger?.pointer == pointer;

  @override
  DuoPull move(PointerEvent e) {
    final f = _finger;
    if (f == null || f.pointer != e.pointer) return DuoPull.leave;
    f.move(e);
    if (f.state == DuoPull.leave) {
      _finger = null;
    } else if (f.state == DuoPull.pull) {
      position.value = f.along / _kTravel;
    }
    return f.state;
  }

  @override
  void lift(PointerEvent e, BuildContext context, FFI ffi) {
    final f = _finger;
    if (f == null || f.pointer != e.pointer) return;
    _finger = null;
    if (f.state != DuoPull.pull) return;
    // Cancelled: iOS took the swipe after all.
    if (e is! PointerCancelEvent && duoIconBarStays(f.along, f.speed)) {
      show();
    } else {
      _open = true; // so that hide() has something to do
      hide();
    }
  }

  // ------------------------------------------------------------- the session

  int _sessions = 0;

  void sessionStarted() {
    _sessions++;
    duoStatusTaps(false);
    connected();
  }

  void sessionEnded() {
    _sessions--;
    if (_sessions == 0) duoStatusTaps(true);
    _finger = null;
    _open = false;
    position.value = 0;
    connected();
  }

  bool? _told;

  /// The helper said what it can do. The top edge is only ours while there is a
  /// bar to pull down.
  void connected() {
    final want = _sessions > 0 && usable;
    if (want == _told) return;
    _told = want;
    _edge.invokeMethod('top', want).catchError((_) {});
  }

  void reset() {
    _waiting?.cancel();
    _icons = null;
    _failed = false;
    _opening = null;
    _searching = null;
    hide();
    connected();
    notifyListeners();
  }

  // -------------------------------------------------------------- the helper

  void _send(Map<String, dynamic> m) => DuoLibrary.instance.send?.call(m);

  /// The icons from last time stay until the answer is there.
  void _ask() {
    if (sample != null) return;
    _failed = false;
    DuoFreeze.instance.hold(gFFI);
    _send({'cmd': 'extras'});
    _waiting?.cancel();
    _waiting = Timer(const Duration(seconds: 8), () {
      _failed = true;
      notifyListeners();
    });
  }

  VoidCallback? _searching;

  /// Spotlight, with the keyboard ready. If DuoDisplay is still busy up there
  /// it waits: giving the focus back would close Spotlight again.
  void search(FFI ffi) {
    HapticFeedback.selectionClick();
    hide();
    DuoSpotlightView.instance.expect();
    duoOpenKeyboard();
    if (_waiting?.isActive ?? false) {
      final then = _searching = () => duoSpotlight(ffi);
      Timer(const Duration(seconds: 3), () {
        if (_searching != then) return;
        _searching = null;
        then();
      });
    } else {
      duoSpotlight(ffi);
    }
  }

  void press(DuoMenuBarIcon icon, List<int> path, String title) {
    if (sample != null) return;
    DuoFreeze.instance.hold(gFFI, most: const Duration(seconds: 2));
    _send({
      'cmd': 'extra',
      'app': icon.app,
      'n': icon.n,
      'path': path,
      'title': title
    });
  }

  void Function(List<Map<String, dynamic>> menu)? _opening;

  /// Clicks an icon that came without a menu. Some apps only make one then:
  /// [menu] gets it, or an empty list.
  void open(DuoMenuBarIcon icon,
      void Function(List<Map<String, dynamic>> menu) menu) {
    if (sample != null) return;
    _opening = menu;
    DuoFreeze.instance.hold(gFFI);
    _send({'cmd': 'extra', 'app': icon.app, 'n': icon.n});
  }

  bool handle(Map<String, dynamic> m) {
    switch (m['type']) {
      case 'extras':
        _waiting?.cancel();
        final search = _searching;
        _searching = null;
        if (search != null) Timer(const Duration(milliseconds: 350), search);
        DuoFreeze.instance.release();
        if (m['ok'] == true) {
          _icons = [
            for (final i in m['items'] as List)
              DuoMenuBarIcon.of(i as Map<String, dynamic>)
          ];
          _failed = false;
        } else {
          _failed = true;
        }
        notifyListeners();
        return true;
      case 'extra':
        DuoFreeze.instance.release();
        final menu = duoMenuItems(m['menu']);
        final then = _opening;
        _opening = null;
        if (m['ok'] != true) {
          showToast("That icon can't be opened right now");
        }
        then?.call(menu);
        return true;
    }
    return false;
  }
}

// ---------------------------------------------------------------- on the screen

/// All of it and what closes it, over the whole session (see DuoDockHost).
class DuoIconBarLayer extends StatelessWidget {
  const DuoIconBarLayer({super.key});

  @override
  Widget build(BuildContext context) {
    final bar = DuoIconBar.instance;
    return AnimatedBuilder(
      animation: Listenable.merge([bar, bar.position]),
      builder: (context, _) => bar.position.value == 0 && !bar.isOpen
          ? const SizedBox.shrink()
          : const DuoGlassOnTop(child: _Pulled()),
    );
  }
}

/// How wide what is pulled down gets in this much [room], and what stays free
/// right of where it is centered. The two [signs] are beside it, never over it:
/// next to the side rail there was no room for them (the owner, 2026-12-27).
(double, double) duoPullPlace(double room,
    {required bool signs, required double edge}) {
  const beside = _kSignsGap + _kSigns;
  final width = min(kDuoPullWidth, room);
  if (!signs || (room - width) / 2 >= beside) return (width, edge);
  return (min(kDuoPullWidth, room - beside), edge + beside);
}

class _Pulled extends StatefulWidget {
  const _Pulled();

  @override
  State<_Pulled> createState() => _PulledState();
}

class _PulledState extends State<_Pulled> with SingleTickerProviderStateMixin {
  final Map<String, GlobalKey> _keys = {};
  // Read as the finger starts to pull: there by the time it lets go.
  late final Future<DuoMenuPage?>? _menus =
      DuoMenus.instance.available ? DuoMenus.instance.read(const []) : null;
  double _dragged = 0;
  String? _pressed;

  /// Which page shows; in between while one makes way for the next.
  late final _page = AnimationController.unbounded(vsync: this, value: 0);
  int _on = 0, _pages = 1;

  DuoIconBar get bar => DuoIconBar.instance;

  void _changed() => setState(() {});

  @override
  void initState() {
    super.initState();
    bar.addListener(_changed);
  }

  @override
  void dispose() {
    bar.removeListener(_changed);
    _page.dispose();
    super.dispose();
  }

  void _turnTo(int page) {
    if (page != _on) HapticFeedback.selectionClick();
    setState(() => _on = page);
    _page.animateTo(page.toDouble(),
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOutCubic);
  }

  /// The pages go along with the finger; past the last one all of it does.
  void _drag(DragUpdateDetails d) {
    if (!bar.isOpen) return;
    _dragged += d.delta.dy;
    final last = _on == _pages - 1;
    if (_dragged < 0 && last) {
      _page.value = _on.toDouble();
      bar.position.value = 1 + _dragged / _kTravel;
    } else {
      bar.position.value = 1;
      final by = -_dragged / 220;
      _page.value = _on + (by < 0 && _on == 0 ? 0 : by.clamp(-1.0, 1.0));
    }
  }

  void _dragEnd(double v) {
    final d = _dragged;
    _dragged = 0;
    if (!bar.isOpen) return;
    final up = d < -40 || d < -8 && v < -200;
    final down = d > 40 || d > 8 && v > 200;
    if (up && _on == _pages - 1) {
      bar.hide();
      return;
    }
    if (bar.position.value != 1) bar.show();
    _turnTo(up
        ? _on + 1
        : down
            ? max(0, _on - 1)
            : _on);
  }

  void _tap(DuoMenuBarIcon icon) {
    if (icon.menu.isNotEmpty) {
      _list(icon, icon.menu);
      return;
    }
    HapticFeedback.selectionClick();
    // The icons stay until we know: a menu needs a place to open from.
    bar.open(icon, (menu) {
      if (mounted && menu.isNotEmpty) {
        _list(icon, menu);
      } else {
        bar.hide();
      }
    });
  }

  Future<void> _list(
      DuoMenuBarIcon icon, List<Map<String, dynamic>> menu) async {
    final key = _keys[icon.id];
    if (key == null) return;
    await showDuoMenus(context, key,
        source: DuoMenuSource(
          read: (path) async {
            final items = duoMenuAt(menu, path);
            return items == null ? null : DuoMenuPage(0, icon.name, items);
          },
          press: (path, title) => bar.press(icon, path, title),
        ));
    bar.hide();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final mq = MediaQuery.of(context);
        final icons = bar.icons;
        final none = icons == null ? bar.failed : icons.isEmpty;
        final band = duoRailBandWidth(mq);
        final left = 10.0 + (band > 0 ? mq.padding.left : 0.0);
        final menus = _menus;
        final (width, right) = duoPullPlace(box.maxWidth - left - 10 - band,
            signs: menus != null && !none, edge: 10 + band);
        final double bottom = 24.0 +
            max(duoLaptopCut(mq.size), duoKeypadHeight(context)) +
            (duoKeyboardUp(context) ? kDuoKeyBarSpace : 0.0);
        final room = box.maxHeight -
            kDuoIconBarMargin -
            bottom -
            kDuoSearchHeight -
            _kGap;
        final pages = <(IconData, String, Widget)>[
          if (menus != null)
            (
              Icons.menu,
              'File Menu',
              DuoMenuPanel(first: menus, close: bar.hide)
            ),
          if (!none || menus == null)
            (
              Icons.apps,
              'Menu icons',
              none
                  ? const SizedBox(height: 80)
                  : _icons(
                      icons,
                      DuoIconGrid(width, icons?.length ?? 0,
                          most: max(1, ((room - 12) / _kRow).floor())),
                      width)
            ),
        ];
        _pages = pages.length;
        if (_on >= _pages) {
          _on = _pages - 1;
          _page.value = _on.toDouble();
        }
        final signs = _pages < 2
            ? null
            : left + (box.maxWidth - left - right + width) / 2 + _kSignsGap;
        return IgnorePointer(
            ignoring: !bar.isOpen,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              dragStartBehavior: DragStartBehavior.down,
              onTap: bar.hide,
              onHorizontalDragStart: (_) => bar.hide(),
              onVerticalDragStart: (_) {
                _page.stop();
                _dragged = 0;
              },
              onVerticalDragUpdate: _drag,
              onVerticalDragEnd: (d) => _dragEnd(d.velocity.pixelsPerSecond.dy),
              child: AnimatedBuilder(
                animation: Listenable.merge([bar.position, _page]),
                builder: (_, __) {
                  final p = bar.position.value.clamp(0.0, 1.0);
                  Widget comes(Widget child) => Opacity(
                        opacity: p,
                        child: Transform.translate(
                            offset: Offset(0, -40 * (1 - p)), child: child),
                      );
                  return Stack(children: [
                    // What is behind it is out of the way (the owner).
                    Positioned.fill(
                      child: Semantics(
                        label: 'Close menus',
                        button: true,
                        onTap: bar.hide,
                        child: BackdropFilter(
                          filter: ui.ImageFilter.blur(
                              sigmaX: 24 * p + 0.01, sigmaY: 24 * p + 0.01),
                          child: ColoredBox(
                              color: Color.fromRGBO(12, 14, 20, 0.38 * p),
                              child: const SizedBox.expand()),
                        ),
                      ),
                    ),
                    Positioned(
                      left: left,
                      right: right,
                      top: kDuoIconBarMargin,
                      height: kDuoSearchHeight,
                      child: comes(Center(
                          child: SizedBox(
                              width: width,
                              child: Row(children: [
                                Expanded(child: _search()),
                                const SizedBox(width: 10),
                                _settings(),
                              ])))),
                    ),
                    for (final (i, (_, _, child)) in pages.indexed)
                      if ((i - _page.value).abs() < 0.98 || i == _on)
                        Positioned(
                          key: ValueKey('page $i'),
                          left: left,
                          right: right,
                          top: kDuoIconBarMargin + kDuoSearchHeight + _kGap,
                          bottom: bottom,
                          child: comes(IgnorePointer(
                            ignoring: i != _on,
                            child: Opacity(
                              opacity: (1 - (i - _page.value).abs() * 1.4)
                                  .clamp(0.0, 1.0),
                              child: Transform.translate(
                                offset: Offset(0, (i - _page.value) * 220),
                                child: Align(
                                  alignment: Alignment.topCenter,
                                  child: SizedBox(width: width, child: child),
                                ),
                              ),
                            ),
                          )),
                        ),
                    if (signs != null)
                      Positioned(
                        left: signs,
                        width: _kSigns,
                        top: kDuoIconBarMargin + kDuoSearchHeight + _kGap,
                        child: comes(Column(children: [
                          for (final (i, (icon, name, _)) in pages.indexed)
                            Semantics(
                              label: name,
                              button: true,
                              selected: i == _on,
                              child: GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: () => _turnTo(i),
                                child: SizedBox(
                                  width: _kSigns,
                                  height: 40,
                                  child: Icon(icon,
                                      size: 19,
                                      color: i == _page.value.round()
                                          ? Colors.white
                                          : Colors.white38),
                                ),
                              ),
                            ),
                        ])),
                      ),
                  ]);
                },
              ),
            ));
      });

  /// As on the iPhone, a pull down is the way to search.
  Widget _search() => DuoRailSurface(
        glass: false,
        radius: kDuoSearchHeight / 2,
        // On top of the glass: that would keep the touches for itself.
        child: Semantics(
          button: true,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => bar.search(gFFI),
            // The glass lays it out as high as it wants to be.
            child: const SizedBox(
              height: kDuoSearchHeight,
              child: Row(children: [
                SizedBox(width: 16),
                Icon(Icons.search, size: 22, color: Colors.white70),
                SizedBox(width: 8),
                Text('Search',
                    style: TextStyle(color: Colors.white70, fontSize: 17)),
              ]),
            ),
          ),
        ),
      );

  Widget _settings() => DuoRailSurface(
        glass: false,
        radius: kDuoSearchHeight / 2,
        child: Semantics(
          label: 'DuoDesk Settings',
          button: true,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {
              HapticFeedback.selectionClick();
              bar.hide();
              DuoMenus.instance.settings?.call();
            },
            child: const SizedBox.square(
              dimension: kDuoSearchHeight,
              child: Icon(Icons.settings_outlined,
                  color: Colors.white70, size: 22),
            ),
          ),
        ),
      );

  // Dark, like the lists that open from it: the icons are white, some with
  // colours of their own.
  Widget _icons(List<DuoMenuBarIcon>? icons, DuoIconGrid grid, double width) =>
      DuoRailSurface(
        // The native glass keeps the corners it was made with.
        key: ValueKey(grid.rows),
        glass: false,
        radius: 26,
        capsule: false,
        child: SizedBox(
          width: width,
          height: grid.height,
          child: icons == null
              ? const Center(
                  child: SizedBox.square(
                      dimension: 20,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: Colors.white54)))
              : ClipRRect(
                  borderRadius: BorderRadius.circular(26),
                  child: SingleChildScrollView(
                    // Scrolls only if they don't fit; else a push up closes all.
                    physics: const ScrollPhysics(),
                    padding: const EdgeInsets.symmetric(
                        horizontal: _kSide, vertical: 6),
                    child: Wrap(children: [
                      for (final i in icons)
                        SizedBox(width: grid.cell(width), child: _icon(i))
                    ]),
                  ),
                ),
        ),
      );

  Widget _icon(DuoMenuBarIcon i) => Semantics(
        label: i.name,
        button: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (_) => setState(() => _pressed = i.id),
          onTapCancel: () => setState(() => _pressed = null),
          onTap: () {
            setState(() => _pressed = null);
            _tap(i);
          },
          child: SizedBox(
            key: _keys.putIfAbsent(i.id, GlobalKey.new),
            width: _kCell,
            height: _kRow,
            child: Center(
              child: AnimatedScale(
                scale: _pressed == i.id ? 1.16 : 1,
                duration: const Duration(milliseconds: 110),
                child: i.png == null
                    ? Text(i.name.characters.first,
                        style: const TextStyle(
                            color: Colors.white,
                            fontSize: 20,
                            fontWeight: FontWeight.w600))
                    : Image.memory(i.png!,
                        width: min(_kCell, i.width * _kIconScale),
                        height: i.height * _kIconScale,
                        fit: BoxFit.contain,
                        filterQuality: FilterQuality.medium,
                        gaplessPlayback: true),
              ),
            ),
          ),
        ),
      );
}
