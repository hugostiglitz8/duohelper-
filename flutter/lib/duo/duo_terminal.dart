// DuoDesk: terminal mode, a terminal on any of the user's computers (the owner,
// 2026-12-27 and 28). RustDesk's own terminal does the work, with its connection
// and password; nothing is added to the computers. This is another page for it on
// the phone:
//
// - Several computers at once: each has a connection of its own (an FFI with its
//   own session number), its own tabs, and its own place for RustDesk's messages.
//   Switching only shows another one (duo_terminal_computers.dart).
// - The shells go on when the phone leaves, and are there again next time.
// - The buttons are where a session's are (duo_rail.dart), in the look picked
//   there: Fixed Vertical Bar or Floating Buttons. The text never runs under them.
//   Floating ones can be swiped away as in a session (the owner, build 128), and the
//   text gets their room.
// - The row above the keyboard looks like a session's (duo_keybar.dart), with what
//   a terminal needs: esc, tab, control, option, arrows, copy or paste.
// - A keypad in the keyboard's place (duo_terminal_keypad.dart), and a list of
//   commands to pick from (duo_terminal_commands.dart).
// - Two fingers make the text bigger or smaller.
//
// Ways in: "Terminal" in a computer's menu on the main screen (the hook is in
// RustDesk's connect(), common.dart) and DuoDesk Settings in a session.

import 'dart:async';
import 'dart:math';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/duo/duo_actions.dart';
import 'package:flutter_hbb/duo/duo_icons.dart';
import 'package:flutter_hbb/duo/duo_island.dart' show duoOnRegularPhone;
import 'package:flutter_hbb/duo/duo_keybar.dart';
import 'package:flutter_hbb/duo/duo_rail.dart';
import 'package:flutter_hbb/duo/duo_rail_hide.dart';
import 'package:flutter_hbb/duo/duo_remote.dart' show duoLastSessionClosed;
import 'package:flutter_hbb/duo/duo_status.dart';
import 'package:flutter_hbb/duo/duo_terminal_commands.dart';
import 'package:flutter_hbb/duo/duo_terminal_computers.dart';
import 'package:flutter_hbb/duo/duo_terminal_keypad.dart';
import 'package:flutter_hbb/duo/duo_terminal_model.dart';
import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/models/state_model.dart';
import 'package:flutter_hbb/models/terminal_copy_shortcut.dart';
import 'package:flutter_hbb/models/terminal_mouse_handler.dart';
import 'package:uuid/uuid.dart';
import 'package:xterm/xterm.dart';

const kDuoOptionTerminalSize = 'duo-terminal-size';
const _back = Color(0xFF1E1E1E); // xterm's own

/// RustDesk's messages end a session with closeConnection(), which goes back to
/// the page with this name. Here that must only end one computer: see [_guard].
const kDuoTerminalRoute = RouteSettings(name: '/');

/// Tests: sessions that need no computer.
@visibleForTesting
FFI Function(String id)? duoTerminalFfiForTest;

/// From a session: the same computer, signed in with the session's own token. The
/// terminal comes over the picture, which goes once it is covered; so the main
/// screen isn't seen in between (the owner, build 125).
void duoSwitchToTerminal() {
  final id = gFFI.id;
  final token = bind.sessionGetConnToken(sessionId: gFFI.sessionId);
  final nav = globalKey.currentState;
  if (nav == null || id.isEmpty) return;
  gFFI.chatModel.hideChatOverlay();
  nav.pushAndRemoveUntil(
      MaterialPageRoute(
          settings: kDuoTerminalRoute,
          builder: (_) => DuoTerminalPage(id: id, connToken: token)),
      (r) => r.isFirst);
}

class DuoTerminalPage extends StatefulWidget {
  final String id;
  final String loginMethod;
  final String? password, connToken;
  final bool? isSharedPassword, forceRelay;
  const DuoTerminalPage(
      {super.key,
      required this.id,
      this.loginMethod = '',
      this.password,
      this.connToken,
      this.isSharedPassword,
      this.forceRelay});

  @override
  State<DuoTerminalPage> createState() => _DuoTerminalPageState();
}

