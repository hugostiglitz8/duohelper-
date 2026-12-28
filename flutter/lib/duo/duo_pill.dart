// DuoDesk: the modifier pill, a column of keys and mouse buttons on the left
// that stay pressed while the other hand moves the pointer (shift + right
// button to turn a 3D view, space to pan, ...).
//
//  - Touch a button: it goes down at once and up when the finger lifts.
//  - A quick tap on one that "stays" keeps it down until the next tap.
//  - The grip at the bottom: tap or swipe left puts the pill away, dragging it
//    moves the pill up or down, holding it opens the choice of buttons. The
//    small bar at the edge brings it back.
//
// Every button is any combination of keys and one mouse button. There is a set
// for all apps, and apps can have their own, which shows while that app is in
// front. duo_pill_edit.dart is where they are chosen.
//
// Keys go out as an attached keyboard's would (RustDesk's key codes, not
// characters), so programs that watch which keys are down see them. The
// modifiers are also set in RustDesk's own flags, because a mouse press with
// them missing makes the computer let go of the keys.

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/duo/duo_actions.dart';
import 'package:flutter_hbb/duo/duo_apps.dart';
import 'package:flutter_hbb/duo/duo_icon_bar.dart';
import 'package:flutter_hbb/duo/duo_keyboard.dart';
import 'package:flutter_hbb/duo/duo_laptop.dart';
import 'package:flutter_hbb/duo/duo_library.dart';
import 'package:flutter_hbb/duo/duo_pill_edit.dart';
import 'package:flutter_hbb/duo/duo_rail.dart';
import 'package:flutter_hbb/duo/duo_rail_hide.dart';
import 'package:flutter_hbb/models/input_model.dart';
import 'package:flutter_hbb/models/input_modifier_utils.dart';
import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_hbb/models/platform_model.dart';

// ---------------------------------------------------------------- keys

/// USB key codes. 0xE0..0xE7: ⌃ ⇧ ⌥ ⌘, left and then right.
const kDuoCtrl = 0xE0, kDuoShift = 0xE1, kDuoAlt = 0xE2, kDuoCmd = 0xE3;

/// In the order Macs write them.
const kDuoMods = [kDuoCtrl, kDuoAlt, kDuoShift, kDuoCmd];

/// Every other key, as rows of a keyboard: (code, what it says).
const List<List<(int, String)>> kDuoPillKeys = [
  [
    (0x29, 'esc'), (0x3A, 'F1'), (0x3B, 'F2'), (0x3C, 'F3'), (0x3D, 'F4'), //
    (0x3E, 'F5'), (0x3F, 'F6'), (0x40, 'F7'), (0x41, 'F8'), (0x42, 'F9'),
    (0x43, 'F10'), (0x44, 'F11'), (0x45, 'F12'),
  ],
  [
    (0x35, '`'), (0x1E, '1'), (0x1F, '2'), (0x20, '3'), (0x21, '4'), //
    (0x22, '5'), (0x23, '6'), (0x24, '7'), (0x25, '8'), (0x26, '9'),
    (0x27, '0'), (0x2D, '-'), (0x2E, '='), (0x2A, '⌫'),
  ],
  [
    (0x2B, 'tab'), (0x14, 'Q'), (0x1A, 'W'), (0x08, 'E'), (0x15, 'R'), //
    (0x17, 'T'), (0x1C, 'Y'), (0x18, 'U'), (0x0C, 'I'), (0x12, 'O'),
    (0x13, 'P'), (0x2F, '['), (0x30, ']'), (0x31, '\\'),
  ],
  [
    (0x39, 'caps'), (0x04, 'A'), (0x16, 'S'), (0x07, 'D'), (0x09, 'F'), //
    (0x0A, 'G'), (0x0B, 'H'), (0x0D, 'J'), (0x0E, 'K'), (0x0F, 'L'),
    (0x33, ';'), (0x34, '\''), (0x28, '⏎'),
  ],
  [
    (0x1D, 'Z'), (0x1B, 'X'), (0x06, 'C'), (0x19, 'V'), (0x05, 'B'), //
    (0x11, 'N'), (0x10, 'M'), (0x36, ','), (0x37, '.'), (0x38, '/'),
    (0x2C, 'space'),
  ],
  [
    (0x50, '←'), (0x52, '↑'), (0x51, '↓'), (0x4F, '→'), (0x4A, 'home'), //
    (0x4D, 'end'), (0x4B, 'pg up'), (0x4E, 'pg dn'), (0x49, 'ins'),
    (0x4C, '⌦'),
  ],
  [
    (0x59, 'num 1'), (0x5A, 'num 2'), (0x5B, 'num 3'), (0x5C, 'num 4'), //
    (0x5D, 'num 5'), (0x5E, 'num 6'), (0x5F, 'num 7'), (0x60, 'num 8'),
    (0x61, 'num 9'), (0x62, 'num 0'), (0x63, 'num .'), (0x54, 'num /'),
    (0x55, 'num *'), (0x56, 'num -'), (0x57, 'num +'), (0x58, 'num ⏎'),
  ],
  [
    (0x68, 'F13'), (0x69, 'F14'), (0x6A, 'F15'), (0x6B, 'F16'), //
    (0x6C, 'F17'), (0x6D, 'F18'), (0x6E, 'F19'), (0x6F, 'F20'),
  ],
  [
    (0xE4, 'right ⌃'), (0xE6, 'right ⌥'), (0xE5, 'right ⇧'), //
    (0xE7, 'right ⌘'),
  ],
];

