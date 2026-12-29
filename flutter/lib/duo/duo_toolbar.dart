// DuoDesk: the toolbar of a Mac's window, big enough for a finger. On the phone
// the Mac's own is about 20 points high (the owner: "almost impossible to use in
// touch mode").
//
// Exactly two things bring it up (the owner, 2026-12-27): the window button in the
// side rail, and a tap on the window's own traffic lights. It comes together with
// our lights (duo_lights.dart), which are under it. A tap on the Mac's own toolbar
// is always just a tap on the Mac.
//
// The toolbar grows where it is, over the picture's whole width, live and about
// twice as big (the owner: "so it looks just like the actual toolbar enlarges"). Slide
// it sideways; a tap is a click at that spot. It is a part of the video, so it
// needs nothing from the app and looks exactly as on the Mac.
//
// It stays (the owner, 2026-12-25) until the window button is tapped again, a finger
// swipes up on it or right below it, or Enter ends the typing in a field of one
// line, as in Safari's address bar. Until it is used, a tap beside it and the
// lights closes both; after that everything beside them is for the computer. The
// window's own lights are painted over in it (the owner, 2026-12-25).
//
// Tried and dropped, all the owner's calls: the buttons cut out one by one (build
// 107), a tap on the toolbar to open it ("too clunky"), a button of its own in the
// side rail (until build 120).
//
// DuoDisplay (feature "toolbar") says where the toolbar is, and what is in it if
// the app tells. With that, a menu comes up as our own list (duo_context.dart),
// and a tap just beside a button still hits it.
//
// Not for a window with only a few buttons (System Settings, Messages): the big one
// is mostly empty there and not needed. the owner wanted a general rule and no list of
// apps: fewer than 5, which can be changed in the settings.
//
// Off in the settings: only the lights come up, and nothing of this runs, on the Mac either.

import 'dart:async';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/duo/duo_apps.dart';
import 'package:flutter_hbb/duo/duo_context.dart';
import 'package:flutter_hbb/duo/duo_dock.dart' show DuoEdgePull, DuoPull;
import 'package:flutter_hbb/duo/duo_frame.dart';
import 'package:flutter_hbb/duo/duo_freeze.dart';
import 'package:flutter_hbb/duo/duo_gestures.dart' show DuoStepper;
import 'package:flutter_hbb/duo/duo_landing.dart';
import 'package:flutter_hbb/duo/duo_library.dart';
import 'package:flutter_hbb/duo/duo_status.dart';
import 'package:flutter_hbb/duo/duo_screen_fit.dart';
import 'package:flutter_hbb/duo/duo_swap.dart';
import 'package:flutter_hbb/duo/duo_windows.dart';
import 'package:flutter_hbb/models/input_model.dart';
import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_hbb/models/platform_model.dart';

/// Round ends as on the bar with the lights (the owner); a high one's corners stop here.
const double kDuoToolbarCorner = 40;

const kDuoOptionToolbar = 'duo-touch-toolbar'; // 'N' = off
const kDuoOptionToolbarLeast = 'duo-toolbar-least'; // buttons, 0: always

enum DuoToolKind { button, menu, toggle, field }

class DuoTool {
  final int index;
  final String title;
  final DuoToolKind kind;
  final bool enabled, picked;

  /// It can't be pressed through the helper: click where it is.
  final bool click;
  final Rect at; // in parts of the computer's screen
  const DuoTool(this.index, this.title, this.at,
      {this.kind = DuoToolKind.button,
      this.enabled = true,
      this.picked = false,
      this.click = false});

  factory DuoTool.of(Map<String, dynamic> m) =>
      DuoTool(m['i'] as int, m['t'] as String? ?? '', _rect(m['at'])!,
          kind: DuoToolKind.values.asNameMap()[m['k']] ?? DuoToolKind.button,
          enabled: m['on'] == true,
          picked: m['sel'] == true,
          click: m['click'] == true);
}

