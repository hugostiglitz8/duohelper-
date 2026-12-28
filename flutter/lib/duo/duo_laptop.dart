// DuoDesk: laptop mode. The desktop on the top half of the open phone, and on
// the bottom half a Mac keyboard with a trackpad under it, or one large
// trackpad, with a row of buttons above.
//
//  - Half folded like a laptop and left there: it comes on by itself, and goes
//    when the phone is opened flat again.
//  - Open flat and upright: switched on and off by hand (settings, or the x
//    in its row of buttons).
//
// The fold's place comes from iOS (DuoStatusProbe in AppDelegate.swift, sent
// over the duo/status channel). The keys go straight to the computer; the
// iPhone's own keyboard isn't used here.

import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/duo/duo_actions.dart';
import 'package:flutter_hbb/duo/duo_apps.dart';
import 'package:flutter_hbb/duo/duo_cards.dart';
import 'package:flutter_hbb/duo/duo_gesture_engine.dart';
import 'package:flutter_hbb/duo/duo_gestures.dart';
import 'package:flutter_hbb/duo/duo_icons.dart';
import 'package:flutter_hbb/duo/duo_keyboard.dart';
import 'package:flutter_hbb/duo/duo_keypad.dart';
import 'package:flutter_hbb/duo/duo_library.dart';
import 'package:flutter_hbb/duo/duo_lights.dart';
import 'package:flutter_hbb/duo/duo_window.dart';
import 'package:flutter_hbb/duo/duo_menus.dart';
import 'package:flutter_hbb/duo/duo_rail.dart';
import 'package:flutter_hbb/duo/duo_screen_fit.dart';
import 'package:flutter_hbb/models/model.dart';

/// Free under the trackpad: room to start the swipe that goes home (twice, see
/// DuoPhoneDock) without touching it.
const double kDuoLaptopLow = 22;

/// Where the desktop ends and the keyboard's half begins, in points.
class DuoLaptopSplit {
  final double top, bottom;
  const DuoLaptopSplit(this.top, this.bottom);

  @override
  bool operator ==(Object o) =>
      o is DuoLaptopSplit && o.top == top && o.bottom == bottom;
  @override
  int get hashCode => Object.hash(top, bottom);
}

/// Laptop mode's split, or null when it is off.
final duoLaptop = ValueNotifier<DuoLaptopSplit?>(null);

/// The fold's band while the phone is half folded: where it lies across an
/// upright screen. Null when flat, closed, or held like a book.
Rect? _fold;
bool _byHand = false; // switched on while flat
bool _dismissed = false; // closed while half folded

/// Works out the split for a screen of [size]. Same height flat and folded, so
/// bending the phone doesn't resize the desktop again.
DuoLaptopSplit? duoLaptopSplit(Size size, Rect? fold, bool on) {
  if (!on || !duoIsOpenSize(size) || size.height <= size.width) return null;
  if (fold != null && fold.width > fold.height) {
    return DuoLaptopSplit(fold.top.floorToDouble(), fold.bottom.ceilToDouble());
  }
  final mid = size.height / 2;
  return DuoLaptopSplit((mid - 20).floorToDouble(), (mid + 20).ceilToDouble());
}

Size? _screen() {
  final views = WidgetsBinding.instance.platformDispatcher.views;
  if (views.isEmpty) return null;
  return views.first.physicalSize / views.first.devicePixelRatio;
}

/// The phone was turned, opened or closed, or something was switched.
void duoLaptopCheck() {
  final size = _screen();
  if (size == null) return;
  if (!duoIsOpenSize(size)) _byHand = false; // closing the phone ends it
  final folded = _fold != null && !_dismissed;
  final split = duoRailEnabled
      ? duoLaptopSplit(size, _fold, folded || (_byHand && !_dismissed))
      : null;
  if (split == duoLaptop.value) return;
  final was = duoLaptop.value != null;
  duoLaptop.value = split;
  if (was != (split != null)) {
    HapticFeedback.mediumImpact();
    if (split != null) {
      duoKeypad.value = null;
      DuoKeyboardHooks.close?.call();
    }
    duoLaptopKeys.reset();
    duoLaptopTyping.switchTo(false);
  }
  duoRefitDesktop();
}