final Map<int, String> _names = {
  for (final row in kDuoPillKeys)
    for (final (code, name) in row) code: name
};

String duoKeyName(int code, {bool mac = true}) {
  final m = kDuoMods.contains(code)
      ? (mac
          ? const ['⌃', '⇧', '⌥', '⌘']
          : const ['ctrl', '⇧', 'alt', '⊞'])[code - kDuoCtrl]
      : _names[code] ?? '?';
  return mac
      ? m
      : m.replaceAll('⌃', 'ctrl').replaceAll('⌥', 'alt').replaceAll('⌘', '⊞');
}

String duoModName(int m, {bool mac = true}) => (mac
    ? const ['Control', 'Shift', 'Option', 'Command']
    : const ['Ctrl', 'Shift', 'Alt', 'Windows'])[m - kDuoCtrl];

String duoMouseName(MouseButtons b) => switch (b) {
      MouseButtons.left => 'left button',
      MouseButtons.right => 'right button',
      MouseButtons.wheel => 'middle button',
      MouseButtons.back => 'back button',
      MouseButtons.forward => 'forward button',
    };

/// One button of the pill.
class DuoPillButton {
  final List<int> mods; // in kDuoMods' order
  final List<int> keys;
  final MouseButtons? mouse;
  final bool stays; // a tap keeps it down
  DuoPillButton(
      {Iterable<int> mods = const [],
      Iterable<int> keys = const [],
      this.mouse,
      this.stays = false})
      : mods = [
          for (final m in kDuoMods)
            if (mods.contains(m)) m
        ],
        keys = [...keys];

  bool get isEmpty => mods.isEmpty && keys.isEmpty && mouse == null;

  /// Everything it holds, in the order it goes down.
  List<Object> get parts => [...mods, ...keys, if (mouse != null) mouse!];

  String text({bool mac = true}) {
    final t = [
      for (final m in mods) duoModName(m, mac: mac),
      for (final k in keys) duoKeyName(k, mac: mac),
      if (mouse != null) duoMouseName(mouse!),
    ].join(' + ');
    return t.isEmpty ? 'Nothing yet' : t[0].toUpperCase() + t.substring(1);
  }

  Map<String, dynamic> toJson() => {
        if (mods.isNotEmpty) 'm': mods,
        if (keys.isNotEmpty) 'k': keys,
        if (mouse != null) 'b': mouse!.name,
        if (stays) 's': true,
      };

  static DuoPillButton fromJson(Map j) => DuoPillButton(
      mods: (j['m'] as List? ?? []).cast<int>(),
      keys: (j['k'] as List? ?? []).cast<int>(),
      mouse: MouseButtons.values.where((b) => b.name == j['b']).firstOrNull,
      stays: j['s'] == true);
}

List<DuoPillButton> duoPillDefaults() => [
      DuoPillButton(mouse: MouseButtons.right),
      DuoPillButton(mods: [kDuoShift], mouse: MouseButtons.right),
      for (final m in const [kDuoShift, kDuoCtrl, kDuoAlt, kDuoCmd])
        DuoPillButton(mods: [m], stays: true),
    ];

/// What is down now. Two buttons can share a key (⇧, and ⇧ + right button): it
/// comes up when neither holds it any more.
class DuoPillHold {
  final void Function(Object part, bool down) send;
  DuoPillHold(this.send);