/// An FFI never really goes: its ServerModel asks Rust something twice a second
/// until the app ends. So a computer that is left hands its own on to the next
/// one, and there are never more than were open at once.
class DuoSpareSessions {
  static final _spare = <FFI>[];

  static FFI take() =>
      _spare.isEmpty ? FFI(const Uuid().v4obj()) : _spare.removeLast();

  /// Only once it is closed, in Rust too: its session number is used again.
  static Future<void> close(FFI ffi) async {
    ffi.dialogManager.dismissAll();
    await ffi.close();
    if (!_spare.contains(ffi)) _spare.add(ffi);
  }
}

class _Tab {
  final DuoTerminalModel model;
  final focus = FocusNode();
  _Tab(this.model);

  void dispose() {
    model.dispose();
    focus.dispose();
  }
}

class _Computer {
  final String id;
  final FFI ffi;
  String? picked; // its name in the list
  final tabs = <_Tab>[];
  int shown = 0;

  /// RustDesk's messages about it lie over its own terminals only.
  final messages = OverlayKeyState();

  _Computer(this.id, this.ffi, this.picked) {
    ffi.dialogManager.setOverlayState(messages);
  }

  _Tab get tab => tabs[shown];
  String get platform => ffi.ffiModel.pi.platform;

  String get name {
    if (picked case final n?) return n;
    for (final p in duoTerminalComputers()) {
      if (p.id == id) return duoComputerName(p);
    }
    final host = ffi.ffiModel.pi.hostname;
    return host.isEmpty ? id : host;
  }

  /// Its shells go on.
  void close() {
    for (final t in tabs) {
      ffi.unregisterTerminalModel(t.model.terminalId);
      t.dispose();
    }
    if (duoTerminalFfiForTest != null) {
      ffi.close();
    } else {
      unawaited(DuoSpareSessions.close(ffi));
    }
  }
}