Rect? _rect(dynamic v) {
  if (v == null) return null;
  final n = [for (final d in v as List) (d as num).toDouble()];
  return Rect.fromLTWH(n[0], n[1], n[2], n[3]);
}

/// The one of [tools] that a finger at [part] (in parts of the computer's screen)
/// means: the one under it, else the nearest within [near] pixels of [screen].
DuoTool? duoToolAt(List<DuoTool> tools, Offset part, Size screen, double near) {
  DuoTool? best;
  var least = near;
  for (final t in tools) {
    if (t.at.contains(part)) return t;
    final dx = max(0.0, max(t.at.left - part.dx, part.dx - t.at.right)),
        dy = max(0.0, max(t.at.top - part.dy, part.dy - t.at.bottom));
    final d = Offset(dx * screen.width, dy * screen.height).distance;
    if (d <= least) {
      least = d;
      best = t;
    }
  }
  return best;
}

/// Over the Mac's own bar at [area], no wider than the [picture] is on the
/// [screen], and hardly wider than its window (the owner). [cut]: this much of its
/// left end is not in the big one.
Rect duoToolbarPlace(Rect area, Rect picture, Size screen, [double cut = 0]) {
  final big = area.size * DuoToolbarZoomed.zoomFor(area.size);
  final left = max(0.0, picture.left), right = min(screen.width, picture.right);
  final most = (area.width - cut) * DuoToolbarZoomed.zoomFor(area.size);
  final width = min(min(most, area.width + 24), right - left);
  final x = max(left, min(area.center.dx - width / 2, right - width));
  // A window low on the screen: it stays on it.
  final y = max(0.0, min(area.top, screen.height - big.height - 12));
  return Rect.fromLTWH(x, y, width, big.height);
}

/// How much of a toolbar at [area] is left empty by its window's own [lights],
/// once those are not shown, from the left. [row]: there is nothing else below
/// them, so it can be left out. All in the same measure.
/// [first]: where the first thing after them begins, if that is known.
({double wide, bool row}) duoToolbarGap(Rect area, Rect lights,
        [double? first]) =>
    (
      wide: (max(lights.right, first ?? 0) - area.left)
          .clamp(0.0, area.width / 2)
          .toDouble(),
      // Safari's tabs go on below them.
      row: area.bottom - lights.center.dy < (lights.center.dy - area.top) * 1.5,
    );

/// How much further than its ends the big one can be slid, left and right, so
/// that a button there comes out from under one of the [cameras].
(double, double) duoToolbarRoom(Rect place, List<Rect> cameras) {
  var left = 0.0, right = 0.0;
  for (final c in cameras) {
    if (!c.overlaps(place)) continue;
    if (c.center.dx < place.center.dx) {
      left = max(left, c.right + 8 - place.left);
    } else {
      right = max(right, place.right - c.left + 8);
    }
  }
  return (min(left, 120), min(right, 120));
}

class DuoToolbar extends ChangeNotifier implements DuoEdgePull {
  static final DuoToolbar instance = DuoToolbar._();
  DuoToolbar._();

  /// Set by the UI preview: made-up buttons, and what was done with them.
  void Function(String what)? sample;

  bool? _on;
  bool get on => _on ??= bind.mainGetLocalOption(key: kDuoOptionToolbar) != 'N';

  bool get available =>
      sample != null || DuoLibrary.instance.features.contains('toolbar');

  Future<void> setOn(bool v) async {
    _on = v;
    if (!v) _forget();
    _watch();
    await bind.mainSetLocalOption(key: kDuoOptionToolbar, value: v ? '' : 'N');
  }

  /// With fewer buttons than this it stays away.
  static const usualLeast = 5, mostLeast = 20;
  int? _least;
  int get least => _least ??=
      int.tryParse(bind.mainGetLocalOption(key: kDuoOptionToolbarLeast)) ??
          usualLeast;

