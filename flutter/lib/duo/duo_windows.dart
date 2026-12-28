// DuoDesk: the computer's open windows.
//
// One card each in the app switcher (duo_cards.dart). DuoDisplay lists them
// when asked (feature "windows"), the one used last first. Helpers without it:
// one card per app, as before.
//
// Those of the app in front (feature "front-windows", sent whenever they
// change) are behind the rail's windows button (duo_windows_button.dart).

import 'dart:async';
import 'dart:convert';

import 'dart:ui' show Rect;

import 'package:flutter/foundation.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/duo/duo_apps.dart';
import 'package:flutter_hbb/duo/duo_dock.dart';
import 'package:flutter_hbb/duo/duo_frame.dart';
import 'package:flutter_hbb/duo/duo_library.dart';
import 'package:flutter_hbb/duo/duo_lights.dart' show DuoMove;
import 'package:flutter_hbb/duo/duo_minimized.dart';
import 'package:flutter_hbb/duo/duo_shots.dart';
import 'package:flutter_hbb/duo/duo_swap.dart';

/// One card: a window, or an app that has none ([n] is 0).
class DuoCard {
  final DuoApp app;
  final int n;
  final String title;
  final bool minimized;
  const DuoCard(this.app,
      {this.n = 0, this.title = '', this.minimized = false});

  String get key => n == 0 ? app.id : '$n';
}

class DuoWindows extends ChangeNotifier {
  static final DuoWindows instance = DuoWindows._();
  DuoWindows._();

  List<({int n, String app, String title, bool min})> _all = [];
  final Map<int, DuoShot> _shots = {};
  Completer<void>? _asked;

  /// The app in front: its windows that aren't minimized, in the order they
  /// were opened, and which one is in use (0: none of them).
  String frontApp = '';
  int front = 0;
  List<DuoCard> frontAll = [];

  /// The one in use doesn't fill the desktop.
  bool free = false;

  /// The app in front has a menu item for a new window. An older DuoDisplay
  /// doesn't say: then we offer it, and a message comes if there is none.
  bool frontNew = true;
  DateTime _picked = DateTime(0);

  /// Only with something to switch between.
  bool get showButton =>
      frontAll.length > 1 && frontApp == DuoAppsLink.instance.front;

  /// Set by the UI preview: made-up windows.
  bool sample = false;

  bool get available =>
      sample || DuoLibrary.instance.features.contains('windows');
  void _send(Map<String, dynamic> m) => DuoLibrary.instance.send?.call(m);

  /// Asks for the list and new pictures. Done when the list is there, or if
  /// that takes too long.
  Future<void> refresh() {
    if (!available || sample) return Future.value();
    final c = _asked ??= Completer<void>();
    _send({'cmd': 'windows'});
    DuoMinimized.instance.ask();
    return c.future.timeout(const Duration(milliseconds: 450), onTimeout: () {
      if (identical(_asked, c)) _asked = null;
    });
  }

  /// Only the list, for the dock.
  void ask() {
    if (available && !sample) _send({'cmd': 'windows', 'pictures': false});
  }

  void askFrontShots() {
    if (!sample) _send({'cmd': 'front-shots'});
  }

  /// The open windows of one app, minimized ones too.
  List<DuoCard> of(DuoApp a) => [
        for (final w in _all)
          if (w.app == a.id && w.n != 0)
            DuoCard(a, n: w.n, title: w.title, minimized: w.min)
      ];

  /// Its three buttons, if the front window fills the screen, in parts of the
  /// screen, and what they can do.
  Rect? fullLights;
  List<String> fullCan = const [];

  bool get canOpenNew =>
      sample || DuoLibrary.instance.features.contains('front-windows');
  void openNew(DuoApp a) => _send({'cmd': 'new-window', 'app': a.id});

  /// One picture, big enough for the whole screen.
  void askShot(DuoCard c) {
    if (!sample) {
      _send({
        'cmd': 'front-shots',
        'only': [c.n],
        'side': 1400
      });
    }
  }

  DuoCard? get inUse => frontAll.where((c) => c.n == front).firstOrNull;

  /// Around and around, in the order they were opened.
  DuoCard? get nextUp {
    if (frontAll.length < 2) return null;
    final i = frontAll.indexWhere((c) => c.n == front);
    return frontAll[(i + 1) % frontAll.length];
  }