  final Map<Object, int> _n = {};
  bool isDown(Object part) => _n.containsKey(part);
  bool get mouse => _n.keys.any((k) => k is MouseButtons);

  void press(DuoPillButton b) {
    for (final p in b.parts) {
      final n = _n[p] = (_n[p] ?? 0) + 1;
      if (n == 1) send(p, true);
    }
  }

  void release(DuoPillButton b) {
    for (final p in b.parts.reversed) {
      final n = _n[p];
      if (n == null) continue;
      if (n > 1) {
        _n[p] = n - 1;
      } else {
        _n.remove(p);
        send(p, false);
      }
    }
  }
}

// ---------------------------------------------------------------- the pill

enum DuoPillWhen { off, open, always }

class DuoPill extends ChangeNotifier with WidgetsBindingObserver {
  static final DuoPill instance = DuoPill._();
  DuoPill._();

  static const option = 'duo-pill';

  DuoPillWhen when = DuoPillWhen.open;
  double y = 0.5; // 0 top, 1 bottom
  final hide = DuoHide(); // off to the left

  /// How much of the left edge it takes up now, or its tab when it is hidden.
  double edge = 0;

  /// App id to its buttons; '' is for all the others.
  Map<String, List<DuoPillButton>> sets = {'': duoPillDefaults()};
  Map<String, String> names = {};

  /// Set by the UI preview: no computer to send to.
  void Function(String what)? sample;

  FFI? _ffi;
  late final _hold = DuoPillHold(_send);
  final Set<DuoPillButton> _touched = {}, _locked = {};
  final Map<DuoPillButton, DateTime> _since = {};
  String _shown = '';

  // -------------------------------------------------------------- settings

  bool _loaded = false;
  void load() {
    if (_loaded) return;
    _loaded = true;
    read(bind.mainGetLocalOption(key: option));
  }

  void read(String json) {
    if (json.isEmpty) return;
    try {
      final j = jsonDecode(json) as Map<String, dynamic>;
      final read = {
        for (final e in (j['sets'] as Map<String, dynamic>).entries)
          e.key: [
            for (final b in e.value as List) DuoPillButton.fromJson(b as Map)
          ]
      };
      when = DuoPillWhen.values.asNameMap()[j['when']] ?? DuoPillWhen.open;
      y = ((j['y'] as num?)?.toDouble() ?? 0.5).clamp(0.0, 1.0);
      names = (j['names'] as Map? ?? {}).cast<String, String>();
      sets = {'': duoPillDefaults(), ...read};
      if (j['away'] == true) {
        hide.set(true);
        hide.position.value = 1;
      }
    } catch (e) {
      debugPrint('Duo pill settings: $e');
    }
  }

  String get written => jsonEncode({
        'when': when.name,
        'y': double.parse(y.toStringAsFixed(3)),
        if (hide.hidden) 'away': true,
        'names': names,
        'sets': {
          for (final e in sets.entries)
            e.key: [for (final b in e.value) b.toJson()]
        },
      });

  void save() {
    bind.mainSetLocalOption(key: option, value: written);
    notifyListeners();
  }

  void setWhen(DuoPillWhen w) {
    releaseAll();
    when = w;
    if (hide.hidden) hide.set(false);
    save();
  }

  /// Change the buttons of [app]; null: it has no set of its own any more.
  void setButtons(String app, List<DuoPillButton>? buttons, {String? name}) {
    releaseAll();
    if (buttons == null) {
      sets.remove(app);
      names.remove(app);
    } else {
      sets[app] = buttons;
      if (name != null) names[app] = name;
    }
    save();
  }

  /// Buttons that hold nothing aren't buttons.
  void tidy() {
    if (!sets.values.any((l) => l.any((b) => b.isEmpty))) return;
    for (final e in sets.entries.toList()) {
      sets[e.key] = [
        for (final b in e.value)
          if (!b.isEmpty) b
      ];
    }
    save();
  }

  void setAway(bool away) {
    if (away) releaseAll();
    hide.set(away);
    save();
  }

  /// The set for the app in front.
  String keyFor(String front) => sets.containsKey(front) ? front : '';
  List<DuoPillButton> get buttons =>
      sets[keyFor(DuoAppsLink.instance.front)] ?? const [];

  // -------------------------------------------------------------- pressing