  Future<void> setLeast(int v) async {
    _least = v.clamp(0, mostLeast);
    notifyListeners();
    await bind.mainSetLocalOption(
        key: kDuoOptionToolbarLeast,
        value: _least == usualLeast ? '' : '$_least');
  }

  /// For tests.
  @visibleForTesting
  set onForTest(bool v) => _on = v;

  void _send(Map<String, dynamic> m) =>
      DuoLibrary.instance.send?.call({'cmd': 'toolbar', ...m});

  void _watch() {
    if (sample == null && available) _send({'watch': on});
  }

  /// The helper said what it can do. Not from the UI preview: that talks to the
  /// Mac it runs on.
  void connected() {
    if (available && on && !DuoAppsLink.instance.isPreview) _watch();
  }

  // ------------------------------------------------------------ where it is

  Rect? area; // in parts of the computer's screen
  bool _readable = false;
  Object? _window; // whose it is

  /// Where the first thing in it begins. Null: the app or an older helper doesn't
  /// say. Finder's is empty over the whole sidebar (the owner, build 126).
  double? _first;

  /// How many buttons are in it. Null: the app or an older helper doesn't say.
  int? count;
  bool get tooFew => count != null && count! < least;

  // ------------------------------------------------------------ our bar

  /// What is in it, if the app tells: may come later or never.
  List<DuoTool> tools = const [];

  bool get active => _entry != null;
  OverlayEntry? _entry;
  int _id = 0;
  Offset? _pressed; // the menu button that was pressed, on the phone
  FFI? _ffi;
  FFI? get ffi => _ffi;
  BuildContext? _context;

  /// Without the lights: only for the tests and the UI preview.
  void openAlone(BuildContext context, FFI ffi) {
    if (active || placeWithLights(MediaQuery.of(context).size, ffi) == null) {
      return;
    }
    _show(context, ffi, Overlay.of(context, rootOverlay: true));
  }

  // Another app is on its way to the front: this is the last one's.
  bool get _changing =>
      duoResizing.value || sample == null && DuoSwap.instance.active;

  /// Where ours is or goes when the lights come up. Null: it stays away.
  Rect? placeWithLights(Size screen, FFI ffi) {
    if (!active && (!available || !on || _changing || tooFew)) return null;
    final a = area, all = duoPictureRect(ffi);
    return a == null || all == null
        ? null
        : duoToolbarPlace(DuoFrame.on(a, all), all, screen, cut * all.width);
  }

  /// Along with the lights that are in [overlay], over them. [done] makes them
  /// go. They take the taps beside it, until something in it is tapped: [loose].
  void showWithLights(BuildContext context, FFI ffi, OverlayState overlay,
      VoidCallback done, ValueNotifier<bool> loose) {
    final last = _lights;
    _lights = null;
    last?.call(); // those of the other place
    if (!active) _show(context, ffi, overlay);
    _lights = done;
    _loose = loose;
    notifyListeners();
  }

  /// The lights went away.
  void lightsClosed() {
    if (_lights == null) return;
    _lights = null;
    close('lights');
  }

  VoidCallback? _lights;
  ValueNotifier<bool>? _loose;

  /// The window's own lights, in parts of the computer's screen. Ours are there
  /// instead: not to be seen in the big one, nor hit by a finger.
  Rect? get hidden {
    final a = area, l = DuoFrame.instance.ownLights;
    return a == null || l == null || !a.overlaps(l) ? null : l;
  }

  /// The window's own lights are never shown in it, which left a gap at
  /// its left end (the owner). In parts of the computer's screen.
  ({double wide, bool row}) get _gap {
    final a = area, l = DuoFrame.instance.ownLights;
    if (a == null) return (wide: 0, row: true);
    // Not known for a moment while something changes: as it was.
    if (l == null && active) return _lastGap;
    return _lastGap = l == null || !a.overlaps(l)
        ? (wide: 0, row: true)
        : duoToolbarGap(a, l, _first);
  }

