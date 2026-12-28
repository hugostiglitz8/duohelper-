// DuoDesk: an app that was told to quit, or a window told to close, may ask
// something first ("Do you want to save the changes?"). That comes up here with
// the computer's own buttons, instead of the app popping up again in the switcher
// a moment later (the owner, 2026-12-25). DuoDisplay reads the question and presses
// the button (feature "asks").
//
// Where to save is for the computer's own panel: "Save" shows the app then.

import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart' show globalKey;
import 'package:flutter_hbb/duo/duo_library.dart';
import 'package:flutter_hbb/duo/duo_preview.dart' show duoUiPreview;

class DuoAsk {
  final String app, name;
  final List<String> text, buttons;

  /// There is something to fill in: a name, a folder.
  final bool form;
  const DuoAsk(this.app, this.name, this.text, this.buttons,
      {this.form = false});

  factory DuoAsk.of(Map<String, dynamic> m) => DuoAsk(
      m['app'] as String,
      m['name'] as String,
      (m['text'] as List).cast<String>(),
      (m['buttons'] as List).cast<String>(),
      form: m['form'] == true);

  static bool cancels(String b) => b == 'Cancel';
  static bool loses(String b) =>
      b == 'Delete' || b.startsWith("Don") || b.startsWith('Discard');

  /// Not to be pressed unseen.
  bool shows(String b) => form && !cancels(b) && !loses(b);

  /// As in an iPhone's list: what keeps the work first, Cancel last.
  List<String> get inOrder => [
        ...buttons.where((b) => !cancels(b) && !loses(b)),
        ...buttons.where(loses),
        ...buttons.where(cancels),
      ];
}

class DuoAsks {
  static final DuoAsks instance = DuoAsks._();
  DuoAsks._();

  DuoAsk? _now;
  final Set<String> _busy = {};

  /// It is being asked, or the answer is on its way.
  bool waitsFor(String app) => _busy.contains(app);

  /// Its app comes to the front, for "Save".
  void Function(String app)? onShow;

  void reset() {
    _busy.clear();
    _dismiss();
  }

  void _dismiss() {
    if (_now == null) return;
    _now = null;
    final nav = globalKey.currentState;
    if (_route != null && nav != null) nav.removeRoute(_route!);
    _route = null;
  }

  Route<String>? _route;

  bool handle(Map<String, dynamic> m) {
    if (m['type'] != 'asks') return false;
    if (m['done'] == true) {
      _busy.remove(m['app']);
      if (_now?.app == m['app']) _dismiss(); // answered on the computer
      return true;
    }
    if (duoUiPreview && globalKey.currentContext == null) return true;
    ask(DuoAsk.of(m));
    return true;
  }

  Future<void> ask(DuoAsk a) async {
    final nav = globalKey.currentState;
    if (nav == null) return;
    _dismiss();
    _busy.add(a.app);
    _now = a;
    HapticFeedback.mediumImpact();
    duoCover(true);
    final route = _route = CupertinoDialogRoute<String>(
        context: nav.context,
        barrierDismissible: false,
        // Its icon bounces in the Dock meanwhile: not to be seen (the owner).
        barrierColor: const Color(0xE00B0C0E),
        builder: (c) => DuoAskBox(a, (b) => Navigator.of(c).pop(b)));
    final got = await nav.push(route);
    duoCover(false);
    if (!identical(_now, a)) return;
    _now = _route = null;
    if (got == null) return;
    if (a.shows(got)) {
      _busy.remove(a.app);
      DuoLibrary.instance.send?.call({'cmd': 'open', 'id': a.app});
      onShow?.call(a.app);
    } else {
      DuoLibrary.instance.send
          ?.call({'cmd': 'answer', 'app': a.app, 'button': got});
    }
  }
}

class DuoAskBox extends StatelessWidget {
  final DuoAsk ask;
  final void Function(String button) press;
  const DuoAskBox(this.ask, this.press, {super.key});

  @override
  Widget build(BuildContext context) => CupertinoTheme(
        data: const CupertinoThemeData(brightness: Brightness.dark),
        child: CupertinoAlertDialog(
          title: Text(ask.text.isEmpty ? ask.name : ask.text.first),
          content: Text([
            if (ask.text.isNotEmpty) ask.name,
            ...ask.text.skip(1),
          ].join('\n')),
          actions: [
            for (final b in ask.inOrder)
              CupertinoDialogAction(
                  isDefaultAction: b == ask.inOrder.first,
                  isDestructiveAction: DuoAsk.loses(b),
                  onPressed: () => press(b),
                  child: Text(ask.shows(b) && !b.endsWith('…') ? '$b…' : b)),
          ],
        ),
      );
}