/// From iOS: the fold's frame once the phone has been half folded and still for
/// a moment, null when it is flat or closed.
void duoFoldChanged(Rect? fold) {
  final band = fold != null && fold.width > fold.height ? fold : null;
  if (band == _fold) return;
  _fold = band;
  if (band == null) _dismissed = false;
  duoLaptopCheck();
}

/// Half folded and left there, whatever is switched on.
bool get duoHalfFolded => _fold != null;

bool get duoLaptopOn => duoLaptop.value != null;

/// Are the keys there, or only the large trackpad? the owner: the trackpad first;
/// the keys come and go by the rules of the iPhone keyboard on the closed phone
/// (duo_keyboard.dart). Shown with the button they stay until it is used again.
class DuoLaptopTyping extends ChangeNotifier {
  bool shown = false;
  bool _byHand = false;

  void _set(bool on) {
    if (shown == on) return;
    shown = on;
    notifyListeners();
  }

  /// A keypad in the place of the keys, above the trackpad (the owner, 2026-12-24:
  /// "add our custom keypads to unfolded mode as well").
  DuoKeypad? pad;

  void switchTo(bool on, {DuoKeypad? pad}) {
    _byHand = on;
    // Going away, it stays what it was until it is gone.
    final other = on && pad != this.pad;
    if (other) this.pad = pad;
    if (other && shown) notifyListeners();
    _set(on);
  }

  /// [busy]: a key is held, as for a ⌘-click; it must not go from under it.
  void auto(bool on, {bool busy = false}) {
    if (_byHand || (!on && busy)) return;
    if (on && !shown) pad = null;
    _set(on);
  }
}

final duoLaptopTyping = DuoLaptopTyping();

/// Can it be switched on now? Only on the open phone, upright.
bool get duoLaptopPossible {
  final s = _screen();
  return s != null && duoIsOpenSize(s) && s.height > s.width;
}

void setDuoLaptop(bool on) {
  _byHand = on && _fold == null;
  _dismissed = !on && _fold != null;
  duoLaptopCheck();
}

// ---------------------------------------------------------------- keys

/// ⌘ ⌥ ⌃ ⇧ and fn: hold one while typing, or tap it to have it for the next
/// key only. They count for clicks on the trackpad too.
class DuoLaptopKeys extends ChangeNotifier {
  final Map<String, bool> _held = {}; // name: was it used while held?
  final Set<String> _once = {};
  bool caps = false;

  bool on(String mod) => _held.containsKey(mod) || _once.contains(mod);
  bool get held => _held.isNotEmpty;
  bool get _shortcut => on('cmd') || on('ctrl') || on('alt');

  void _apply(FFI ffi) {
    ffi.inputModel
      ..command = on('cmd')
      ..ctrl = on('ctrl')
      ..alt = on('alt')
      ..shift = on('shift');
    notifyListeners();
  }

  void down(FFI ffi, String mod) {
    HapticFeedback.lightImpact();
    _held[mod] = false;
    _apply(ffi);
  }

  void up(FFI ffi, String mod) {
    final used = _held.remove(mod);
    if (used == null) return;
    if (!used && !_once.remove(mod)) _once.add(mod);
    _apply(ffi);
  }

  void toggleCaps() {
    HapticFeedback.lightImpact();
    caps = !caps;
    notifyListeners();
  }

  void _usedNow(FFI ffi) {
    _held.updateAll((_, __) => true);
    if (_once.isEmpty) return;
    _once.clear();
    _apply(ffi);
  }

  /// A click on the trackpad with ⌘ down is a ⌘-click, and uses it up.
  void clicked(FFI ffi) => _usedNow(ffi);