class _DuoTerminalPageState extends State<DuoTerminalPage>
    with WidgetsBindingObserver {
  final List<_Computer> _computers = [];
  late _Computer _on;
  final _latch = DuoLatch();
  final _computersKey = GlobalKey();
  final _hide = DuoHide(); // not the session's: here they start on the screen
  bool _pad = false;
  double _typing = 0; // height of Apple's keyboard
  bool _leaving = false, _guarded = false;
  late double _size =
      (double.tryParse(bind.mainGetLocalOption(key: kDuoOptionTerminalSize)) ??
              13)
          .clamp(8, 24);

  _Tab get _tab => _on.tab;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    duoStatusBottom.addListener(_changed);
    duoStatusEnd.addListener(_changed);
    duoViewChanged.addListener(_changed);
    duoWatchStatus();
    _on = _connect(widget.id,
        loginMethod: widget.loginMethod,
        password: widget.password,
        connToken: widget.connToken,
        isSharedPassword: widget.isSharedPassword,
        forceRelay: widget.forceRelay);
    // A picture that was here before brings the status icon back when it goes.
    duoLastSessionClosed().then((_) => _status());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_guarded) return;
    _guarded = true;
    WidgetsBinding.instance.addPostFrameCallback((_) => _guard());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    duoStatusBottom.removeListener(_changed);
    duoStatusEnd.removeListener(_changed);
    duoViewChanged.removeListener(_changed);
    _hide.position.dispose();
    super.dispose();
    for (final c in _computers) {
      c.close();
    }
  }

  @override
  void didChangeMetrics() {
    if (!mounted) return;
    final view = View.of(context);
    final now = view.viewInsets.bottom / view.devicePixelRatio;
    final came = _typing == 0 && now > 0, went = _typing > 0 && now == 0;
    _typing = now;
    if (came && _pad) setState(() => _pad = false); // only one of them
    if (came || went) _status();
  }

  /// iOS's clock and signal, as over a session: not while typing, the buttons
  /// need the room.
  void _status() {
    if (!mounted || _leaving) return;
    duoApplyStatusIcon(otherwise: _typing > 0 || _pad);
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  // ---------------------------------------------------------------- leaving

  /// RustDesk's closeConnection() closes pages down to the main one, also when
  /// the user only presses OK in a message about one of the computers. This entry
  /// is closed first, and [kDuoTerminalRoute] stops it there.
  void _guard() {
    if (!mounted || _leaving) return;
    final route = ModalRoute.of(context);
    route?.addLocalHistoryEntry(LocalHistoryEntry(
        impliesAppBarDismissal: false,
        onRemove: () {
          if (_leaving) return;
          final c = _on; // only its messages can be pressed
          scheduleMicrotask(() {
            if (!mounted || !route.isActive) return;
            stateGlobal.isInMainPage = false;
            _drop(c);
            _guard();
          });
        }));
  }

  void _leave() {
    if (_leaving) return;
    _leaving = true;
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.manual,
        overlays: SystemUiOverlay.values);
    Navigator.of(context).popUntil((r) => r.isFirst);
    stateGlobal.isInMainPage = true;
  }

  /// This computer's connection ends, its shells go on.
  void _drop(_Computer c) {
    final i = _computers.indexOf(c);
    if (i < 0) return;
    if (_computers.length == 1) return _leave();
    setState(() {
      _computers.removeAt(i);
      if (identical(_on, c)) _on = _computers[max(0, i - 1)];
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => c.close());
  }

  // ---------------------------------------------------------------- computers

  _Computer _connect(String id,
      {String? name,
      String loginMethod = '',
      String? password,
      String? connToken,
      bool? isSharedPassword,
      bool? forceRelay}) {
    // Not RustDesk's TerminalConnectionManager: on a phone all of its sessions
    // have the same number, so there could only be one.
    final test = duoTerminalFfiForTest;
    final ffi = test != null ? test(id) : DuoSpareSessions.take();
    if (test == null) {
      ffi.start(id,
          isTerminal: true,
          loginMethod: loginMethod,
          password: password,
          connToken: connToken,
          isSharedPassword: isSharedPassword,
          forceRelay: forceRelay);
    }
    final c = _Computer(id, ffi, name);
    c.tabs.add(_make(c, 0));
    _computers.add(c);
    if (test == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        // It may have been quicker.
        if (mounted && _computers.contains(c) && c.platform.isEmpty) {
          ffi.dialogManager.showLoading(translate('Connecting...'),
              onCancel: closeConnection);
        }
      });
      ffi.ffiModel.updateEventListener(ffi.sessionId, id);
    }
    return c;
  }

  Future<void> _switch(String id, String name) async {
    for (final c in _computers) {
      if (c.id == id) return _showComputer(c);
    }
    final plain = await bind.mainHandleRelayId(id: id);
    if (!mounted || _computers.any((c) => c.id == plain)) return;
    _showComputer(
        _connect(plain, name: name, forceRelay: plain != id ? true : null));
  }

  void _showComputer(_Computer c) {
    setState(() => _on = c);
    _latch.typed(); // a held Control isn't for another computer
    if (!_pad) _tab.focus.requestFocus();
  }

  Widget _computerList({VoidCallback? close}) => DuoComputerList(
        open: [
          for (final c in _computers)
            (id: c.id, name: c.name, terminals: c.tabs.length)
        ],
        shown: _on.id,
        onPick: (id, name) {
          close?.call();
          unawaited(_switch(id, name));
        },
        onClose: (id) {
          close?.call();
          _drop(_computers.firstWhere((c) => c.id == id));
        },
      );

  void _pickComputer() => duoPopover(context, _computersKey,
      width: 300, builder: (close) => _computerList(close: close));

  // ---------------------------------------------------------------- shells

  _Tab _make(_Computer c, int id) {
    final m = DuoTerminalModel(c.ffi, id, onOthers: (ids) => _others(c, ids));
    m.isCtrlLocked = () => _latch.on(DuoMod.ctrl);
    m.isAltLocked = () => _latch.on(DuoMod.alt);
    m.clearCtrlLock = m.clearAltLock = _typed;
    m.onClosed = () => _gone(c, id);
    m.addListener(() => _keep(c));
    m.terminalController.addListener(_changed); // copy or paste
    c.ffi.registerTerminalModel(id, m);
    return _Tab(m);
  }

  /// The computer keeps the shells when the phone goes away.
  void _keep(_Computer c) {
    if (!mounted || !c.tabs.any((t) => t.model.terminalOpened)) return;
    final id = c.ffi.sessionId;
    if (!bind.sessionGetToggleOptionSync(
        sessionId: id, arg: kOptionTerminalPersistent)) {
      bind.sessionToggleOption(sessionId: id, value: kOptionTerminalPersistent);
    }
  }

  void _others(_Computer c, List<int> ids) {
    if (!mounted) return;
    for (final id in ids..sort()) {
      if (c.tabs.any((t) => t.model.terminalId == id)) continue;
      final t = _make(c, id);
      setState(() => c.tabs.add(t));
      _openWhenSeen(c, t);
    }
  }

  /// After it has been laid out, so that the shell starts with the right size.
  void _openWhenSeen(_Computer c, _Tab t) =>
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && c.tabs.contains(t)) t.model.openTerminal();
      });

  void _add() {
    final c = _on;
    final id = c.tabs.map((t) => t.model.terminalId).fold(-1, max) + 1;
    final t = _make(c, id);
    setState(() {
      c.tabs.add(t);
      c.shown = c.tabs.length - 1;
    });
    _openWhenSeen(c, t);
    if (!_pad) t.focus.requestFocus();
  }

  void _show(int i) {
    setState(() => _on.shown = i);
    if (!_pad) _tab.focus.requestFocus();
  }

  /// Its shell has ended.
  void _gone(_Computer c, int id) {
    if (!mounted) return;
    final i = c.tabs.indexWhere((t) => t.model.terminalId == id);
    if (i < 0) return;
    if (c.tabs.length == 1) return _drop(c);
    final t = c.tabs[i];
    c.ffi.unregisterTerminalModel(id);
    setState(() {
      c.tabs.removeAt(i);
      if (c.shown >= i && c.shown > 0) c.shown--;
    });
    // It may be in the middle of telling us.
    WidgetsBinding.instance.addPostFrameCallback((_) => t.dispose());
  }

  Future<void> _end() async {
    final c = _on, m = _tab.model;
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('End this terminal?'),
        content: Text('What is running in it on ${c.name} stops.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('End', style: TextStyle(color: Colors.red))),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    await m.closeTerminal();
    _gone(c, m.terminalId);
  }

  // ---------------------------------------------------------------- keys

  void _typed() {
    if (mounted) setState(_latch.typed);
  }

  void _special(TerminalKey key) {
    _tab.model
        .special(key, ctrl: _latch.on(DuoMod.ctrl), alt: _latch.on(DuoMod.alt));
    _typed();
  }

  void _padKey(DuoTermKey k) =>
      k.key != null ? _special(k.key!) : _tab.model.terminal.textInput(k.text!);

  Future<void> _paste() async {
    final m = _tab.model;
    final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
    if (text != null && text.isNotEmpty) await m.pasteText(text);
  }

  void _copy() {
    final m = _tab.model, s = m.terminalController.selection;
    if (s == null) return;
    Clipboard.setData(ClipboardData(text: m.terminal.buffer.getText(s)));
    m.terminalController.clearSelection();
    HapticFeedback.selectionClick();
  }

  /// The terminal stays in focus, for a keyboard that is plugged in.
  void _keyboard(bool up) {
    if (!up) {
      SystemChannels.textInput.invokeMethod('TextInput.hide');
    } else if (_tab.focus.hasFocus) {
      SystemChannels.textInput.invokeMethod('TextInput.show');
    } else {
      _tab.focus.requestFocus();
    }
  }

  void _setPad(bool on) {
    HapticFeedback.selectionClick();
    setState(() => _pad = on);
    if (on) _keyboard(false);
    _status();
  }

  void _toggleKeyboard() {
    if (_pad) return _setPad(false);
    _keyboard(_typing == 0);
  }

  void _pick(String command) {
    _tab.model.pasteText(command);
    if (!_pad) _tab.focus.requestFocus();
  }

  Future<void> _commands() async {
    final picked = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: const Color(0xFF1C1C1E),
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints:
              BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.7),
          child: Padding(
            padding: const EdgeInsets.only(top: 10),
            child: DuoCommandList(
                platform: _on.platform, onPick: (c) => Navigator.pop(ctx, c)),
          ),
        ),
      ),
    );
    if (picked != null && mounted) _pick(picked);
  }

  // ---------------------------------------------------------------- text size

  double _sizeBefore = 13;

  void _pinch(double by) {
    // Every step is another number of lines for the computer: not too many.
    final size = ((_sizeBefore * by * 2).round() / 2).clamp(8.0, 24.0);
    if (size != _size) setState(() => _size = size);
  }

  void _pinched() =>
      bind.mainSetLocalOption(key: kDuoOptionTerminalSize, value: '$_size');

  // ---------------------------------------------------------------- swiping away

  bool get _away => duoFullScreen && _hide.hidden;

  /// How far the text stays from the right edge. The computer hears of a new
  /// width once, when the finger has let go.
  double _right(MediaQueryData mq) {
    if (!_away) return duoRailColumnWidth(mq);
    // Only on the folded Duo that is the column for the clock, not shown now.
    final column = !duoOnRegularPhone && mq.viewPadding.right >= 40;
    if (!column) return max(4, mq.viewPadding.right);
    // On its side the camera is at the bottom, beside the last lines.
    return [
      for (final c in duoCameras(mq.size))
        if (c.center.dy > mq.size.height / 2) mq.size.width - c.left + 4
    ].fold(4.0, max);
  }

  void _dropped(DragEndDetails d) {
    _hide.drop(d.velocity.pixelsPerSecond.dx);
    _changed();
  }

  Widget _swipes(double width, {Widget? child}) => GestureDetector(
        behavior: HitTestBehavior.translucent, // the text is under it
        dragStartBehavior: DragStartBehavior.down, // every bit counts
        excludeFromSemantics: true,
        onHorizontalDragUpdate: (d) => _hide.drag(d.delta.dx, width),
        onHorizontalDragEnd: _dropped,
        child: child,
      );

  // ---------------------------------------------------------------- the page

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final low = mq.viewPadding.bottom;
    final padHeight = _pad
        ? min(kDuoTerminalPadHeight + max(12.0, low), mq.size.height * 0.55)
        : 0.0;
    final up = max(mq.viewInsets.bottom, padHeight);
    // The open phone on its side has room for the lists beside the terminal.
    final beside = mq.size.width >= 900 && mq.size.height >= 560;
    final column = duoRailColumnWidth(mq), right = _right(mq);
    final top = max(mq.viewPadding.top, 6.0);
    // The text goes on below the camera, the tabs stop beside it.
    final camera = right >= column
        ? 0.0
        : [
            for (final c in duoCameras(mq.size))
              if (c.center.dy < mq.size.height / 2) c.bottom + 4
          ].fold(0.0, max);
    final head = max(48.0, camera - top);
    return PopScope(
      canPop: false, // a swipe from the edge is for the terminal
      child: Scaffold(
        backgroundColor: _back,
        resizeToAvoidBottomInset: false,
        body: DuoGlassDark(
          dark: true,
          child: Stack(children: [
            Positioned.fill(
              left: mq.viewPadding.left,
              right: right,
              top: top,
              bottom: max(up, low),
              child: Row(children: [
                if (beside) ...[
                  SizedBox(width: 270, child: _lists()),
                  const VerticalDivider(width: 1, color: Colors.white12),
                ],
                Expanded(
                  child: Column(children: [
                    Container(
                        height: head,
                        alignment: Alignment.topLeft,
                        padding: EdgeInsets.only(
                            right: camera > 0 ? column - right : 0),
                        child: _head()),
                    Expanded(
                      // The room for the camera is taken off above already.
                      child: MediaQuery.removePadding(
                        context: context,
                        removeTop: true,
                        removeBottom: true,
                        removeLeft: true,
                        removeRight: true,
                        child: IndexedStack(
                            index: _computers.indexOf(_on),
                            sizing: StackFit.expand,
                            children: [
                              for (final c in _computers) _terminals(c)
                            ]),
                      ),
                    ),
                    _keys(),
                  ]),
                ),
              ]),
            ),
            // On the buttons or a bit beside them, and from the edge once they
            // are away. Not over the tabs, which scroll sideways.
            if (duoFullScreen)
              Positioned(
                  top: top + head,
                  right: 0,
                  bottom: up,
                  width: _away ? kDuoEdgeZone : column + kDuoRailReach,
                  child: _swipes(column)),
            Positioned(
                top: 0,
                right: 0,
                bottom: up,
                width: column,
                child: AnimatedBuilder(
                    animation: _hide.position,
                    child: _rail(mq, up: up > 0, lists: !beside),
                    builder: (_, rail) {
                      final x = duoFullScreen ? _hide.position.value : 0.0;
                      return Offstage(
                          offstage: x >= 1,
                          child: Transform.translate(
                              offset: Offset(x * (column + 8), 0),
                              child: rail));
                    })),
            if (_pad)
              Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  height: padHeight,
                  child: DuoTerminalPad(
                      windows: _on.platform == kPeerPlatformWindows,
                      low: max(12, low),
                      onKey: _padKey)),
          ]),
        ),
      ),
    );
  }

  Widget _lists() => Column(children: [
        Flexible(child: SingleChildScrollView(child: _computerList())),
        const Divider(height: 17, color: Colors.white12),
        Expanded(
            child: DuoCommandList(
                key: ValueKey(_on.platform),
                platform: _on.platform,
                onPick: _pick)),
      ]);

  Widget _terminals(_Computer c) => Stack(
        key: ObjectKey(c),
        fit: StackFit.expand,
        children: [
          RawGestureDetector(
            gestures: {
              DuoPinch: GestureRecognizerFactoryWithHandlers<DuoPinch>(
                  DuoPinch.new,
                  (r) => r
                    ..onStart = (() => _sizeBefore = _size)
                    ..onUpdate = _pinch
                    ..onEnd = _pinched),
            },
            child: IndexedStack(
                index: c.shown,
                sizing: StackFit.expand,
                children: [for (final t in c.tabs) _terminal(t)]),
          ),
          Overlay(key: c.messages.key),
        ],
      );

  Widget _terminal(_Tab t) => TerminalMouseInteraction(
        t.model.terminal,
        key: ValueKey(t.model.terminalId),
        controller: t.model.terminalController,
        focusNode: t.focus,
        autofocus: identical(t, _tab),
        textStyle: TerminalStyle(fontSize: _size),
        deleteDetection: true, // iOS doesn't tell of the delete key otherwise
        reportTouchInput: true,
        shortcuts: platformTerminalShortcuts(),
        onKeyEvent:
            terminalCopyHandler(t.model.terminal, t.model.terminalController),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      );

  /// Which computer this is, always, and its terminals.
  Widget _head() => SizedBox(
        height: 48,
        child: Row(children: [
          const SizedBox(width: 14),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 130),
            child: Text(_on.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    color: Colors.white,
                    fontSize: 15,
                    fontWeight: FontWeight.w600)),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: SingleChildScrollView(
              key: ObjectKey(_on),
              scrollDirection: Axis.horizontal,
              child: Row(children: [
                for (final (i, t) in _on.tabs.indexed)
                  _TabName(
                      key: ObjectKey(
                          t), // keeps its title when one before it ends
                      model: t.model,
                      number: i + 1,
                      on: i == _on.shown,
                      onTap: () => _show(i),
                      onEnd: () => unawaited(_end())),
              ]),
            ),
          ),
        ]),
      );

  /// The buttons, at the heights of a session's, see duo_rail.dart.
  Widget _rail(MediaQueryData mq, {required bool up, required bool lists}) {
    final glass = duoFullScreen, typing = _pad || mq.viewInsets.bottom > 0;
    Widget icon(IconData i) => DuoRailButton.materialIcon(i);
    final top = [
      if (lists)
        DuoRailButton(
            key: _computersKey,
            icon: icon(Icons.computer),
            label: 'Computers',
            onTap: _pickComputer),
      DuoRailButton(icon: icon(Icons.add), label: 'New terminal', onTap: _add),
      if (lists)
        DuoRailButton(
            icon: icon(Icons.bookmark_border),
            label: 'Commands',
            onTap: _commands),
    ];
    final input = [
      DuoRailButton(
          icon: Icon(Icons.dialpad,
              size: kDuoRailIconSize,
              color: _pad ? const Color(0xFF0A84FF) : Colors.white),
          label: 'Keypad',
          onTap: () => _setPad(!_pad)),
      DuoRailButton(
          icon: icon(
              typing ? Icons.keyboard_hide_outlined : Icons.keyboard_outlined),
          label: typing ? 'Hide keyboard' : 'Keyboard',
          onTap: _toggleKeyboard,
          onHold: () => _setPad(!_pad)), // the keypads, as in a session
    ];
    final leave = [
      DuoRailButton(
          icon: icon(Icons.chevron_left),
          label: 'Leave, the terminals go on',
          onTap: _leave),
    ];
    return Container(
      color: glass ? null : Colors.black,
      child: LayoutBuilder(builder: (_, box) {
        final h = box.maxHeight;
        final t = glass ? DuoRailTops.full : DuoRailTops.side;
        final tall = duoOnRegularPhone ? max(0.0, h - 678) : 0.0;
        final groups = up
            ? [(h - 292, top), (h - 116, input)]
            : [
                (t.menus + tall, top),
                // The keyboard's button where it always is.
                (t.input + 58 + tall, input),
                (t.dock + tall, leave),
              ];
        final heights = [
          for (final g in groups) DuoRailCapsule.heightOf(g.$2.length)
        ];
        final (_, end) =
            duoRailSpan(0, duoStatusBottom.value, duoStatusEnd.value, h);
        // While typing there is no clock, but still the camera.
        final camera = [
          for (final c in duoCameras(mq.size))
            if (c.center.dy < h / 2) c.bottom + 5
        ].fold(8.0, max);
        final start =
            up ? camera : duoBelowStatus(camera, duoStatusBottom.value, h);
        final fit =
            duoRailFit([for (final g in groups) g.$1], heights, start, end - 6);
        final left = max(0.0, duoRailLeft(mq));
        Widget capsule(List<Widget> b) {
          final it = DuoRailCapsule(glass: glass, children: b);
          return glass ? _swipes(duoRailColumnWidth(mq), child: it) : it;
        }

        return Stack(clipBehavior: Clip.none, children: [
          if (fit != null)
            for (final (i, g) in groups.indexed)
              Positioned(top: fit[i], left: left, child: capsule(g.$2))
          else
            Positioned(
              top: start,
              left: left,
              child: ConstrainedBox(
                constraints:
                    BoxConstraints(maxHeight: max(60, end - 6 - start)),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.topCenter,
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    for (final (i, g) in groups.indexed) ...[
                      if (i > 0) const SizedBox(height: 10),
                      capsule(g.$2),
                    ]
                  ]),
                ),
              ),
            ),
        ]);
      }),
    );
  }

  DuoGlassItem _mod(DuoMod m, String label, IconData icon) => DuoGlassItem(
      icon: DuoBoldIcon(icon, size: 21),
      label: label,
      active: _latch.on(m),
      onPress: (down) => setState(() {
            final now = DateTime.now();
            down ? _latch.down(m, now) : _latch.up(m, now);
          }),
      onTap: () => setState(() => _latch.toggle(m)));

  Widget _keys() {
    final mac = _on.platform == kPeerPlatformMacOS ||
        _on.platform.isEmpty; // as duoIsMac
    final marked = _tab.model.terminalController.selection != null;
    const gap = SizedBox(width: 7);
    return Padding(
      padding: const EdgeInsets.all(8),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(children: [
          DuoGlassCircle(
              item: DuoGlassItem(
                  text: 'esc',
                  label: 'Escape',
                  onTap: () => _special(TerminalKey.escape))),
          gap,
          DuoGlassCircle(
              item: DuoGlassItem(
                  icon: const Icon(Icons.keyboard_tab),
                  label: 'Tab',
                  onTap: () => _special(TerminalKey.tab))),
          gap,
          DuoGlassPill(itemWidth: 41, items: [
            _mod(DuoMod.ctrl, 'Control', Icons.keyboard_control_key),
            _mod(DuoMod.alt, mac ? 'Option' : 'Alt', Icons.keyboard_option_key),
          ]),
          gap,
          DuoGlassPill(itemWidth: 38, items: [
            for (final (key, label, icon) in const [
              (TerminalKey.arrowLeft, 'Left', Icons.keyboard_arrow_left),
              (TerminalKey.arrowUp, 'Up', Icons.keyboard_arrow_up),
              (TerminalKey.arrowDown, 'Down', Icons.keyboard_arrow_down),
              (TerminalKey.arrowRight, 'Right', Icons.keyboard_arrow_right),
            ])
              DuoGlassItem(
                  icon: Icon(icon, size: 24),
                  label: label,
                  repeat: true,
                  onTap: () => _special(key)),
          ]),
          gap,
          DuoGlassCircle(
              item: DuoGlassItem(
                  icon: marked
                      ? const Icon(Icons.copy, size: 19)
                      : const DuoSvgIcon(DuoSvg.paste, width: kDuoGlassIcon),
                  label: marked ? 'Copy' : 'Paste',
                  onLift: true,
                  onTap: marked ? _copy : _paste)),
        ]),
      ),
    );
  }
}