  bool isDown(DuoPillButton b) => _touched.contains(b) || _locked.contains(b);
  bool isLocked(DuoPillButton b) => _locked.contains(b);

  /// A mouse button is down: fingers on the desktop only move the pointer.
  bool get holdsMouse => _hold.mouse;

  void touch(DuoPillButton b) {
    if (!_touched.add(b)) return;
    HapticFeedback.lightImpact();
    _since[b] = DateTime.now();
    if (!_locked.contains(b)) _hold.press(b);
    notifyListeners();
  }

  void lift(DuoPillButton b, {bool cancelled = false}) {
    if (!_touched.remove(b)) return;
    final quick = DateTime.now().difference(_since.remove(b)!) <
        const Duration(milliseconds: 300);
    if (!cancelled && b.stays && quick && !_locked.contains(b)) {
      _locked.add(b);
      HapticFeedback.selectionClick();
    } else {
      _locked.remove(b);
      _hold.release(b);
    }
    notifyListeners();
  }

  void releaseAll() {
    if (_touched.isEmpty && _locked.isEmpty) return;
    for (final b in {..._touched, ..._locked}) {
      _hold.release(b);
    }
    _touched.clear();
    _locked.clear();
    _since.clear();
    notifyListeners();
  }

  // One after the other: the mouse button must not overtake its modifiers.
  Future<void> _line = Future.value();

  void _send(Object part, bool down) {
    final ffi = _ffi;
    if (sample != null) {
      final what =
          part is int ? duoKeyName(part) : duoMouseName(part as MouseButtons);
      sample!('$what ${down ? 'down' : 'up'}');
      return;
    }
    if (ffi == null) return;
    final m = ffi.inputModel;
    if (down && (!m.keyboardPerm || m.isViewCamera)) return;
    _line = _line.then((_) async {
      if (part is MouseButtons) {
        await m.sendMouse(down ? 'down' : 'up', part);
        return;
      }
      final code = part as int;
      if (code >= kDuoCtrl) {
        // Left and right of the same key count as one here.
        final on = down || _hold.isDown(code ^ 4);
        switch (code & 3) {
          case 0:
            m.ctrl = on;
          case 1:
            m.shift = on;
          case 2:
            m.alt = on;
          case 3:
            m.command = on;
        }
      }
      await bind.sessionHandleFlutterKeyEvent(
          sessionId: ffi.sessionId,
          character: '',
          usbHid: code,
          lockModes: iosLockModes(1, 2,
              capsLock: false, isWayland: ffi.ffiModel.pi.isWayland),
          downOrUp: down);
    }).catchError((e) {
      debugPrint('Duo pill: $e');
    });
  }

  // -------------------------------------------------------------- session

  void attach(FFI ffi) {
    load();
    _ffi = ffi;
    _shown = keyFor(DuoAppsLink.instance.front);
    DuoAppsLink.instance.addListener(_frontChanged);
    WidgetsBinding.instance.addObserver(this);
  }

  void detach() {
    releaseAll();
    DuoAppsLink.instance.removeListener(_frontChanged);
    WidgetsBinding.instance.removeObserver(this);
  }

  /// Other buttons now: nothing may stay down that can't be seen.
  void _frontChanged() {
    final k = keyFor(DuoAppsLink.instance.front);
    if (k == _shown) return;
    _shown = k;
    releaseAll();
    notifyListeners();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) releaseAll();
  }
}

// ---------------------------------------------------------------- on screen

const double _kWidth = 48, _kButton = 46, _kGrip = 26, _kLeft = 12;

/// Put it over the session; it places itself on the left.
class DuoPillLayer extends StatefulWidget {
  final FFI ffi;
  const DuoPillLayer({super.key, required this.ffi});

  @override
  State<DuoPillLayer> createState() => _DuoPillLayerState();
}

class _DuoPillLayerState extends State<DuoPillLayer> {
  final pill = DuoPill.instance;
  Offset _dragged = Offset.zero;

  @override
  void initState() {
    super.initState();
    pill.attach(widget.ffi);
  }

  @override
  void dispose() {
    pill.detach();
    super.dispose();
  }

