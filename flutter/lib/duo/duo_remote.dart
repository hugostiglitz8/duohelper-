// DuoDesk: the remote (the owner, 2026-12-24). The phone is a trackpad and keyboard
// for the computer in front of you; its picture is not shown. The connection is
// in duo_remote_link.dart.
//
// Closed phone, from the top: the trackpad, two rows of function keys, the row
// with esc and the modifiers. Arrow keys, number pad or the iPhone's keyboard
// come up from below; what is above them stays a trackpad.
// Open phone: the same with laptop mode's keyboard below. Half folded, that
// keyboard lies on the lower half with a second trackpad under it.
//
// Ways in: a computer's menu and the button next to its ID on the main screen,
// and DuoDesk Settings in a session.

import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/formatter/id_formatter.dart';
import 'package:flutter_hbb/desktop/widgets/popup_menu.dart';
import 'package:flutter_hbb/duo/duo_actions.dart';
import 'package:flutter_hbb/duo/duo_gesture_engine.dart';
import 'package:flutter_hbb/duo/duo_gestures.dart';
import 'package:flutter_hbb/duo/duo_hidden_field.dart';
import 'package:flutter_hbb/duo/duo_icons.dart';
import 'package:flutter_hbb/duo/duo_island.dart';
import 'package:flutter_hbb/duo/duo_keybar.dart';
import 'package:flutter_hbb/duo/duo_keyboard.dart';
import 'package:flutter_hbb/duo/duo_keypad.dart';
import 'package:flutter_hbb/duo/duo_laptop.dart';
import 'package:flutter_hbb/duo/duo_mic.dart';
import 'package:flutter_hbb/duo/duo_pad.dart';
import 'package:flutter_hbb/duo/duo_preview.dart' show duoPreviewOptions;
import 'package:flutter_hbb/duo/duo_rail.dart';
import 'package:flutter_hbb/duo/duo_remote_link.dart';
import 'package:flutter_hbb/duo/duo_sheet.dart';
import 'package:flutter_hbb/duo/duo_status.dart';
import 'package:flutter_hbb/duo/duo_touches.dart';
import 'package:flutter_hbb/models/peer_model.dart';
import 'package:flutter_hbb/models/platform_model.dart';

// ---------------------------------------------------------------- ways in

/// Pages share one session (gFFI): the last one has to be gone.
Future<void> duoLastSessionClosed() async {
  for (var i = 0; i < 80 && gFFI.id.isNotEmpty; i++) {
    await Future.delayed(const Duration(milliseconds: 50));
  }
}

Future<void> duoOpenRemote(BuildContext context, String id,
    {String? connToken}) async {
  id = id.replaceAll(' ', '');
  if (id.isEmpty) return;
  FocusManager.instance.primaryFocus?.unfocus();
  await duoLastSessionClosed();
  if (!context.mounted) return;
  final nav = Navigator.of(context, rootNavigator: true);
  final plain = await bind.mainHandleRelayId(id: id);
  nav.push(MaterialPageRoute(
      builder: (_) => DuoRemotePage(
          link: DuoRemoteLink(plain,
              connToken: connToken, forceRelay: plain != id))));
}

/// In a computer's menu on the main screen.
MenuEntryBase<String> duoRemoteMenuItem(
        BuildContext context, Peer peer, EdgeInsets? padding) =>
    MenuEntryButton<String>(
      childBuilder: (style) => Text('Remote (trackpad and keys)', style: style),
      proc: () => duoOpenRemote(context, peer.id),
      padding: padding,
      dismissOnClicked: true,
    );

/// Next to the arrow that connects to the ID on the main screen.
class DuoRemoteConnectButton extends StatelessWidget {
  final String Function() id;
  const DuoRemoteConnectButton({super.key, required this.id});