class _TabName extends StatefulWidget {
  final DuoTerminalModel model;
  final int number;
  final bool on;
  final VoidCallback onTap, onEnd;
  const _TabName(
      {super.key,
      required this.model,
      required this.number,
      required this.on,
      required this.onTap,
      required this.onEnd});

  @override
  State<_TabName> createState() => _TabNameState();
}

class _TabNameState extends State<_TabName> {
  String _title = '';

  @override
  void initState() {
    super.initState();
    // Shells and programs tell their name, a folder or what is running.
    widget.model.terminal.onTitleChange = (t) {
      if (mounted) setState(() => _title = t.trim());
    };
  }

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        selected: widget.on,
        child: GestureDetector(
          onTap: widget.onTap,
          child: Container(
            height: kDuoGlassHeight,
            constraints: const BoxConstraints(maxWidth: 170),
            margin: const EdgeInsets.only(right: 6),
            padding: EdgeInsets.only(left: 14, right: widget.on ? 4 : 14),
            decoration: BoxDecoration(
                color: widget.on ? Colors.white24 : Colors.transparent,
                borderRadius: BorderRadius.circular(kDuoGlassHeight / 2)),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Flexible(
                child: Text(
                    _title.isEmpty ? 'Terminal ${widget.number}' : _title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        color: widget.on ? Colors.white : Colors.white60,
                        fontSize: 14)),
              ),
              if (widget.on)
                Semantics(
                  label: 'End this terminal',
                  button: true,
                  container: true,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: widget.onEnd,
                    child: const SizedBox(
                        width: 30,
                        height: kDuoGlassHeight,
                        child:
                            Icon(Icons.close, size: 16, color: Colors.white60)),
                  ),
                ),
            ]),
          ),
        ),
      );
}