  void reset() {
    _held.clear();
    _once.clear();
    caps = false;
    notifyListeners();
  }

  void press(FFI ffi, DuoKey k) {
    final (name, plain) = duoKeyToSend(k,
        fn: on('fn'), shift: on('shift'), caps: caps, shortcut: _shortcut);
    final m = ffi.inputModel;
    if (name == 'VK_RETURN' || name == 'VK_ENTER') duoBeforeEnter(ffi);
    if (name == 'VK_ESCAPE') duoBeforeEscape();
    if (plain) {
      // As the iPhone keyboard sends it: the character itself, so the
      // computer's own keyboard layout doesn't matter.
      final s = m.shift;
      m.shift = false;
      duoInputKey(ffi, name);
      m.shift = s;
    } else {
      duoInputKey(ffi, name);
    }
    _usedNow(ffi);
  }
}

final duoLaptopKeys = DuoLaptopKeys();

class DuoKey {
  final double width;
  final String cap; // on the key
  final String? upper; // with shift, small above it
  final String key; // RustDesk's name
  final String? fnKey, fnCap; // with fn
  final String? mod; // cmd, ctrl, alt, shift, fn, caps
  final IconData? icon;
  const DuoKey(this.cap, this.key,
      {this.width = 1,
      this.upper,
      this.fnKey,
      this.fnCap,
      this.mod,
      this.icon});

  bool get types => cap.length == 1 && mod == null && icon == null;
}

/// What to send: (name, true) for a character, (key name, false) otherwise.
(String, bool) duoKeyToSend(DuoKey k,
    {bool fn = false,
    bool shift = false,
    bool caps = false,
    bool shortcut = false}) {
  if (fn && k.fnKey != null) {
    return (k.fnKey!, k.fnKey!.length == 1);
  }
  if (!k.types || shortcut) return (k.key, false);
  final letter = k.upper == null;
  if (letter) return (shift != caps ? k.cap : k.cap.toLowerCase(), true);
  return (shift ? k.upper! : k.cap, true);
}

DuoKey _l(String c) => DuoKey(c, 'VK_$c');