  @override
  Widget build(BuildContext context) {
    final beside = duoClockOverArrow(MediaQuery.of(context));
    final remote = IconButton(
      tooltip: 'Use this ${duoOnPad ? 'iPad' : 'phone'} as a remote',
      // Beside the second arrow both are narrow, 76 points for the two: with the X
      // showing an ID of 9 digits fits, of one with 10 the first is cut by a third
      // while typing (6 points, measured on RustDesk's page). Narrower ones would
      // be easy to miss, right beside the X.
      padding: beside ? EdgeInsets.zero : null,
      constraints: beside ? _narrow(36) : null,
      style: beside ? _tight : null,
      icon:
          const DuoSvgIcon(DuoSvg.trackpad, width: 30, color: MyTheme.darkGray),
      onPressed: () => duoOpenRemote(context, id()),
    );
    if (!beside) return remote;
    // RustDesk's own arrow comes right after this one, under the clock.
    return Row(mainAxisSize: MainAxisSize.min, children: [
      remote,
      IconButton(
        tooltip: translate('Connect'),
        padding: EdgeInsets.zero,
        constraints: _narrow(40),
        style: _tight,
        icon:
            const Icon(Icons.arrow_forward, color: MyTheme.darkGray, size: 34),
        onPressed: () => connect(context, id()),
      ),
    ]);
  }

  static BoxConstraints _narrow(double width) =>
      BoxConstraints.tightFor(width: width, height: 60);
  static const _tight =
      ButtonStyle(tapTargetSize: MaterialTapTargetSize.shrinkWrap);
}

/// The Duo's clock and Wi-Fi hang down at the right edge, over the end of the
/// first screen's "Remote ID" row. iOS keeps that column free (84 points folded);
/// RustDesk's page doesn't. It is never wider than 600 points and in the middle
/// (kMobilePageConstraints), so unfolded on its side the arrow is clear of it.
/// Folded on its side the column is free for the camera, which is at the bottom:
/// nothing covers the arrow (seen in the simulator with 128, two arrows then).
bool duoClockOverArrow(MediaQueryData mq) =>
    !duoOnPad &&
    !duoRegularPhone(mq.size) &&
    mq.size.height > mq.size.width &&
    mq.viewPadding.right > 40 + max(0.0, (mq.size.width - 600) / 2);

/// From a session: the same computer, signed in with the session's own token.
Future<void> duoSwitchToRemote() async {
  final id = gFFI.id;
  final token = bind.sessionGetConnToken(sessionId: gFFI.sessionId);
  closeConnection();
  final home = globalKey.currentContext;
  if (home != null && home.mounted) {
    await duoOpenRemote(home, id, connToken: token);
  }
}

// ---------------------------------------------------------------- the page

enum DuoRemotePanel { arrows, numbers, laptop, iPhone }

class DuoRemotePage extends StatefulWidget {
  final DuoRemoteLink link;

  /// UI preview: comes up with this one.
  final DuoRemotePanel? panel;

  /// Touches do nothing for now, but for [DuoRemoteLink.bar].
  final bool shut;
  const DuoRemotePage(
      {super.key, required this.link, this.panel, this.shut = false});

  @override
  State<DuoRemotePage> createState() => _DuoRemotePageState();
}