/// Two fingers, over something that scrolls. With one finger it only watches; the
/// second one makes it take both, so nothing scrolls or is selected meanwhile.
class DuoPinch extends OneSequenceGestureRecognizer {
  DuoPinch() : super(supportedDevices: {PointerDeviceKind.touch});

  VoidCallback? onStart, onEnd;

  /// How far apart the fingers are, against when they started.
  ValueChanged<double>? onUpdate;

  final _at = <int, Offset>{};
  double? _from;

  double get _apart {
    final two = _at.values.take(2).toList();
    return max(1, (two[0] - two[1]).distance);
  }

  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    _at[event.pointer] = event.position;
    if (_at.length != 2) return;
    _from = _apart;
    resolve(GestureDisposition.accepted);
    onStart?.call();
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event is PointerMoveEvent) {
      _at[event.pointer] = event.position;
      if (_from case final from? when _at.length >= 2) {
        onUpdate?.call(_apart / from);
      }
    } else if (event is PointerUpEvent || event is PointerCancelEvent) {
      _at.remove(event.pointer);
      if (_from != null && _at.length < 2) {
        _from = null;
        onEnd?.call();
      }
      resolvePointer(event.pointer, GestureDisposition.rejected);
      stopTrackingPointer(event.pointer);
    }
  }

  /// A scroll began with the first finger. Go on watching it, for the second.
  @override
  void rejectGesture(int pointer) {}

  @override
  void didStopTrackingLastPointer(int pointer) {}

  @override
  String get debugDescription => 'pinch';
}