  ({double wide, bool row}) _lastGap = (wide: 0, row: true);

  /// Left out at the left end, or else only slid past.
  double get cut => _gap.row ? _gap.wide : 0;
  double get past => _gap.row ? 0 : _gap.wide;

  /// What the big one shows.
  Rect? get part {
    final a = area;
    return a == null
        ? null
        : Rect.fromLTRB(a.left + cut, a.top, a.right, a.bottom);
  }

  /// The lights go below this one.
  OverlayEntry? get entry => _entry;

  void _show(BuildContext context, FFI ffi, OverlayState overlay) {
    _ffi = ffi;
    _context = context;
    tools = const [];
    _entry = OverlayEntry(builder: (_) => const _ToolbarLayer());
    overlay.insert(_entry!);
    duoLibraryOpen.addListener(_covered);
    duoResizing.addListener(_covered);
    if (_readable && sample == null) _send(const {});
    notifyListeners();
  }

  /// Something else fills the screen (settings, the App Library), or the phone
  /// is being folded.
  void _covered() {
    if (duoLibraryOpen.value) close('covered');
    if (duoResizing.value) close('resized');
  }

  /// [why] goes into DuoDisplay's log: "it closes after each tap" (the owner, build
  /// 118) could not be told from what either side had written down.
  void close([String why = '']) {
    if (!active) return;
    if (sample == null) _send({'closed': why});
    duoLibraryOpen.removeListener(_covered);
    duoResizing.removeListener(_covered);
    _again?.cancel();
    _used = null;
    if (_gone != null) {
      _gone!.cancel();
      _gone = null;
      area = null;
    }
    _entry?.remove();
    _entry = null;
    tools = const [];
    final lights = _lights;
    _lights = null;
    lights?.call();
    notifyListeners();
  }

  /// A tap in it was a moment ago. What that opens or changes on the Mac can take
  /// the window's place for a while: it stays longer then.
  DateTime? _used;
  bool get _justUsed =>
      _used != null &&
      DateTime.now().difference(_used!) < const Duration(seconds: 3);

  Timer? _again; // what is in it may have changed
  Timer? _gone; // the helper sees none, which may pass
  Map<String, dynamic>? _later; // what it said last, meanwhile

  void _readAgain(Duration after) {
    _again?.cancel();
    if (!_readable || sample != null) return;
    _again = Timer(after, () {
      if (active) _send(const {});
    });
  }

  /// A tap on ours at [part], in parts of what it shows; [zoom]: how much bigger it
  /// is; [menu]: where on the phone a menu of it goes.
  void choose(Offset part, double zoom, [Offset? menu]) {
    final f = _ffi, c = _context, a = area;
    final all = f == null ? null : duoPictureRect(f);
    if (!active || f == null || a == null || all == null) return;
    final seen = this.part!;
    final spot =
        seen.topLeft + Offset(part.dx * seen.width, part.dy * seen.height);
    final own = hidden;
    if (own != null &&
        DuoFrame.on(own, all).inflate(3).contains(
            all.topLeft + Offset(spot.dx * all.width, spot.dy * all.height)))
      return;
    HapticFeedback.selectionClick();
    // The list can have some that lie outside the toolbar, such as a title's menu.
    final here = [
      for (final t in tools)
        if (a.contains(t.at.center)) t
    ];
    final t = duoToolAt(here, spot, all.size, 10 / zoom);
    final hit = t == null || t.at.contains(spot) ? spot : t.at.center;
    final at = all.topLeft + Offset(hit.dx * all.width, hit.dy * all.height);
    if (_lights != null) _loose?.value = true;
    _used = DateTime.now();
    if (t != null &&
        t.kind == DuoToolKind.menu &&
        t.enabled &&
        !t.click &&
        c != null &&
        c.mounted) {
      // First: it waits for the menu that this opens.
      DuoContext.instance.open(c, f, menu ?? at);
      _pressed = at;
      _send({'id': _id, 'i': t.index, 'title': t.title});
    } else {
      click(at, f);
      _readAgain(const Duration(milliseconds: 600));
    }
  }