/// Five rows, each 14.5 keys wide.
final List<List<DuoKey>> duoLaptopRows = [
  [
    const DuoKey('esc', 'VK_ESCAPE', fnKey: '`', fnCap: '`'),
    for (final (i, (n, s, key)) in const [
      ('1', '!', 'VK_1'), ('2', '@', 'VK_2'), ('3', '#', 'VK_3'), //
      ('4', r'$', 'VK_4'), ('5', '%', 'VK_5'), ('6', '^', 'VK_6'),
      ('7', '&', 'VK_7'), ('8', '*', 'VK_8'), ('9', '(', 'VK_9'),
      ('0', ')', 'VK_0'), ('-', '_', 'VK_MINUS'), ('=', '+', 'VK_PLUS'),
    ].indexed)
      DuoKey(n, key, upper: s, fnKey: 'VK_F${i + 1}', fnCap: 'F${i + 1}'),
    const DuoKey('delete', 'VK_BACK',
        width: 1.5,
        icon: Icons.backspace_outlined,
        fnKey: 'VK_DELETE',
        fnCap: 'del'),
  ],
  [
    const DuoKey('tab', 'VK_TAB', width: 1.5, icon: Icons.keyboard_tab),
    for (final c in 'QWERTYUIOP'.split('')) _l(c),
    const DuoKey('[', 'VK_LBRACKET', upper: '{'),
    const DuoKey(']', 'VK_RBRACKET', upper: '}'),
    const DuoKey(r'\', 'VK_BACKSLASH', upper: '|'),
  ],
  [
    const DuoKey('caps', 'VK_CAPITAL',
        width: 1.75, mod: 'caps', icon: Icons.keyboard_capslock),
    for (final c in 'ASDFGHJKL'.split('')) _l(c),
    const DuoKey(';', 'VK_SEMICOLON', upper: ':'),
    const DuoKey("'", 'VK_QUOTE', upper: '"'),
    const DuoKey('return', 'VK_RETURN',
        width: 1.75, icon: Icons.keyboard_return),
  ],
  [
    const DuoKey('⇧', 'VK_SHIFT', width: 2.25, mod: 'shift'),
    for (final c in 'ZXCVBNM'.split('')) _l(c),
    const DuoKey(',', 'VK_COMMA', upper: '<'),
    const DuoKey('.', '.', upper: '>'),
    const DuoKey('/', 'VK_SLASH', upper: '?'),
    const DuoKey('up', 'VK_UP',
        icon: Icons.keyboard_arrow_up, fnKey: 'VK_PRIOR', fnCap: 'pg↑'),
    const DuoKey('⇧', 'VK_SHIFT', width: 1.25, mod: 'shift'),
  ],
  [
    const DuoKey('fn', '', mod: 'fn'),
    const DuoKey('⌃', 'VK_CONTROL', mod: 'ctrl'),
    const DuoKey('⌥', 'VK_MENU', mod: 'alt'),
    const DuoKey('⌘', '', width: 1.25, mod: 'cmd'),
    const DuoKey('space', 'VK_SPACE', width: 5),
    const DuoKey('⌘', '', width: 1.25, mod: 'cmd'),
    const DuoKey('left', 'VK_LEFT',
        width: 1.25,
        icon: Icons.keyboard_arrow_left,
        fnKey: 'VK_HOME',
        fnCap: 'home'),
    const DuoKey('down', 'VK_DOWN',
        icon: Icons.keyboard_arrow_down, fnKey: 'VK_NEXT', fnCap: 'pg↓'),
    const DuoKey('right', 'VK_RIGHT',
        width: 1.75,
        icon: Icons.keyboard_arrow_right,
        fnKey: 'VK_END',
        fnCap: 'end'),
  ],
];

// ---------------------------------------------------------------- the bottom half

class DuoLaptopDeck extends StatefulWidget {
  final FFI ffi;
  final VoidCallback showRustDeskToolbar;

  /// UI preview: where the trackpad's gestures go.
  final DuoGestureSink? sink;
  const DuoLaptopDeck(
      {super.key,
      required this.ffi,
      required this.showRustDeskToolbar,
      this.sink});

  @override
  State<DuoLaptopDeck> createState() => _DuoLaptopDeckState();
}

class _DuoLaptopDeckState extends State<DuoLaptopDeck> {
  final _menuKey = GlobalKey();
  final _dockKey = GlobalKey();

  FFI get ffi => widget.ffi;

  void _settings() => showDuoSessionPanel(context, _menuKey, ffi,
      showRustDeskToolbar: widget.showRustDeskToolbar);

  void _switch() {
    HapticFeedback.selectionClick();
    duoLaptopTyping.switchTo(!duoLaptopTyping.shown);
  }

  /// The keys push the trackpad smaller from above.
  Widget _keys() => ListenableBuilder(
        listenable: duoLaptopTyping,
        builder: (_, __) => TweenAnimationBuilder<double>(
          tween: Tween(end: duoLaptopTyping.shown ? 1 : 0),
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          builder: (_, t, child) => t == 0
              ? const SizedBox(width: double.infinity)
              : ClipRect(
                  child: Align(
                      alignment: Alignment.topCenter,
                      heightFactor: t,
                      child: child)),
          child: SizedBox(
              height: duoLaptopTyping.pad == DuoKeypad.arrows ? 158 : 244,
              child: Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: switch (duoLaptopTyping.pad) {
                    null => DuoLaptopKeyboard(ffi: ffi),
                    final k => Center(child: DuoKeypadKeys(ffi: ffi, pad: k)),
                  })),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final low = max(kDuoLaptopLow, MediaQuery.of(context).padding.bottom);
    return Container(
      color: Colors.black,
      padding: EdgeInsets.fromLTRB(8, 4, 8, low),
      child: Column(children: [
        _buttons(),
        const SizedBox(height: 8),
        _keys(),
        Expanded(child: _pad()),
      ]),
    );
  }

  Widget _buttons() => AnimatedBuilder(
        animation: Listenable.merge(
            [DuoLibrary.instance, duoLibraryOpen, duoLaptopTyping]),
        builder: (_, __) {
          Widget b(Widget icon, String label, VoidCallback onTap,
                  {Key? key, VoidCallback? onHold}) =>
              Semantics(
                key: key,
                label: label,
                button: true,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: onTap,
                  onLongPress: onHold,
                  child: Container(
                    width: 58,
                    height: 40,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                        color: kDuoKeyColor,
                        borderRadius: BorderRadius.circular(12)),
                    child: IconTheme(
                        data:
                            const IconThemeData(color: Colors.white, size: 22),
                        child: icon),
                  ),
                ),
              );
          final row = [
            b(
                const DuoSvgIcon(DuoSvg.menu, width: 22),
                'Menus and settings',
                () => DuoMenus.instance.available
                    ? showDuoMenus(context, _menuKey, settings: _settings)
                    : _settings(),
                key: _menuKey,
                onHold: _settings),
            b(const Icon(Icons.apps), 'Apps', () {
              if (!duoOpenCards(context, ffi)) {
                DuoAppsLink.instance.poke();
                duoMissionControl(ffi);
              }
            }, onHold: () => duoShowDesktop(ffi)),
            b(const DuoSvgIcon(DuoSvg.showDock, width: 22), 'Dock',
                () => duoDockButton(context, _dockKey, ffi),
                key: _dockKey),
            b(const Icon(Icons.search), 'Search', () {
              duoOpenKeyboard();
              duoSpotlight(ffi);
            }),
            b(const DuoSvgIcon(DuoSvg.paste, width: 21), 'Paste',
                () => duoPaste(ffi)),
            DuoWindowButton(
              ffi: ffi,
              child: ExcludeSemantics(
                  child: IgnorePointer(
                child: b(const DuoFrontAppIcon(size: 32, plain: 22), '', () {}),
              )),
            ),
            DuoKeyboardButton(
              up: duoLaptopTyping.shown,
              toggle: _switch,
              current: () => !duoLaptopTyping.shown
                  ? DuoKeypad.trackpad
                  : duoLaptopTyping.pad,
              pick: (k) => duoLaptopTyping
                  .switchTo(k != null && k != DuoKeypad.trackpad, pad: k),
              child: ExcludeSemantics(
                  child: IgnorePointer(
                child: b(
                    Icon(duoLaptopTyping.shown
                        ? Icons.touch_app_outlined
                        : Icons.keyboard_outlined),
                    '',
                    () {}),
              )),
            ),
            b(const Icon(Icons.close), 'Close laptop mode',
                () => setDuoLaptop(false)),
          ];
          return Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween, children: row);
        },
      );

  Widget _pad() => ClipRRect(
        borderRadius: BorderRadius.circular(18),
        child: Container(
          width: double.infinity,
          foregroundDecoration: BoxDecoration(
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: Colors.white12)),
          color: const Color(0xFF17181C),
          child: DuoGestureRegion(
            ffi: ffi,
            sink: widget.sink,
            trackpad: true,
            child: const SizedBox.expand(),
          ),
        ),
      );
}