class _DuoRemotePageState extends State<DuoRemotePage>
    with WidgetsBindingObserver {
  static const _ones = 200; // enough to delete into
  static const double _row = 44, _gap = 6;

  final _awake = UniqueKey();
  final _field = TextEditingController();
  final _focus = FocusNode();
  late final _sink = link.sink(), _low = link.sink();
  String _typed = '';
  DuoRemotePanel? _panel;
  bool _open = false, _laptop = duoLaptopOn, _keyboardSeen = false;
  late final List<Object?> _hooks; // of the page we are on, if any

  DuoRemoteLink get link => widget.link;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WakelockManager.enable(_awake);
    _hooks = [
      DuoKeyboardHooks.open,
      DuoKeyboardHooks.close,
      DuoKeyboardHooks.isOpen,
      DuoKeyboardHooks.startOver
    ];
    DuoKeyboardHooks.open = () {
      // Not in the place of other keys.
      if (link.isMonitor && (!link.opensKeyboard || _panel != null)) return;
      _show(DuoRemotePanel.iPhone);
    };
    if (link.isMonitor && duoPreviewOptions.contains('settings')) {
      Timer(const Duration(seconds: 5), () {
        if (mounted) _settings();
      });
    }
    DuoKeyboardHooks.close = () {
      if (_panel == DuoRemotePanel.iPhone) _show(null);
    };
    DuoKeyboardHooks.isOpen = () => _panel == DuoRemotePanel.iPhone;
    DuoKeyboardHooks.startOver = _startOver;
    duoWatchStatus(); // says when the phone is half folded
    duoLaptop.addListener(_folded);
    _open = duoPhoneOpen;
    _panel = _open ? DuoRemotePanel.laptop : null;
    link.start();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && widget.panel != null) _show(widget.panel);
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    duoLaptop.removeListener(_folded);
    DuoKeyboardHooks.open = _hooks[0] as VoidCallback?;
    DuoKeyboardHooks.close = _hooks[1] as VoidCallback?;
    DuoKeyboardHooks.isOpen = _hooks[2] as bool Function()?;
    DuoKeyboardHooks.startOver = _hooks[3] as VoidCallback?;
    _letGo();
    link.stop();
    WakelockManager.disable(_awake);
    _field.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) link.poke();
  }

  @override
  void didChangeMetrics() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      duoLaptopCheck();
      final open = duoPhoneOpen;
      if (open != _open) {
        _open = open;
        if (open && _panel == null) _show(DuoRemotePanel.laptop);
        if (!open && _panel == DuoRemotePanel.laptop) _show(null);
      }
      // Put away with iOS's own button.
      if (_panel == DuoRemotePanel.iPhone) {
        final up = View.of(context).viewInsets.bottom > 0;
        if (_keyboardSeen && !up) return _show(null);
        _keyboardSeen |= up;
      }
      setState(() {});
    });
  }

  void _folded() {
    if (!mounted) return;
    final begins = duoLaptopOn && !_laptop;
    _laptop = duoLaptopOn;
    if (begins) {
      // Laptop mode puts keyboards away right after it has told us. Its own keys
      // come for the iPhone's; a keypad stays.
      if (_panel == DuoRemotePanel.iPhone) _show(DuoRemotePanel.laptop);
      scheduleMicrotask(() {
        if (mounted) duoKeypad.value = _keypad(_panel);
      });
    }
    setState(() {});
  }

  static DuoKeypad? _keypad(DuoRemotePanel? p) => switch (p) {
        DuoRemotePanel.arrows => DuoKeypad.arrows,
        DuoRemotePanel.numbers => DuoKeypad.numbers,
        _ => null,
      };

  // -------------------------------------------------------------- panels

  void _letGo() {
    duoMods.letGo(gFFI);
    duoLaptopKeys.reset();
    gFFI.inputModel.resetModifiers();
  }

  void _show(DuoRemotePanel? p) {
    if (!mounted || p == _panel) return;
    final typing = _panel == DuoRemotePanel.iPhone;
    // Its modifiers go with laptop mode's keyboard, and ours with the row.
    if (p == DuoRemotePanel.laptop || _panel == DuoRemotePanel.laptop) _letGo();
    setState(() => _panel = p);
    duoKeypad.value = _keypad(p);
    if (p == DuoRemotePanel.iPhone) {
      _keyboardSeen = false;
      _startOver();
      _focus.requestFocus();
      SystemChannels.textInput.invokeMethod('TextInput.show');
    } else {
      _focus.unfocus();
      if (typing) link.fieldClosed();
    }
  }

  // -------------------------------------------------------------- typing

  void _startOver() {
    if (!mounted || _field.value.isComposingRangeValid) return;
    _typed = '1' * _ones;
    _field.value = TextEditingValue(
        text: _typed, selection: TextSelection.collapsed(offset: _ones));
  }

  void _changed(String now) {
    // Chinese and the like: only once it is a word.
    if (_field.value.isComposingRangeValid) return;
    final (gone, text) = duoTypedChange(_typed, now);
    _typed = now;
    for (var i = 0; i < gone; i++) {
      duoInputKey(gFFI, 'VK_BACK');
    }
    link.type(text);
    if (gone > 0 || text.isNotEmpty) duoKeyTyped();
    duoMods.typed(gFFI);
    if (now.length < _ones ~/ 2 || now.length > _ones * 10) _startOver();
  }

  // -------------------------------------------------------------- the screen

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final view = MediaQueryData.fromView(View.of(context));
    final typing = _panel == DuoRemotePanel.iPhone;
    final edge = max(12.0, view.viewPadding.bottom);
    // A regular iPhone on its side: the keypad beside the trackpad.
    final wide = duoWidePhone(mq.size);
    final keypad =
        _panel == DuoRemotePanel.arrows || _panel == DuoRemotePanel.numbers;
    final beside = wide && keypad ? mq.size.width * 0.42 : 0.0;
    final below = switch (_panel) {
      null => edge,
      _ when beside > 0 => edge,
      DuoRemotePanel.arrows ||
      DuoRemotePanel.numbers =>
        duoKeypadHeight(context),
      DuoRemotePanel.laptop => edge + 244,
      DuoRemotePanel.iPhone => max(edge, view.viewInsets.bottom + 6),
    };
    // iOS's keyboard takes nearly all of the lower half.
    final fold = duoHalfFolded && !typing ? duoLaptop.value : null;
    // The closed phone on its side, or with a keyboard up, has no room to spare.
    final tight = mq.size.height < 500;
    // Nor has the open one, on its side or half folded, once there are keys below.
    final low = mq.size.height < 700 || duoHalfFolded;
    final bars = _bars(
        short: tight || (_panel != null && low), one: wide && beside == 0);
    final small = tight || duoHalfFolded;
    final bar = small ? null : link.bar(small: false);
    final head = typing && !_open || tight && _panel != null
        ? SizedBox(height: max(view.viewPadding.top, 6))
        : Column(mainAxisSize: MainAxisSize.min, children: [
            _head(view.viewPadding.top, small ? link.bar(small: true) : null),
            if (bar != null)
              Padding(padding: const EdgeInsets.only(bottom: _gap), child: bar),
          ]);

    final Widget body;
    if (fold != null) {
      // The trackpad on the upper half; keys, and another one, on the lower.
      body = Column(children: [
        SizedBox(
            height: fold.top,
            child: Column(children: [head, Expanded(child: _pad(_sink))])),
        SizedBox(height: fold.bottom - fold.top),
        ...bars,
        if (_panel == DuoRemotePanel.laptop)
          SizedBox(height: 236, child: _shut(DuoLaptopKeyboard(ffi: gFFI))),
        if (_panel == DuoRemotePanel.laptop) const SizedBox(height: _gap),
        Expanded(
          child: LayoutBuilder(
              // Over the number pad only a strip would be left of it.
              builder: (_, box) =>
                  box.maxHeight < 80 ? const SizedBox() : _pad(_low)),
        ),
        SizedBox(height: _panel == DuoRemotePanel.laptop ? edge : below),
      ]);
    } else {
      body = Column(children: [
        head,
        Expanded(child: _pad(_sink)),
        const SizedBox(height: _gap),
        ...bars,
        if (_panel == DuoRemotePanel.laptop)
          SizedBox(
              height: below,
              child: Padding(
                  padding: EdgeInsets.only(bottom: edge),
                  child: _shut(DuoLaptopKeyboard(ffi: gFFI))))
        else
          SizedBox(height: below),
      ]);
    }
    return PopScope(
      canPop: false, // a finger from the left edge is for the trackpad
      child: Scaffold(
        backgroundColor: Colors.black,
        resizeToAvoidBottomInset: false,
        body: Stack(children: [
          Positioned(
              left: 0, top: 0, width: 1, height: 1, child: _hiddenField()),
          Positioned.fill(
            left: max(8, view.viewPadding.left),
            right: max(8, view.viewPadding.right + beside),
            child: body,
          ),
          Positioned(
              left: beside > 0
                  ? mq.size.width - view.viewPadding.right - beside
                  : 0,
              right: beside > 0 ? view.viewPadding.right : 0,
              bottom: 0,
              child: _shut(DuoKeypadLayer(ffi: gFFI, sink: _low))),
        ]),
      ),
    );
  }

  Widget _hiddenField() => Opacity(
        opacity: 0,
        child: IgnorePointer(
          child: ExcludeSemantics(
            child: TextField(
              controller: _field,
              focusNode: _focus,
              maxLines: null,
              autocorrect: false,
              smartQuotesType: SmartQuotesType.disabled,
              smartDashesType: SmartDashesType.disabled,
              keyboardType: TextInputType.multiline,
              textInputAction: TextInputAction.newline,
              inputFormatters: [DuoAtEnd()],
              onChanged: _changed,
            ),
          ),
        ),
      );

  Widget _shut(Widget child) =>
      AbsorbPointer(absorbing: widget.shut, child: child);

  Widget _head(double top, Widget? bar) => Padding(
        padding: EdgeInsets.only(top: max(top, 6), bottom: _gap),
        child: SizedBox(
          height: _row,
          child: Row(children: [
            _shut(_RemoteKey(
                label: 'Disconnect',
                icon: const Icon(Icons.close),
                width: 52,
                onTap: closeConnection)),
            Expanded(
              child: ListenableBuilder(
                listenable: Listenable.merge([link, gFFI.ffiModel]),
                builder: (_, __) => _Name(link: link),
              ),
            ),
            if (bar != null) ...[bar, const SizedBox(width: 5)],
            _shut(_RemoteKey(
                label: 'Remote settings',
                icon: const Icon(Icons.tune),
                width: 52,
                onTap: () => _settings())),
          ]),
        ),
      );

  Widget _pad(DuoGestureSink sink) => _shut(ClipRRect(
        borderRadius: BorderRadius.circular(18),
        child: Container(
          width: double.infinity,
          foregroundDecoration: BoxDecoration(
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: Colors.white12)),
          color: const Color(0xFF17181C),
          child: Stack(fit: StackFit.expand, children: [
            DuoGestureRegion(
                ffi: gFFI,
                sink: sink,
                trackpad: true,
                child: const SizedBox.expand()),
            if (identical(sink, _sink))
              ListenableBuilder(
                  listenable: link, builder: (_, __) => _Problem(link: link)),
          ]),
        ),
      ));

  List<Widget> _tools() => [
        _RemoteKey(
            label: 'Mission Control',
            icon: const Icon(Icons.view_quilt_outlined),
            onTap: link.missionControl),
        _RemoteKey(
            label: 'Search',
            icon: const Icon(Icons.search),
            onTap: link.search),
        _RemoteKey(
            label: 'Paste',
            icon: const DuoSvgIcon(DuoSvg.paste, width: 21),
            onTap: () => duoPaste(gFFI)),
        ListenableBuilder(
          listenable: DuoMic.instance,
          builder: (_, __) => _RemoteKey(
              label: 'Microphone',
              icon: DuoMic.instance.on
                  ? const Icon(Icons.mic, color: kDuoMicOn)
                  : const Icon(Icons.mic_none),
              on: DuoMic.instance.on,
              onTap: link.toggleMic),
        ),
        for (final p in DuoRemotePanel.values)
          if (p != DuoRemotePanel.laptop || _open)
            _RemoteKey(
                label: switch (p) {
                  DuoRemotePanel.arrows => 'Arrow keys',
                  DuoRemotePanel.numbers => 'Number pad',
                  DuoRemotePanel.laptop => 'Mac keyboard',
                  DuoRemotePanel.iPhone => '$duoDeviceWord keyboard',
                },
                icon: switch (p) {
                  DuoRemotePanel.arrows => duoKeypadIcon(DuoKeypad.arrows),
                  DuoRemotePanel.numbers => duoKeypadIcon(DuoKeypad.numbers),
                  DuoRemotePanel.laptop => const Icon(Icons.laptop_mac),
                  DuoRemotePanel.iPhone => const Icon(Icons.keyboard_outlined),
                },
                on: _panel == p,
                onTap: () => _show(_panel == p ? null : p)),
      ];

  List<Widget> _mods() => [
        _RemoteKey(label: 'Escape', text: 'esc', onTap: () => duoEsc(gFFI)),
        _RemoteKey(
            label: 'Tab',
            icon: const Icon(Icons.keyboard_tab),
            repeat: true,
            onTap: () => duoTab(gFFI)),
        for (final (m, label, icon) in const [
          (DuoMod.shift, 'Shift', null),
          (DuoMod.ctrl, 'Control', Icons.keyboard_control_key),
          (DuoMod.alt, 'Option', Icons.keyboard_option_key),
          (DuoMod.cmd, 'Command', Icons.keyboard_command_key),
        ])
          _RemoteKey(
              label: label,
              text: icon == null ? '⇧' : null,
              icon: icon == null ? null : Icon(icon),
              on: duoMods.on(m),
              onPress: (down) => duoMods.press(gFFI, m, down),
              onTap: () => duoMods.toggle(gFFI, m)),
        _RemoteKey(
            label: 'Return',
            icon: const Icon(Icons.keyboard_return),
            onTap: () => duoSend(gFFI, 'VK_RETURN')),
      ];

  /// [one]: all in one row, on a phone that is wide and low.
  List<Widget> _bars({required bool short, bool one = false}) => one
      ? [
          ListenableBuilder(
              listenable: duoMods,
              builder: (_, __) => _line([..._mods(), ..._tools()]))
        ]
      : [
          _line(_tools()),
          if (!short && link.hasMedia)
            _line([
              for (final (key, label, icon, repeat) in const [
                ('previous', 'Previous', Icons.fast_rewind, false),
                ('play', 'Play or pause', Icons.play_arrow, false),
                ('next', 'Next', Icons.fast_forward, false),
                ('mute', 'Mute', Icons.volume_off, false),
                ('volume-down', 'Volume down', Icons.volume_down, true),
                ('volume-up', 'Volume up', Icons.volume_up, true),
              ])
                _RemoteKey(
                    label: label,
                    icon: Icon(icon),
                    repeat: repeat,
                    onTap: () => link.media(key)),
            ]),
          // Laptop mode's keyboard has these itself.
          if (_panel != DuoRemotePanel.laptop)
            ListenableBuilder(
              listenable: duoMods,
              builder: (_, __) => _line(_mods()),
            ),
        ];

  Widget _line(List<Widget> keys) => _shut(Padding(
        padding: const EdgeInsets.only(bottom: _gap),
        child: SizedBox(
          height: _row - 2,
          child: Row(children: [
            for (final (i, k) in keys.indexed) ...[
              if (i > 0) const SizedBox(width: 5),
              Expanded(child: k),
            ]
          ]),
        ),
      ));

  Future<void> _settings() async {
    if (_panel == DuoRemotePanel.iPhone) _show(null);
    await showDuoSheet(
      context,
      link.isMonitor ? 'Trackpad' : 'Remote',
      _RemoteSettings(
          desktop: link.directPort != null || link.isMonitor
              ? null
              : () async {
                  final id = link.id;
                  closeConnection();
                  await duoLastSessionClosed();
                  final home = globalKey.currentContext;
                  if (home != null && home.mounted) connect(home, id);
                }),
    );
    DuoGestureSettings.save();
  }
}