  /// A real click at [p] on the phone.
  Future<void> click(Offset p, FFI f) async {
    final s = sample;
    if (s != null) return s('Click at ${p.dx.round()}, ${p.dy.round()}');
    if (!f.inputModel.keyboardPerm || f.inputModel.isViewCamera) return;
    // Off the picture: the click would go to where the pointer was.
    if (!await f.cursorModel.move(p.dx, p.dy)) return;
    DuoLanding.moved();
    await DuoLanding.beforeButton(f);
    await f.inputModel.tap(MouseButtons.left);
  }

  // ------------------------------------------------------------ the helper

  bool handle(Map<String, dynamic> m) {
    switch (m['type']) {
      case 'toolbar-at':
        final was = area, wasFirst = _first;
        area = on ? _rect(m['at']) : null;
        _readable = m['read'] == true;
        count = m['count'] as int?;
        _first = (m['first'] as num?)?.toDouble();
        final n = m['n'];
        if (active) {
          final other = area != null && n != _window;
          if (area == null || other && _justUsed) {
            // A menu or a popover can be in the way for a moment.
            _later = m;
            area = was;
            _first = wasFirst;
            _gone ??= Timer(
                _justUsed
                    ? const Duration(seconds: 4)
                    : const Duration(milliseconds: 1500), () {
              final last = _later;
              close(last?['at'] == null ? 'no toolbar' : 'other window');
              if (last != null) handle(last);
            });
          } else {
            _gone?.cancel();
            _gone = null;
            // Another window. In the same one it can be higher now, for the tabs.
            if (other) {
              close('other window');
            } else if (was != area) {
              _readAgain(const Duration(milliseconds: 200));
            }
          }
        }
        // Not while it only seems to be gone.
        if (_gone == null) _window = n;
        notifyListeners();
        return true;
      case 'toolbar':
        if (active && m['ok'] == true) {
          _id = m['id'] as int;
          tools = [
            for (final t in m['items'] as List)
              DuoTool.of(t as Map<String, dynamic>)
          ];
        }
        return true;
      case 'toolbar-press':
        final at = _pressed, f = _ffi;
        _pressed = null;
        // Not pressed, it changed meanwhile: what a tap on the Mac would do.
        if (m['ok'] != true && at != null && f != null) click(at, f);
        return true;
    }
    return false;
  }

  void _forget() {
    close();
    area = null;
    count = null;
    _first = null;
    _readable = false;
    notifyListeners();
  }

  /// The connection ended.
  void reset() => _forget();

  // ------------------------------------------------------- a swipe below it

  // On the toolbar itself its own widget takes it. Below it the finger is the
  // computer's, unless it goes up (duo_gestures.dart asks here first).
  static const below = 44.0;

  Offset? _from;
  int? _finger;

  /// Where it is on the phone; set by what draws it.
  Rect? shown;

  @override
  bool down(PointerDownEvent e) {
    final r = shown;
    if (!active || r == null) return false;
    final p = e.position;
    if (p.dx < r.left ||
        p.dx > r.right ||
        p.dy < r.bottom ||
        p.dy > r.bottom + below) return false;
    _from = p;
    _finger = e.pointer;
    return true;
  }

  @override
  bool has(int pointer) => _finger == pointer;

  @override
  DuoPull move(PointerEvent e) {
    final from = _from;
    if (from == null) return DuoPull.pull; // it was one, and still is
    final d = e.position - from;
    if (d.distance < 14) return DuoPull.waiting;
    if (d.dy > -14 || d.dx.abs() > -d.dy) return DuoPull.leave;
    _from = null;
    swipedAway();
    return DuoPull.pull;
  }

  @override
  void lift(PointerEvent e, BuildContext context, FFI ffi) {
    _from = null;
    _finger = null;
  }