  /// The cards for these open apps, the one used last first. None for an app
  /// without a window: that is only in the dock (the owner, 2026-12-24).
  List<DuoCard> cards(List<DuoApp> apps) {
    if (!available || _all.isEmpty) return [for (final a in apps) DuoCard(a)];
    final by = {for (final a in apps) a.id: a};
    // A minimized window doesn't stand for its app: behind the others.
    final left = {
      for (final a in apps)
        a.id: [
          for (final min in const [false, true])
            for (final w in _all)
              if (w.n != 0 && w.app == a.id && w.min == min)
                DuoCard(a, n: w.n, title: w.title, minimized: w.min)
        ].iterator
    };
    return [
      for (final w in _all)
        if (by.containsKey(w.app) && left[w.app]!.moveNext())
          left[w.app]!.current,
      // Opened since we asked.
      for (final a in apps)
        if (!_all.any((w) => w.app == a.id)) DuoCard(a),
    ];
  }

  DuoShot? shot(DuoCard c) => c.n == 0
      ? DuoShots.instance.all[c.app.id]
      : _shots[c.n] ?? DuoMinimized.instance.shots[c.n];

  void activate(DuoCard c) {
    final link = DuoAppsLink.instance;
    if (c.app.id == frontApp && frontAll.any((f) => f.n == c.n)) {
      front = c.n; // don't wait for the answer: the next tap may be sooner
      _picked = DateTime.now();
      notifyListeners();
    }
    if (c.n == 0 || sample) return link.activate(c.app);
    DuoMove.instance.unsnap();
    _send({'cmd': 'window', 'app': c.app.id, 'n': c.n});
    link.pickedApp(c.app);
  }

  /// The computer has it in front, as far as we know.
  bool showsNow(DuoCard c) =>
      frontApp.isEmpty || // an older helper doesn't say
      c.app.id == frontApp &&
          (c.n == 0 || front == c.n || !frontAll.any((f) => f.n == c.n));

  /// Only this window. One with unsaved work asks first, on the computer.
  void close(DuoCard c) {
    if (sample) {
      _all = [
        for (final w in _all)
          if (w.n != c.n) w
      ];
      notifyListeners();
    } else {
      _send({'cmd': 'close', 'n': c.n});
    }
  }

  void reset() {
    _all = [];
    frontApp = '';
    front = 0;
    frontAll = [];
    free = false;
    frontNew = true;
    fullLights = null;
    _shots.clear();
    DuoSwap.instance.reset();
    DuoFrame.instance.reset();
    _asked?.complete();
    _asked = null;
    notifyListeners();
  }

  /// Answers from the helper. True if it was one of ours.
  bool handle(Map<String, dynamic> m) {
    switch (m['type']) {
      case 'windows':
        _all = [
          for (final w in m['windows'] as List)
            (
              n: w['n'] as int,
              app: w['app'] as String,
              title: w['title'] as String,
              min: w['min'] == true
            )
        ];
        _shots.removeWhere((n, _) =>
            !_all.any((w) => w.n == n) && !frontAll.any((c) => c.n == n));
        _asked?.complete();
        _asked = null;
        notifyListeners();
        return true;
      case 'front-windows':
        final id = m['app'] as String;
        final app = DuoAppsLink.instance.apps.where((a) => a.id == id);
        final a = app.isEmpty ? DuoApp(id, '') : app.first;
        final all = [
          for (final w in m['windows'] as List)
            DuoCard(a, n: w['n'] as int, title: w['title'] as String)
        ];
        // From before our last pick got there?
        final late = id == frontApp &&
            all.any((c) => c.n == front) &&
            DateTime.now().difference(_picked) <
                const Duration(milliseconds: 700);
        if (!late) front = m['front'] as int;
        frontApp = id;
        frontAll = all;
        free = m['free'] == true;
        frontNew = m['new'] != false;
        final l = (m['lights'] as List?)?.cast<num>();
        fullLights = l == null
            ? null
            : Rect.fromLTWH(l[0].toDouble(), l[1].toDouble(), l[2].toDouble(),
                l[3].toDouble());
        fullCan = (m['can'] as List? ?? const []).cast<String>();
        DuoPhoneDock.instance.noWindows(m['bare'] == true);
        DuoSwap.instance
          ..inFront(m['front'] as int)
          ..ahead();
        notifyListeners();
        return true;
      case 'new-window': // only the failures are news
        if (m['ok'] != true) {
          showToast("${m['app']} can't open a new window from here");
        }
        return true;
      case 'window-shot':
        _shots[m['n'] as int] = DuoShot(base64Decode(m['jpg'] as String),
            (m['w'] as num).toDouble(), (m['h'] as num).toDouble());
        notifyListeners();
        return true;
    }
    return false;
  }
}