// ---------------------------------------------------------------- parts

/// The computer's name, with a dot that is green while it listens.
class _Name extends StatelessWidget {
  final DuoRemoteLink link;
  const _Name({required this.link});

  @override
  Widget build(BuildContext context) {
    final alias = link.directPort != null
        ? 'This Mac'
        : bind.mainGetPeerOptionSync(id: link.id, key: 'alias');
    final host = gFFI.ffiModel.pi.hostname;
    final ready = link.state == DuoRemoteState.ready;
    return Row(mainAxisAlignment: MainAxisAlignment.center, children: [
      Container(
        width: 9,
        height: 9,
        decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: ready && !link.locked
                ? const Color(0xFF30D158)
                : const Color(0xFFFF9F0A)),
      ),
      const SizedBox(width: 8),
      Flexible(
        child: Text(
            alias.isNotEmpty
                ? alias
                : host.isNotEmpty
                    ? host
                    : formatID(link.id),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
                color: Colors.white,
                fontSize: 17,
                fontWeight: FontWeight.w600)),
      ),
    ]);
  }
}

/// Why nothing happens yet, on the trackpad.
class _Problem extends StatelessWidget {
  final DuoRemoteLink link;
  const _Problem({required this.link});

  @override
  Widget build(BuildContext context) {
    final text = switch (link.state) {
      DuoRemoteState.ready => link.locked
          ? 'The Mac is locked. Unlock it with its own keyboard, '
              'or with Remote Desktop.'
          : null,
      DuoRemoteState.connecting => 'Connecting…',
      _ => link.problem,
    };
    if (text == null) return const SizedBox.shrink();
    final again = link.state == DuoRemoteState.failed ||
        link.state == DuoRemoteState.helper;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(text,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white70, fontSize: 17)),
          if (again)
            TextButton(onPressed: link.poke, child: const Text('Try again')),
        ]),
      ),
    );
  }
}