  void swipedAway() {
    if (!active) return;
    HapticFeedback.selectionClick();
    close('swipe');
  }
}

// ---------------------------------------------------------------- in the settings

/// How many buttons it takes, and how many the window in front has, to go by.
class DuoToolbarLeast extends StatelessWidget {
  const DuoToolbarLeast({super.key});

  @override
  Widget build(BuildContext context) {
    final b = DuoToolbar.instance;
    return ListenableBuilder(
      listenable: b,
      builder: (_, __) {
        final n = b.area == null ? null : b.count;
        return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DuoStepper(
                  title: 'Fewest buttons for the big toolbar',
                  value: b.least == 0 ? 'Any' : '${b.least}',
                  changed: b.least != DuoToolbar.usualLeast,
                  onStep: (s) => b.setLeast(b.least + s)),
              if (n != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 6),
                  child: Text('The window in front has $n.',
                      style:
                          const TextStyle(color: Colors.white60, fontSize: 14)),
                ),
            ]);
      },
    );
  }
}

// ---------------------------------------------------------------- on the screen

class _ToolbarLayer extends StatelessWidget {
  const _ToolbarLayer();

  @override
  Widget build(BuildContext context) {
    final b = DuoToolbar.instance;
    final f = b.ffi;
    if (f == null) return const SizedBox.shrink();
    return Material(
      type: MaterialType.transparency,
      child: ListenableBuilder(
        listenable: Listenable.merge([
          b,
          f.imageModel,
          f.canvasModel,
          DuoContext.instance,
          DuoFrame.instance
        ]),
        builder: (context, _) {
          final all = duoPictureRect(f), area = b.area, part = b.part;
          final here =
              all == null || area == null ? null : DuoFrame.on(area, all);
          final place = here == null
              ? null
              : duoToolbarPlace(
                  here, all!, MediaQuery.of(context).size, b.cut * all.width);
          final room = place == null
              ? (0.0, 0.0)
              : duoToolbarRoom(place, duoCameras(MediaQuery.of(context).size));
          b.shown = place;
          final image = f.imageModel.image;
          return Stack(children: [
            if (here != null && image != null)
              Positioned.fromRect(
                rect: place!,
                child: DuoToolbarZoomed(
                    // Not the Mac's own menu while ours is open.
                    image: DuoContext.instance.still ?? image,
                    area: part!,
                    small: DuoFrame.on(part, all!),
                    past: b.past * all.width,
                    round: DuoWindows.instance.free,
                    left: place.left,
                    room: room,
                    hidden: b.hidden,
                    onSwipeUp: b.swipedAway,
                    onTap: (part, zoom, x) =>
                        b.choose(part, zoom, Offset(x, place.bottom))),
              ),
          ]);
        },
      ),
    );
  }
}

/// The Mac's own toolbar, live, growing to about twice its size. Slide it
/// sideways; a tap is a click at that place. Goes where [duoToolbarPlace] says.
class DuoToolbarZoomed extends StatefulWidget {
  final ui.Image image;
  final Rect area; // in parts of the picture
  final Rect small; // where that is on the phone
  final double left; // of this one, on the phone
  final (double, double) room; // see [duoToolbarRoom]
  final Rect? hidden; // see [DuoToolbar.hidden]
  final double past; // this much of the small one is slid past at first
  final bool round; // over a window that doesn't fill the screen (the owner)
  /// [part]: in parts of the area; [x]: on the screen.
  final void Function(Offset part, double zoom, double x) onTap;
  final VoidCallback? onSwipeUp;
  const DuoToolbarZoomed(
      {super.key,
      required this.image,
      required this.area,
      required this.small,
      required this.left,
      this.room = (0, 0),
      this.hidden,
      this.past = 0,
      this.round = false,
      this.onSwipeUp,
      required this.onTap});

