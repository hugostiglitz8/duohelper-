// DuoDesk: a swipe right from the left edge brings in a round button; tapped, it
// shows the sidebar of the app in front (Finder, Safari, ...) or hides it again.
// The swipe alone changes nothing, so it can't be done by accident (the owner). The
// button goes away when tapped, by itself, or with a swipe back to the edge.
// While a sidebar shows, a swipe to the left edge that starts a bit inside
// (duoSidebarBack) brings the button in as well (the owner).
// DuoDisplay uses the app's own menu item for it, and says whether the app in
// front has one (feature "sidebar-state"): without one the swipes do nothing.

import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/duo/duo_library.dart';
import 'package:flutter_hbb/duo/duo_pill.dart';
import 'package:flutter_hbb/duo/duo_rail_hide.dart';

/// Whether a swipe to the left edge can start here: from beside where the other
/// one starts to about a quarter of the way in.
bool duoSidebarBack(double x, double width) =>
    x > kDuoEdgeZone && x <= width * 0.3;

class DuoSidebar extends ChangeNotifier {
  static final DuoSidebar instance = DuoSidebar._();
  DuoSidebar._();

  /// How far a slow swipe has to go; a flick needs less.
  static const double travel = 56;
  static const _stays = Duration(milliseconds: 2200);

  /// Set by the UI preview: no Mac to ask.
  VoidCallback? sample;

  double _x = 0;
  bool _far = false;
  bool _parked = false;
  Timer? _leave;
  DateTime _asked = DateTime(0);

  /// 0..1: how far the button is in.
  double get pull => _parked ? 1 : (_x / travel).clamp(0.0, 1.0);

  /// It stays there, to be tapped.
  bool get parked => _parked;

  /// Light once it is in, also on its way out again.
  bool get lit => _lit;
  bool _lit = false;

  bool get usable =>
      !duoLibraryOpen.value &&
      _has != false &&
      (sample != null || DuoLibrary.instance.features.contains('sidebar'));

  /// The app in front has a sidebar to show or hide. Null: it didn't say.
  bool? _has;

  /// It may show now: some apps only have "Toggle Sidebar".
  bool _mayShow = false;

  /// There is something to hide.
  bool get hides => usable && _mayShow;

  void reset() {
    _has = null;
    _mayShow = false;
    hide();
  }

  /// The finger moved [dx] further, to the right or, with [hides], to the edge.
  void drag(double dx) {
    if (!_parked) _lit = false;
    _x = max(0, _x + dx);
    final far = _x >= travel;
    if (far && !_far && !_parked) HapticFeedback.selectionClick();
    _far = far;
    notifyListeners();
  }

  /// The finger lifted, moving at [speed] points per second, that way.
  void drop(double speed) {
    final go = _x >= 12 && speed > 300 || _x >= travel && speed > -150;
    final felt = _far || _parked;
    cancel();
    if (!go) return;
    if (!felt) HapticFeedback.selectionClick();
    _parked = _lit = true;
    _wait();
    notifyListeners();
  }

  void cancel() {
    _x = 0;
    _far = false;
    notifyListeners();
  }

  void _wait() {
    _leave?.cancel();
    _leave = Timer(_stays, hide);
  }

  void hide() {
    _leave?.cancel();
    _parked = false;
    cancel();
  }

  void toggle() {
    hide();
    // Two in a row would undo each other.
    final now = DateTime.now();
    if (now.difference(_asked) < const Duration(milliseconds: 400)) return;
    _asked = now;
    HapticFeedback.lightImpact();
    sample != null
        ? sample!()
        : DuoLibrary.instance.send?.call({'cmd': 'sidebar'});
  }

  /// Answers from the helper. True if it was ours.
  bool handle(Map<String, dynamic> m) {
    if (m['type'] == 'sidebar-state') {
      _has = m['has'] == true;
      _mayShow = _has! && m['shown'] != false;
      if (!_has!) hide();
      return true;
    }
    if (m['type'] != 'sidebar') return false;
    if (m['ok'] == true) return true;
    hide();
    final app = m['app'] as String? ?? '';
    showToast(m['has'] == true
        ? "$app can't show its sidebar right now"
        : app.isEmpty
            ? 'No sidebar here'
            : '$app has no sidebar to show or hide');
    return true;
  }
}

/// The button. Put it over the session.
class DuoSidebarHandle extends StatelessWidget {
  const DuoSidebarHandle({super.key});

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: Listenable.merge([DuoSidebar.instance, duoLibraryOpen]),
        builder: (_, __) {
          final s = DuoSidebar.instance;
          final p = duoLibraryOpen.value ? 0.0 : s.pull;
          // Next to the pill, if that is there.
          final beside = DuoPill.instance.edge;
          // Along with the finger at once, away by itself.
          return Align(
            alignment: Alignment.centerLeft,
            child: IgnorePointer(
              ignoring: !s.parked || p == 0,
              child: TweenAnimationBuilder<double>(
                tween: Tween(end: p),
                duration: Duration(milliseconds: p == 0 || p == 1 ? 160 : 1),
                curve: Curves.easeOut,
                builder: (_, p, child) => p == 0
                    ? const SizedBox.shrink()
                    : Transform.translate(
                        offset: Offset(-56 + (60 + beside) * p, 0),
                        child: child),
                child: Semantics(
                  label: 'Sidebar',
                  button: true,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: s.toggle,
                    onHorizontalDragUpdate: (d) {
                      if (d.delta.dx < -1) s.hide();
                    },
                    child: Padding(
                      padding: const EdgeInsets.all(8),
                      child: Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                            color: s.lit
                                ? const Color(0xF2F2F2F7)
                                : const Color(0xCC2C2C2E),
                            boxShadow: const [
                              BoxShadow(color: Colors.black26, blurRadius: 10)
                            ],
                            shape: BoxShape.circle),
                        // The bar on the left, as on the Mac.
                        child: Transform.flip(
                          flipX: true,
                          child: Icon(Icons.view_sidebar_outlined,
                              size: 22,
                              color: s.lit ? Colors.black87 : Colors.white),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      );
}