class _RemoteKey extends StatefulWidget {
  final String label;
  final String? text;
  final Widget? icon;
  final double? width;
  final bool on, repeat;
  final VoidCallback onTap;

  /// Instead of [onTap] for a finger: down, and up again.
  final void Function(bool down)? onPress;
  const _RemoteKey(
      {required this.label,
      required this.onTap,
      this.text,
      this.icon,
      this.width,
      this.on = false,
      this.repeat = false,
      this.onPress});

  @override
  State<_RemoteKey> createState() => _RemoteKeyState();
}

class _RemoteKeyState extends State<_RemoteKey> {
  int? _finger;
  Timer? _repeat;

  void _start(PointerDownEvent e) {
    if (_finger != null) return;
    setState(() => _finger = e.pointer);
    if (widget.onPress != null) return widget.onPress!(true);
    HapticFeedback.lightImpact();
    if (!widget.repeat) return;
    widget.onTap();
    _repeat = Timer(const Duration(milliseconds: 400), () {
      _repeat = Timer.periodic(
          const Duration(milliseconds: 90), (_) => widget.onTap());
    });
  }

  void _end(PointerEvent e, {bool tap = true}) {
    if (e.pointer != _finger) return;
    _repeat?.cancel();
    setState(() => _finger = null);
    if (widget.onPress != null) return widget.onPress!(false);
    if (!tap || widget.repeat) return;
    // Slid off the key: changed their mind.
    final box = context.findRenderObject() as RenderBox;
    if ((Offset.zero & box.size).inflate(12).contains(e.localPosition)) {
      widget.onTap();
    }
  }