  void _letGo() {
    // Not while building.
    WidgetsBinding.instance.addPostFrameCallback((_) => pill.releaseAll());
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: Listenable.merge([
          pill,
          pill.hide.position,
          duoViewChanged,
          duoLibraryOpen,
          DuoIconBar.instance.position,
          duoLaptop
        ]),
        builder: (ctx, _) {
          final buttons = pill.buttons;
          final wanted = pill.when == DuoPillWhen.always ||
              pill.when == DuoPillWhen.open && duoPhoneOpen;
          if (!wanted || buttons.isEmpty || duoLaptopOn) {
            _letGo();
            pill.edge = 0;
            return const SizedBox.shrink();
          }
          final covered = duoLibraryOpen.value ||
              DuoIconBar.instance.position.value > 0 || // over its blur
              duoKeyboardUp(ctx);
          if (covered) _letGo();
          return Offstage(
              offstage: covered,
              child: LayoutBuilder(
                  builder: (ctx, box) => _place(ctx, box.biggest, buttons)));
        },
      );

  Widget _place(BuildContext ctx, Size size, List<DuoPillButton> buttons) {
    final pad = MediaQuery.of(ctx).padding;
    // Clear of the menu pill above and the dock's swipe below.
    final top = max(64.0, pad.top + 8), bottom = max(44.0, pad.bottom + 12);
    final room = max(80.0, size.height - top - bottom);
    final full = buttons.length * _kButton + _kGrip + 6;
    final h = min(full, room);
    final at = top + (room - h) * pill.y;
    final left = max(_kLeft, pad.left);
    final x = pill.hide.position.value;
    final glass = duoFullScreen;
    pill.edge = x < 1 ? left + _kWidth : 10;
    return Stack(children: [
      if (x > 0)
        Positioned(
          left: 0,
          top: at + h / 2 - 48,
          width: 26,
          height: 96,
          child: Opacity(opacity: x, child: _tab()),
        ),
      Positioned(
        left: left,
        top: at,
        height: h,
        child: Offstage(
          offstage: x >= 1,
          child: Transform.translate(
            offset: Offset(-x * (left + _kWidth + 8), 0),
            child: FittedBox(
              alignment: Alignment.centerLeft,
              child: DuoRailSurface(
                glass: glass,
                radius: _kWidth / 2,
                child: SizedBox(
                  width: _kWidth,
                  height: full,
                  child: Column(children: [
                    const SizedBox(height: 6),
                    for (final b in buttons)
                      _Button(
                          key: ObjectKey(b),
                          button: b,
                          mac: duoIsMac(widget.ffi),
                          glass: glass),
                    _grip(room - h),
                  ]),
                ),
              ),
            ),
          ),
        ),
      ),
    ]);
  }

  Widget _grip(double travel) => Semantics(
        label: 'Hide the modifier pill',
        button: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => pill.setAway(true),
          onLongPress: () {
            HapticFeedback.mediumImpact();
            showDuoPillSheet(
                Navigator.of(context, rootNavigator: true).context, widget.ffi);
          },
          onPanStart: (_) => _dragged = Offset.zero,
          onPanUpdate: (d) {
            _dragged += d.delta;
            if (_dragged.dx < -14 && -_dragged.dx > _dragged.dy.abs()) return;
            if (travel <= 0) return;
            pill.y = (pill.y + d.delta.dy / travel).clamp(0.0, 1.0);
            setState(() {});
          },
          onPanEnd: (_) {
            if (_dragged.dx < -14 && -_dragged.dx > _dragged.dy.abs()) {
              pill.setAway(true);
            } else {
              pill.save();
            }
          },
          child: SizedBox(
            width: _kWidth,
            height: _kGrip,
            child: Icon(Icons.chevron_left,
                size: 20,
                color: duoFullScreen ? Colors.black45 : Colors.white54),
          ),
        ),
      );

  /// Hidden: a bar at the edge. The rest of the edge is the sidebar's.
  Widget _tab() => Semantics(
        label: 'Show the modifier pill',
        button: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => pill.setAway(false),
          onHorizontalDragEnd: (_) => pill.setAway(false),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Container(
              margin: const EdgeInsets.only(left: 4),
              width: 5,
              height: 52,
              decoration: BoxDecoration(
                color: const Color(0xD9F2F2F7),
                borderRadius: BorderRadius.circular(3),
                boxShadow: const [
                  BoxShadow(color: Colors.black38, blurRadius: 3)
                ],
              ),
            ),
          ),
        ),
      );
}

class _Button extends StatefulWidget {
  final DuoPillButton button;
  final bool mac, glass;
  const _Button(
      {super.key,
      required this.button,
      required this.mac,
      required this.glass});