/// The keys here and on the keypads.
const kDuoKeyColor = Color(0xFF2A2C32);

class DuoLaptopKeyboard extends StatelessWidget {
  final FFI ffi;
  const DuoLaptopKeyboard({super.key, required this.ffi});

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: duoLaptopKeys,
        builder: (_, __) => Column(children: [
          for (final (i, row) in duoLaptopRows.indexed) ...[
            if (i > 0) const SizedBox(height: 5),
            Expanded(
              child: Row(children: [
                for (final (j, k) in row.indexed)
                  Expanded(
                    flex: (k.width * 100).round(),
                    child: Padding(
                      padding: EdgeInsets.only(left: j == 0 ? 0 : 5),
                      child: _Key(ffi: ffi, k: k),
                    ),
                  ),
              ]),
            ),
          ]
        ]),
      );
}

class _Key extends StatefulWidget {
  final FFI ffi;
  final DuoKey k;
  const _Key({required this.ffi, required this.k});

  @override
  State<_Key> createState() => _KeyState();
}

class _KeyState extends State<_Key> {
  Timer? _repeat;
  bool _down = false;
  int? _finger;

  DuoKey get k => widget.k;

  @override
  void dispose() {
    _repeat?.cancel();
    // The keyboard was closed with a finger on it.
    final m = k.mod;
    if (_down && m != null && m != 'caps') {
      final ffi = widget.ffi;
      WidgetsBinding.instance
          .addPostFrameCallback((_) => duoLaptopKeys.up(ffi, m));
    }
    super.dispose();
  }