  /// A button of 20 points becomes one of 44, but the bar no higher than 150.
  /// Windows' are higher, with up to three rows: always half as big again.
  static double zoomFor(Size size) => size.height <= 0
      ? 1
      : max(DuoAppsLink.instance.onWindows ? 1.5 : 1.0,
          min(2.2, 150 / size.height));

  @override
  State<DuoToolbarZoomed> createState() => _DuoToolbarZoomedState();
}

class _DuoToolbarZoomedState extends State<DuoToolbarZoomed>
    with SingleTickerProviderStateMixin {
  late final AnimationController _grow = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 200))
    ..addListener(_clear)
    ..forward();
  // The room at the left is out of sight on the small one. The first button must
  // not be under the camera though (the owner), so it slides there as it grows.
  late final _slid = ScrollController(initialScrollOffset: widget.room.$1);
  double _up = 0;

  /// Where the empty end is out of sight.
  static double _start(DuoToolbarZoomed w) =>
      w.past * DuoToolbarZoomed.zoomFor(w.small.size);

  void _clear() {
    final from = widget.room.$1, to = _start(widget);
    if (from != to && _slid.hasClients) {
      _slid.jumpTo(
          from + (to - from) * Curves.easeOutCubic.transform(_grow.value));
    }
  }

  // A second row came or went (Safari's tabs): the buttons stay where they are.
  @override
  void didUpdateWidget(DuoToolbarZoomed old) {
    super.didUpdateWidget(old);
    final by = _start(widget) - _start(old);
    if (by.abs() < 1 || _grow.isAnimating) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_slid.hasClients) return;
      _slid.jumpTo(
          (_slid.offset + by).clamp(0.0, _slid.position.maxScrollExtent));
    });
  }

  @override
  void dispose() {
    _grow.dispose();
    _slid.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Builder(builder: (_) {
        final zoom = DuoToolbarZoomed.zoomFor(widget.small.size);
        final big = widget.small.size * zoom;
        final (before, after) = widget.room;
        // It starts exactly on the small one: this place stays where it is.
        final still = zoom > 1
            ? zoom * (widget.small.left - widget.left) / (zoom - 1)
            : 0.0;
        return AnimatedBuilder(
          animation: _grow,
          builder: (_, child) {
            final t = Curves.easeOutCubic.transform(_grow.value);
            final scale = (1 + (zoom - 1) * t) / zoom;
            final corners = BorderRadius.circular(widget.round
                ? min(kDuoToolbarCorner, big.height * scale / 2) * t
                : 0);
            return Align(
              alignment: Alignment.topCenter,
              child: Container(
                height: big.height * scale,
                decoration:
                    BoxDecoration(borderRadius: corners, boxShadow: const [
                  BoxShadow(
                      color: Color(0x66000000),
                      blurRadius: 18,
                      offset: Offset(0, 6)),
                ]),
                child: ClipRRect(
                  borderRadius: corners,
                  child: OverflowBox(
                    alignment: Alignment.topLeft,
                    minHeight: big.height,
                    maxHeight: big.height,
                    child: Transform.scale(
                        scale: scale,
                        alignment: Alignment.topLeft,
                        origin: Offset(still, 0),
                        // A second tap on the window button is not for this.
                        child: AbsorbPointer(
                            absorbing: _grow.isAnimating, child: child)),
                  ),
                ),
              ),
            );
          },
          child: SingleChildScrollView(
            controller: _slid,
            scrollDirection: Axis.horizontal,
            // Past the ends the small one would show.
            physics: const ClampingScrollPhysics(),
            clipBehavior: Clip.none,
            child: Semantics(
              label: 'Zoomed toolbar',
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapUp: (d) {
                  if (d.globalPosition == Offset.zero) return; // duoStatusTap
                  final x = (d.localPosition.dx - before) / big.width;
                  if (x < 0 || x > 1) return; // beside it, nothing there
                  widget.onTap(Offset(x, d.localPosition.dy / big.height), zoom,
                      d.globalPosition.dx);
                },
                onVerticalDragStart: (_) => _up = 0,
                onVerticalDragUpdate: (d) {
                  final was = _up;
                  _up -= d.delta.dy;
                  if (was < 14 && _up >= 14) widget.onSwipeUp?.call();
                },
                child: CustomPaint(
                    size: Size(before + big.width + after, big.height),
                    painter: _CutPainter(widget.image, widget.area, zoom,
                        before: before,
                        after: after,
                        hidden: widget.hidden,
                        round: widget.round)),
              ),
            ),
          ),
        );
      });
}

