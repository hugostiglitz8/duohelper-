// DuoDesk: minimized windows, at the end of the phone's own dock as on a Mac:
// a small picture of the window with its app's icon on the lower edge. Tap one
// and it comes back.
//
// DuoDisplay does the work (feature "minimize"). It takes the picture just
// before the window goes, as a minimized window isn't drawn any more. When we
// minimize one ourselves, the dock shows itself for a moment. The way there is
// the Mac's own animation, which is in the picture anyway: ours on top of it was
// one too many (the owner, 2026-12-25).
// With Windows they are in their app's icon instead (duo_taskbar.dart).

import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/duo/duo_apps.dart';
import 'package:flutter_hbb/duo/duo_dock.dart';
import 'package:flutter_hbb/duo/duo_library.dart';
import 'package:flutter_hbb/duo/duo_shots.dart';
import 'package:flutter_hbb/models/model.dart';

class DuoMinimizedWindow {
  final int n;
  final String app, title;
  const DuoMinimizedWindow(this.n, this.app, this.title);
}

class DuoMinimized extends ChangeNotifier {
  static final DuoMinimized instance = DuoMinimized._();
  DuoMinimized._();

  /// In the Mac's order, the last one put away at the end.
  List<DuoMinimizedWindow> windows = [];
  final Map<int, DuoShot> shots = {};

  /// Set by the UI preview.
  bool sample = false;

  bool get available => DuoLibrary.instance.features.contains('minimize');
  void _send(Map<String, dynamic> m) => DuoLibrary.instance.send?.call(m);

  void ask() {
    if (available) _send({'cmd': 'minimized'});
  }

  void restore(DuoMinimizedWindow w) {
    windows = [
      for (final v in windows)
        if (v.n != w.n) v
    ];
    notifyListeners();
    _send({'cmd': 'restore', 'n': w.n});
  }

  /// The window in front goes into the dock.
  void minimizeFront(FFI ffi) {
    _send({'cmd': 'minimize'});
    final dock = DuoPhoneDock.instance, link = DuoAppsLink.instance;
    if (!dock.usable) return;
    // DuoHelper before 0.9: the computer's own taskbar is the dock there, as
    // with the Dock button (duoDockButton).
    if (link.onWindows && !DuoLibrary.instance.features.contains('pinned')) {
      return;
    }
    dock.show(peek: true);
    if (link.onWindows) dock.into.value = link.front;
  }

  void reset() {
    windows = [];
    shots.clear();
    notifyListeners();
  }

  bool handle(Map<String, dynamic> m) {
    switch (m['type']) {
      case 'minimized':
        final had = windows.length;
        windows = [
          for (final w in m['windows'] as List)
            DuoMinimizedWindow(
                w['n'] as int, w['app'] as String, w['title'] as String)
        ];
        shots.removeWhere((n, _) => !windows.any((w) => w.n == n));
        notifyListeners();
        if (windows.length > had) DuoPhoneDock.instance.scrollToEnd();
        return true;
      case 'minimized-shot':
        shots[m['n'] as int] = DuoShot(base64Decode(m['jpg'] as String),
            (m['w'] as num).toDouble(), (m['h'] as num).toDouble());
        notifyListeners();
        return true;
      case 'minimize': // only sent when it didn't work
        DuoPhoneDock.instance.hide();
        return true;
    }
    return false;
  }
}

double get duoMinimizedHeight => 46;

/// One window in the dock.
class DuoMinimizedTile extends StatelessWidget {
  final DuoMinimizedWindow window;
  final VoidCallback done;
  const DuoMinimizedTile({super.key, required this.window, required this.done});

  static double _picture(DuoMinimizedWindow w) {
    final shot = DuoMinimized.instance.shots[w.n];
    final shape = shot == null ? 0.8 : shot.width / max(1, shot.height);
    return (duoMinimizedHeight * shape).clamp(34.0, 66.0);
  }

  /// How much of the dock it takes.
  static double widthOf(DuoMinimizedWindow w) => max(_picture(w) + 10, 48);

  @override
  Widget build(BuildContext context) {
    final m = DuoMinimized.instance;
    final shot = m.shots[window.n];
    final h = duoMinimizedHeight;
    final w = _picture(window);
    return Semantics(
      label: window.title.isEmpty
          ? 'Minimized window'
          : 'Minimized: ${window.title}',
      button: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          HapticFeedback.selectionClick();
          m.restore(window);
          done();
        },
        child: SizedBox(
          width: widthOf(window),
          height: kDuoDockHeight,
          child: Stack(alignment: Alignment.center, children: [
            Container(
              width: w,
              height: h,
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                color: const Color(0xFF3A3D46),
                borderRadius: BorderRadius.circular(7),
                boxShadow: const [
                  BoxShadow(
                      color: Colors.black38,
                      blurRadius: 5,
                      offset: Offset(0, 1))
                ],
              ),
              child: shot == null
                  ? null
                  : Image.memory(shot.jpg,
                      fit: BoxFit.cover,
                      alignment: Alignment.topCenter,
                      gaplessPlayback: true,
                      filterQuality: FilterQuality.medium),
            ),
            Positioned(
              bottom: 4,
              child: DuoAppIcon(id: window.app, name: window.title, size: 22),
            ),
          ]),
        ),
      ),
    );
  }
}