  void _start(PointerDownEvent e) {
    if (_finger != null) return;
    _finger = e.pointer;
    setState(() => _down = true);
    final m = k.mod;
    if (m == 'caps') {
      duoLaptopKeys.toggleCaps();
    } else if (m != null) {
      duoLaptopKeys.down(widget.ffi, m);
    } else {
      HapticFeedback.lightImpact();
      duoLaptopKeys.press(widget.ffi, k);
      _repeat = Timer(const Duration(milliseconds: 420), () {
        _repeat = Timer.periodic(const Duration(milliseconds: 60),
            (_) => duoLaptopKeys.press(widget.ffi, k));
      });
    }
  }

  void _end(PointerEvent e) {
    if (e.pointer != _finger) return;
    _finger = null;
    _repeat?.cancel();
    final m = k.mod;
    if (m != null && m != 'caps') duoLaptopKeys.up(widget.ffi, m);
    if (mounted) setState(() => _down = false);
  }

  @override
  Widget build(BuildContext context) {
    final keys = duoLaptopKeys;
    final mac = duoIsMac(widget.ffi);
    final m = k.mod;
    final on = m == 'caps' ? keys.caps : (m != null && keys.on(m));
    final ink = on ? Colors.black : Colors.white;
    final small = TextStyle(color: ink, fontSize: 13);
    final fn = keys.on('fn') && k.fnCap != null;
    var cap = k.cap;
    if (!mac) cap = const {'⌃': 'ctrl', '⌥': 'alt', '⌘': '⊞'}[cap] ?? cap;
    final Widget face;
    if (fn) {
      face = Text(k.fnCap!, style: small);
    } else if (k.icon != null) {
      face = Icon(k.icon, color: ink, size: 19);
    } else if (cap == 'space') {
      face = const SizedBox.shrink();
    } else if (k.upper != null) {
      face = Column(mainAxisAlignment: MainAxisAlignment.center, children: [
        Text(k.upper!,
            style: const TextStyle(
                color: Colors.white54, fontSize: 11, height: 1.1)),
        Text(cap,
            style: const TextStyle(
                color: Colors.white, fontSize: 16, height: 1.15)),
      ]);
    } else {
      face = Text(cap,
          style: cap.length > 1 ? small : TextStyle(color: ink, fontSize: 18));
    }
    return Semantics(
      label: fn ? k.fnCap : k.cap,
      button: true,
      excludeSemantics: true,
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: _start,
        onPointerUp: _end,
        onPointerCancel: _end,
        child: AnimatedContainer(
          duration: Duration(milliseconds: _down ? 0 : 120),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: on
                ? Colors.white
                : _down
                    ? const Color(0xFF5A5D66)
                    : kDuoKeyColor,
            borderRadius: BorderRadius.circular(9),
          ),
          child: face,
        ),
      ),
    );
  }
}