  @override
  void dispose() {
    _repeat?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final down = _finger != null;
    final ink = widget.on ? Colors.black : Colors.white;
    return Semantics(
      label: widget.label,
      button: true,
      selected: widget.on,
      excludeSemantics: true,
      onTap: widget.onTap,
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: _start,
        onPointerUp: _end,
        onPointerCancel: (e) => _end(e, tap: false),
        child: AnimatedContainer(
          duration: Duration(milliseconds: down ? 0 : 120),
          width: widget.width,
          alignment: Alignment.center,
          decoration: BoxDecoration(
              color: widget.on
                  ? Colors.white
                  : down
                      ? const Color(0xFF5A5D66)
                      : kDuoKeyColor,
              borderRadius: BorderRadius.circular(9)),
          child: IconTheme(
            data: IconThemeData(color: ink, size: 21),
            child: widget.icon ??
                Text(widget.text ?? '',
                    textScaler: TextScaler.noScaling,
                    style: TextStyle(color: ink, fontSize: 16)),
          ),
        ),
      ),
    );
  }
}

class _RemoteSettings extends StatefulWidget {
  final VoidCallback? desktop;
  const _RemoteSettings({required this.desktop});

  @override
  State<_RemoteSettings> createState() => _RemoteSettingsState();
}

class _RemoteSettingsState extends State<_RemoteSettings> {
  Widget _speed(String t, double v, void Function(double) set) => DuoStepper(
      title: t,
      value: v.toStringAsFixed(2),
      onStep: (n) =>
          setState(() => set(((v * 20).round() + n).clamp(4, 80) / 20)));

  @override
  Widget build(BuildContext context) =>
      Column(mainAxisSize: MainAxisSize.min, children: [
        _speed('Pointer speed', DuoGestureSettings.tracking,
            (v) => DuoGestureSettings.tracking = v),
        _speed('Scrolling speed', DuoGestureSettings.scrolling,
            (v) => DuoGestureSettings.scrolling = v),
        SwitchListTile.adaptive(
          contentPadding: const EdgeInsets.symmetric(horizontal: 20),
          title: const Text('Natural scrolling',
              style: TextStyle(color: Colors.white, fontSize: 17)),
          value: DuoGestureSettings.natural,
          onChanged: (v) => setState(() => DuoGestureSettings.natural = v),
        ),
        const DuoShowTouchesSwitch(),
        if (widget.desktop != null)
          ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 20),
            leading:
                const Icon(Icons.desktop_mac_outlined, color: Colors.white),
            title: const Text('Switch to Remote Desktop',
                style: TextStyle(color: Colors.white, fontSize: 17)),
            onTap: widget.desktop,
          ),
      ]);
}