  @override
  State<_Button> createState() => _ButtonState();
}

class _ButtonState extends State<_Button> {
  int? _finger;

  @override
  Widget build(BuildContext context) {
    final pill = DuoPill.instance, b = widget.button;
    final down = pill.isDown(b), locked = pill.isLocked(b);
    final ink = down || !widget.glass ? Colors.white : kDuoGlassInk;
    return Semantics(
      label: b.text(mac: widget.mac),
      button: true,
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (e) {
          if (_finger != null) return;
          _finger = e.pointer;
          pill.touch(b);
        },
        onPointerUp: (e) {
          if (e.pointer != _finger) return;
          _finger = null;
          pill.lift(b);
        },
        onPointerCancel: (e) {
          if (e.pointer != _finger) return;
          _finger = null;
          pill.lift(b, cancelled: true);
        },
        child: SizedBox(
          width: _kWidth,
          height: _kButton,
          child: Center(
            child: Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                  color: down ? const Color(0xFF0A84FF) : Colors.transparent,
                  shape: BoxShape.circle),
              child: Stack(alignment: Alignment.center, children: [
                DuoPillFace(button: b, mac: widget.mac, color: ink),
                if (locked)
                  const Positioned(
                      bottom: 1,
                      child: Icon(Icons.lock, size: 9, color: Colors.white)),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

/// What a button says: its keys, and a mouse with the button it presses.
class DuoPillFace extends StatelessWidget {
  final DuoPillButton button;
  final bool mac;
  final Color color;
  const DuoPillFace(
      {super.key,
      required this.button,
      required this.mac,
      required this.color});

  @override
  Widget build(BuildContext context) {
    final b = button;
    final keys = [
      for (final k in b.mods) duoKeyName(k, mac: mac),
      for (final k in b.keys) duoKeyName(k, mac: mac),
    ];
    final both = keys.isNotEmpty && b.mouse != null;
    return SizedBox(
      width: 34,
      height: 32,
      child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
        if (keys.isNotEmpty)
          Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                  keys.join(keys.every((k) => k.length == 1) ? '' : ' '),
                  maxLines: 1,
                  style: TextStyle(
                      color: color,
                      fontSize: both ? 14 : 19,
                      height: 1.1,
                      fontWeight: FontWeight.w600)),
            ),
          ),
        if (b.mouse != null)
          CustomPaint(
              size: both ? const Size(12, 16) : const Size(18, 25),
              painter: _MousePainter(b.mouse!, color)),
      ]),
    );
  }
}

class _MousePainter extends CustomPainter {
  final MouseButtons button;
  final Color color;
  _MousePainter(this.button, this.color);

  @override
  void paint(Canvas canvas, Size s) {
    final line = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = s.width * 0.09;
    final fill = Paint()..color = color;
    final body = RRect.fromRectAndRadius(
        (Offset.zero & s).deflate(line.strokeWidth / 2),
        Radius.circular(s.width / 2));
    final split = s.height * 0.42, mid = s.width / 2;
    canvas.save();
    canvas.clipRRect(body);
    switch (button) {
      case MouseButtons.left:
        canvas.drawRect(Rect.fromLTRB(0, 0, mid, split), fill);
      case MouseButtons.right:
        canvas.drawRect(Rect.fromLTRB(mid, 0, s.width, split), fill);
      case MouseButtons.wheel:
        canvas.drawRRect(
            RRect.fromRectAndRadius(
                Rect.fromCenter(
                    center: Offset(mid, split * 0.6),
                    width: s.width * 0.28,
                    height: split * 0.8),
                Radius.circular(s.width * 0.14)),
            fill);
      case MouseButtons.back: // on the side, the lower one
        canvas.drawRect(
            Rect.fromLTWH(0, s.height * 0.62, s.width * 0.3, s.height * 0.16),
            fill);
      case MouseButtons.forward:
        canvas.drawRect(
            Rect.fromLTWH(0, s.height * 0.46, s.width * 0.3, s.height * 0.16),
            fill);
    }
    canvas.restore();
    canvas.drawRRect(body, line);
    if (button == MouseButtons.left || button == MouseButtons.right) {
      canvas.drawLine(Offset(0, split), Offset(s.width, split), line);
      canvas.drawLine(Offset(mid, 0), Offset(mid, split), line);
    }
  }

  @override
  bool shouldRepaint(_MousePainter old) =>
      old.color != color || old.button != button;
}