/// A part of the computer's picture, [zoom] times as big as on the phone. The
/// room [before] and [after] it looks like more of the toolbar: what is just
/// inside its edge, drawn out. That also goes over the window's edge and round
/// corner, which would be in the middle of it. [round]: also without room, since
/// our own corners are not the window's.
class _CutPainter extends CustomPainter {
  final ui.Image image;
  final Rect part;
  final double zoom, before, after;
  final Rect? hidden;
  final bool round;
  const _CutPainter(this.image, this.part, this.zoom,
      {this.before = 0, this.after = 0, this.hidden, this.round = false});

  static const _inside = 4.0, _corner = 16.0; // on the phone, not zoomed

  @override
  void paint(Canvas canvas, Size size) {
    final from = DuoFrame.on(part,
        Offset.zero & Size(image.width.toDouble(), image.height.toDouble()));
    final to = Rect.fromLTRB(before, 0, size.width - after, size.height);
    final paint = Paint()..filterQuality = FilterQuality.medium;
    canvas.drawImageRect(image, from, to, paint);
    // Pixels of the picture for a point on the phone.
    final px = from.width / to.width * zoom;
    if (hidden case final h?) {
      // What is just left of them, drawn out over them.
      final own = DuoFrame.on(
              h,
              Offset.zero &
                  Size(image.width.toDouble(), image.height.toDouble()))
          .inflate(2 * px);
      final x = max(from.left + px, own.left - px);
      final k = to.width / from.width;
      final top = max(own.top, from.top), bottom = min(own.bottom, from.bottom);
      if (bottom > top) {
        canvas.drawImageRect(
            image,
            Rect.fromLTRB(x - .5, top, x + .5, bottom),
            Rect.fromLTRB(
                to.left + (own.left - from.left) * k,
                (top - from.top) * k,
                to.left + (own.right - from.left) * k,
                (bottom - from.top) * k),
            Paint());
      }
    }
    void more(double room, {required bool left}) {
      if (room <= 0 && !round) return;
      final x = left ? from.left + _inside * px : from.right - _inside * px;
      final r = _corner * zoom, edge = left ? to.left : to.right;
      final inner = left ? edge + r : edge - r;
      final line = left ? edge + 2 * zoom : edge - 2 * zoom;
      final corner = Path.combine(
          PathOperation.difference,
          Path()..addRect(Rect.fromPoints(Offset(edge, 0), Offset(inner, r))),
          Path()
            ..addOval(Rect.fromCircle(center: Offset(inner, r), radius: r)));
      final beside = Rect.fromPoints(
          Offset(left ? 0 : size.width, 0), Offset(line, size.height));
      canvas.save();
      canvas.clipPath(
          Path.combine(PathOperation.union, Path()..addRect(beside), corner));
      canvas.drawImageRect(
          image,
          // Below the round corner.
          Rect.fromLTRB(x - .5, from.top + min(14 * px, from.height * .4),
              x + .5, from.bottom),
          Rect.fromPoints(
              Offset(left ? 0 : size.width, 0), Offset(inner, size.height)),
          Paint());
      canvas.restore();
    }

    more(before, left: true);
    more(after, left: false);
  }

  @override
  bool shouldRepaint(_CutPainter old) =>
      !identical(old.image, image) ||
      old.part != part ||
      old.hidden != hidden ||
      old.round != round ||
      old.before != before ||
      old.after != after;
}
