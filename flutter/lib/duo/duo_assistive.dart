// DuoDesk: AssistiveTouch only while a mouse needs it (the owner, 2026-12-28).
//
// An iPhone passes a mouse on to apps only while AssistiveTouch is on, and then
// its round button stays on the screen when no mouse is there. No app may switch
// it, but a shortcut can, and an app may run a shortcut. So the user adds ours
// once, and DuoDesk runs it: on for a mouse at a monitor, off afterwards.
//
// Running it puts the Shortcuts app in front for a moment, and iOS may take the
// monitor away meanwhile and give it back. Nothing is decided during that, and
// what was switched on once isn't again. Nobody can ask iOS whether it is on; a
// mouse that moves is the only sign.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/duo/duo_pad.dart';
import 'package:flutter_hbb/models/platform_model.dart';

/// the owner's shortcut: AssistiveTouch off if its input contains "off", else on.
/// Empty: none of this is offered.
const _link =
    'https://www.icloud.com/shortcuts/example';
const _name = 'DuoDesk Mouse';

String duoAssistiveUrl(bool on) {
  final word = on ? 'on' : 'off';
  String back(String how) =>
      Uri.encodeComponent('duodesk://assistive?did=$word&how=$how');
  return 'shortcuts://x-callback-url/run-shortcut'
      '?name=${Uri.encodeComponent(_name)}&input=text&text=$word'
      '&x-success=${back('done')}&x-cancel=${back('cancel')}'
      '&x-error=${back('error')}';
}

class DuoAssistive extends ChangeNotifier with WidgetsBindingObserver {
  static final DuoAssistive instance = DuoAssistive(link: _link);
  DuoAssistive({required this.link});
  final String link;

  static const _channel = MethodChannel('duo/monitor');
  static const _mode = 'duo-assistive', _left = 'duo-assistive-on';

  static const wait = Duration(seconds: 1);

  /// After unplugging: the desktop comes back to the phone first.
  static const unplugged = Duration(seconds: 6);

  /// The monitor is still there: the mouse may only be asleep.
  static const mouseGone = Duration(minutes: 5);

  /// After Shortcuts: iOS makes the monitor's scene again.
  static const settle = Duration(seconds: 4);

  /// It isn't back by then: this much longer, or "off" would come too early.
  static const slow = Duration(seconds: 20);

  bool _loaded = false;
  bool _auto = false;

  /// We switched it on, so it is ours to switch off. Kept, in case iOS ends the
  /// app before that.
  bool _on = false;

  /// The shortcut didn't work: not again by itself, that would go round.
  bool failed = false;

  bool _monitor = false, _mouse = false, _works = false;
  bool _front = true;
  bool? _running;
  bool _quiet = false;
  Timer? _timer, _lost, _still;
  (bool, Duration)? _planned;

  /// An iPad passes a mouse on without AssistiveTouch.
  bool get offered => link.isNotEmpty && !duoOnPad;

  /// The user wants DuoDesk to switch it.
  bool get auto => offered && _auto;

  /// The shortcut is on its way.
  bool get busy => _running != null;

  /// Switched on: now the mouse only has to move.
  bool get isOn => auto && _on && !busy;

  void _load() {
    if (_loaded) return;
    _loaded = true;
    _auto = bind.mainGetLocalOption(key: _mode) == 'auto';
    _on = bind.mainGetLocalOption(key: _left) == 'Y';
    WidgetsBinding.instance.addObserver(this);
  }

  void _setOn(bool on) {
    _on = on;
    bind.mainSetLocalOption(key: _left, value: on ? 'Y' : '');
  }

  /// False: the user has AssistiveTouch on for themselves, so it stays as it is.
  void choose(bool auto) {
    _load();
    _auto = auto;
    failed = false;
    bind.mainSetLocalOption(key: _mode, value: auto ? 'auto' : 'keep');
    if (!auto) _setOn(false);
    _plan();
    notifyListeners();
  }

  /// What is plugged in and paired. [works]: the mouse has moved.
  void heard({bool monitor = false, bool mouse = false, bool works = false}) {
    _load();
    _monitor = monitor;
    _mouse = mouse;
    _works = works;
    _plan();
  }

  void _cancel() {
    _timer?.cancel();
    _timer = null;
    _planned = null;
  }

  void _plan() {
    if (!auto || failed || !_front || _quiet || _running != null) {
      return _cancel();
    }
    final needed = _monitor && _mouse;
    final (bool, Duration)? next = needed
        ? (_on || _works ? null : (true, wait))
        : (_on ? (false, _monitor ? mouseGone : unplugged) : null);
    if (next == _planned) return;
    _cancel();
    if (next == null) return;
    _planned = next;
    _timer = Timer(next.$2, () {
      _planned = null;
      run(next.$1);
    });
  }

  /// Also from a button, when it didn't happen by itself.
  Future<void> run(bool on) async {
    if (_running != null) return;
    _load();
    _cancel();
    failed = false;
    _running = on;
    if (on) _setOn(true);
    notifyListeners();
    bool opened = false;
    try {
      opened = await _channel.invokeMethod('open', duoAssistiveUrl(on)) == true;
    } catch (e) {
      debugPrint('Duo assistive: $e');
    }
    if (_running == null) return; // answered already
    if (!opened) return _ended(false);
    // Shortcuts never came to the front, or never answered.
    if (_front) _expect(const Duration(seconds: 15));
  }

  void _expect(Duration d) {
    _lost?.cancel();
    _lost = Timer(d, () {
      if (_front) _ended(false);
    });
  }

  /// The shortcut's answer, "duodesk://assistive?did=on&how=done".
  void answered(String url) {
    final u = Uri.tryParse(url);
    if (u == null || u.host != 'assistive' || _running == null) return;
    if (u.queryParameters['did'] != (_running! ? 'on' : 'off')) return;
    _ended(u.queryParameters['how'] == 'done');
  }

  void _ended(bool ok) {
    final on = _running;
    if (on == null) return;
    _running = null;
    _lost?.cancel();
    failed = !ok;
    // Off that failed is still on, and tried again in the next session.
    if (on != ok) _setOn(!ok && !on);
    _quiet = true;
    _still?.cancel();
    void decide() {
      _quiet = false;
      _plan();
    }

    _still = Timer(settle, () {
      if (on && !_monitor) {
        _still = Timer(slow, decide);
      } else {
        decide();
      }
    });
    if (!ok) {
      showToast('The shortcut "$_name" didn\'t run. '
          'AssistiveTouch is as it was.');
    }
    notifyListeners();
  }

  /// A new session: what failed may work now.
  void again() {
    _load();
    failed = false;
    _plan();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final front = state == AppLifecycleState.resumed;
    if (front == _front) return;
    _front = front;
    if (_running != null) {
      // Its answer comes with the return, or not at all.
      front ? _expect(const Duration(seconds: 3)) : _lost?.cancel();
      return;
    }
    _plan();
  }

  Future<void> openLink() async {
    try {
      if (await _channel.invokeMethod('open', link) == true) return;
    } catch (e) {
      debugPrint('Duo assistive: $e');
    }
    showToast('The Shortcuts app didn\'t open');
  }

  @override
  void dispose() {
    if (_loaded) WidgetsBinding.instance.removeObserver(this);
    _cancel();
    _lost?.cancel();
    _still?.cancel();
    super.dispose();
  }
}

// ---------------------------------------------------------------- the pop-up

const _blue = Color(0xFF0A84FF);

/// Asks once, before the shortcut is added. [settings] opens AssistiveTouch's
/// page in the iPhone's Settings.
Future<void> showDuoAssistiveSetup(BuildContext context,
        {required VoidCallback settings, DuoAssistive? assistive}) =>
    showDialog(
        context: context,
        builder: (_) => _Setup(assistive ?? DuoAssistive.instance, settings));

class _Setup extends StatefulWidget {
  final DuoAssistive assistive;
  final VoidCallback settings;
  const _Setup(this.assistive, this.settings);

  @override
  State<_Setup> createState() => _SetupState();
}

class _SetupState extends State<_Setup> {
  bool _adding = false;

  Widget _button(String text, VoidCallback onPressed, {bool main = false}) =>
      Padding(
        padding: const EdgeInsets.only(top: 10),
        child: SizedBox(
          width: double.infinity,
          child: TextButton(
            style: TextButton.styleFrom(
                foregroundColor: Colors.white,
                backgroundColor: main ? _blue : const Color(0xFF3A3A3C),
                minimumSize: const Size(0, 50),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14))),
            onPressed: onPressed,
            child: Text(text,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 17)),
          ),
        ),
      );

  Widget _text(String text) => Text(text,
      style: const TextStyle(color: Colors.white70, fontSize: 16, height: 1.3));

  @override
  Widget build(BuildContext context) {
    void done(bool auto) {
      widget.assistive.choose(auto);
      Navigator.of(context).pop();
    }

    return AlertDialog(
      backgroundColor: const Color(0xFF1C1C1E),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
      title: Text(_adding ? 'Add the shortcut' : 'Do you use AssistiveTouch?',
          style: const TextStyle(color: Colors.white, fontSize: 20)),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: _adding
              ? [
                  _text('1. Add "$_name" to your shortcuts, then come back '
                      'here.'),
                  _button('Add shortcut', widget.assistive.openLink,
                      main: true),
                  const SizedBox(height: 18),
                  _text('2. Turn off Always Show Menu, so that the round '
                      'button stays away while the mouse is connected.'),
                  _button('Open AssistiveTouch settings', widget.settings),
                  const SizedBox(height: 18),
                  _button('Done', () => done(true), main: true),
                ]
              : [
                  _text('Your iPhone needs AssistiveTouch on for a mouse to '
                      'work. DuoDesk can turn it on when you connect a mouse '
                      'and a monitor, and off again afterwards.'),
                  const SizedBox(height: 8),
                  _button('No, turn it on and off for me',
                      () => setState(() => _adding = true),
                      main: true),
                  _button('Yes, never turn it off', () => done(false)),
                ],
        ),
      ),
    );
  }
}

/// The same choice later, in the monitor's settings.
class DuoAssistiveSwitch extends StatelessWidget {
  final VoidCallback settings;
  final DuoAssistive? assistive;
  const DuoAssistiveSwitch({super.key, required this.settings, this.assistive});

  @override
  Widget build(BuildContext context) {
    final a = assistive ?? DuoAssistive.instance;
    return ListenableBuilder(
      listenable: a,
      builder: (context, _) => !a.offered
          ? const SizedBox.shrink()
          : SwitchListTile(
              contentPadding: const EdgeInsets.fromLTRB(20, 10, 16, 0),
              activeColor: Colors.white,
              activeTrackColor: const Color(0xFF30D158),
              title: const Text('Automatic AssistiveTouch',
                  style: TextStyle(color: Colors.white, fontSize: 17)),
              subtitle: const Text(
                  'On while a mouse is connected, off afterwards. Leave this '
                  'off if you use AssistiveTouch yourself.',
                  style: TextStyle(color: Colors.white54, fontSize: 15)),
              value: a.auto,
              onChanged: (on) => on
                  ? showDuoAssistiveSetup(context,
                      settings: settings, assistive: assistive)
                  : a.choose(false),
            ),
    );
  }
}
