// DuoDesk: a window snapped to one side of the screen while the blue button's
// mode is on (duo_lights.dart). the owner, 2026-12-24:
//  - instead of the four corners there is one blue bar, on its free edge:
//    dragged, it makes the window wider or narrower. With another window
//    snapped at the other side it is between the two and changes both.
//  - right after the snap the other windows come up in the free half, unless
//    one is snapped there: a tap puts that one there. They stay until one is
//    picked, the check mark is tapped or the snapped window is pulled out
//    (2026-12-25). Below them the dock and the App Library, for an app that
//    isn't open.
//  - later, with one window snapped alone, a + in the free half brings them up
//    again (2026-12-26).
// DuoDisplay moves the windows (feature "split").

import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/duo/duo_apps.dart';
import 'package:flutter_hbb/duo/duo_dock.dart';
import 'package:flutter_hbb/duo/duo_library.dart';
import 'package:flutter_hbb/duo/duo_windows.dart';

/// The snapped window is there.
enum DuoSide {
  left,
  right,
  top,
  bottom;

  static DuoSide? of(Object? name) =>
      values.where((s) => s.name == name).firstOrNull;

  bool get across => this == left || this == right;

  /// Its edge that isn't at the side of the screen.
  double edge(Rect window) => switch (this) {
        left => window.right,
        right => window.left,
        top => window.bottom,
        bottom => window.top,
      };

  /// What is left of [all] with that edge at [x].
  Rect rest(Rect all, double x) => switch (this) {
        left =>
          Rect.fromLTRB(min(x, all.right), all.top, all.right, all.bottom),
        right => Rect.fromLTRB(all.left, all.top, max(x, all.left), all.bottom),
        top =>
          Rect.fromLTRB(all.left, min(x, all.bottom), all.right, all.bottom),
        bottom => Rect.fromLTRB(all.left, all.top, all.right, max(x, all.top)),
      };

  /// How far [d] goes towards the free side's outer edge.
  double outwards(Offset d) => switch (this) {
        left => d.dx,
        right => -d.dx,
        top => d.dy,
        bottom => -d.dy,
      };
}

/// In the free half: another window can go there.
class DuoSnapPlus extends StatelessWidget {
  final VoidCallback onTap;
  const DuoSnapPlus({super.key, required this.onTap});

  @override
  Widget build(BuildContext context) => Semantics(
        label: 'Snap another window',
        button: true,
        excludeSemantics: true,
        onTap: onTap,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Container(
            decoration: BoxDecoration(
                color: const Color(0xE62A2C30),
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white24, width: 0.7),
                boxShadow: const [
                  BoxShadow(color: Colors.black38, blurRadius: 12)
                ]),
            child: const Icon(Icons.add_rounded, color: Colors.white, size: 38),
          ),
        ),
      );
}

/// The windows to choose from, beside the one at [side]. [rest]: in parts of
/// the computer's screen.
class DuoBeside {
  final DuoSide side;
  final Rect rest;
  final List<DuoCard> all;
  const DuoBeside(this.side, this.rest, this.all);
}

/// The blue bar, in the middle of its box.
class DuoEdgePainter extends CustomPainter {
  final bool upright;
  const DuoEdgePainter(this.upright);

  static const double thick = 6;

  @override
  void paint(Canvas canvas, Size size) {
    final long = min(120.0, (upright ? size.height : size.width) * 0.6);
    final r = Rect.fromCenter(
        center: size.center(Offset.zero),
        width: upright ? thick : long,
        height: upright ? long : thick);
    RRect round(Rect r) =>
        RRect.fromRectAndRadius(r, Radius.circular(r.shortestSide / 2));
    canvas.drawRRect(round(r.inflate(1)), Paint()..color = Colors.black26);
    canvas.drawRRect(round(r), Paint()..color = const Color(0xFF0A84FF));
  }

  @override
  bool shouldRepaint(DuoEdgePainter old) => old.upright != upright;
}

/// How many beside each other, and how big, in a panel this size. In a panel
/// lower than wide they are in one row.
({int columns, Size card}) duoBesideGrid(DuoSide side, Size panel) {
  const gap = 14.0;
  if (!side.across) {
    final h = max(90.0, panel.height);
    return (
      columns: 1,
      card: Size(min(h * 1.15, max(150, panel.width * 0.44)), h)
    );
  }
  final n = max(1, (panel.width / 190).floor());
  final w = (panel.width - (n - 1) * gap) / n;
  return (columns: n, card: Size(w, w * 0.72 + 34));
}

class DuoBesidePanel extends StatefulWidget {
  final DuoBeside beside;
  final double below; // kept free for the check mark
  final void Function(DuoCard) pick;
  final void Function(String id)? pickApp; // null: only windows
  const DuoBesidePanel(
      {super.key,
      required this.beside,
      required this.below,
      required this.pick,
      this.pickApp});

  @override
  State<DuoBesidePanel> createState() => _DuoBesidePanelState();
}

enum _More { none, dock, library }

class _DuoBesidePanelState extends State<DuoBesidePanel>
    with SingleTickerProviderStateMixin {
  // 1: there, 0: gone.
  late final _t = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 220))
    ..forward();
  _More _more = _More.none;

  DuoSide get side => widget.beside.side;

  @override
  void dispose() {
    _t.dispose();
    super.dispose();
  }

  void _show(_More m) {
    HapticFeedback.selectionClick();
    if (m == _More.dock) DuoPhoneDock.instance.askPinned();
    if (m == _More.library) DuoLibrary.instance.refresh();
    setState(() => _more = m);
  }

  void _pickApp(String id) {
    HapticFeedback.selectionClick();
    widget.pickApp!(id);
  }

  Widget _button(String name, IconData icon, _More m) => Semantics(
        label: name,
        button: true,
        excludeSemantics: true,
        onTap: () => _show(m),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => _show(m),
          child: Container(
            height: 44,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: BoxDecoration(
                color: Colors.white.withOpacity(0.16),
                borderRadius: BorderRadius.circular(22)),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(icon, color: Colors.white, size: 20),
              const SizedBox(width: 7),
              Text(name,
                  maxLines: 1,
                  textScaler: TextScaler.noScaling,
                  style: const TextStyle(
                      color: Colors.white,
                      fontSize: 14,
                      fontWeight: FontWeight.w600)),
            ]),
          ),
        ),
      );

  /// The apps of the phone's dock, in its order.
  Widget _dock() => ListenableBuilder(
        listenable:
            Listenable.merge([DuoPhoneDock.instance, DuoLibrary.instance]),
        builder: (_, __) {
          final all = DuoPhoneDock.instance.items;
          return Container(
            height: 60,
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
                color: Colors.white.withOpacity(0.16),
                borderRadius: BorderRadius.circular(20)),
            child: Row(children: [
              Expanded(
                child: ListView.builder(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.only(left: 6),
                  itemCount: all.length,
                  itemBuilder: (_, i) => Semantics(
                    label: 'Open ${all[i].name} here',
                    button: true,
                    excludeSemantics: true,
                    onTap: () => _pickApp(all[i].id),
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => _pickApp(all[i].id),
                      child: SizedBox(
                        width: 52,
                        child: Center(
                            child: DuoAppIcon(
                                id: all[i].id, name: all[i].name, size: 42)),
                      ),
                    ),
                  ),
                ),
              ),
              Semantics(
                label: 'Close the dock',
                button: true,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => _show(_More.none),
                  child: const SizedBox(
                      width: 44,
                      height: 60,
                      child: Icon(Icons.close, color: Colors.white, size: 22)),
                ),
              ),
            ]),
          );
        },
      );

  Widget _library() => LayoutBuilder(
        builder: (context, c) => MediaQuery(
          // The part it is in; the keyboard may cover some of that.
          data: MediaQuery.of(context).copyWith(
              size: c.biggest, padding: EdgeInsets.only(bottom: widget.below)),
          child: DuoLibraryView(
              pick: (a) => _pickApp(a.id), close: () => _show(_More.none)),
        ),
      );

  Widget _card(DuoCard c) {
    final shot = DuoWindows.instance.shot(c);
    final name = c.title.isEmpty ? c.app.name : c.title;
    return Semantics(
      label: 'Put $name here',
      button: true,
      excludeSemantics: true,
      onTap: () => widget.pick(c),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          HapticFeedback.selectionClick();
          widget.pick(c);
        },
        child: Column(children: [
          SizedBox(
            height: 34,
            child: Row(children: [
              const SizedBox(width: 4),
              DuoAppIcon(id: c.app.id, name: c.app.name, size: 22),
              const SizedBox(width: 7),
              Expanded(
                child: Text(name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textScaler: TextScaler.noScaling,
                    style: const TextStyle(
                        color: Colors.white,
                        fontSize: 14,
                        fontWeight: FontWeight.w600)),
              ),
            ]),
          ),
          Expanded(
            child: Container(
              width: double.infinity,
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                  color: const Color(0xFF34373F),
                  borderRadius: BorderRadius.circular(14)),
              foregroundDecoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: Colors.white24, width: 0.7)),
              child: shot == null
                  ? Center(
                      child:
                          DuoAppIcon(id: c.app.id, name: c.app.name, size: 44))
                  : Image.memory(shot.jpg,
                      fit: BoxFit.cover,
                      alignment: Alignment.topCenter,
                      gaplessPlayback: true,
                      filterQuality: FilterQuality.medium),
            ),
          ),
        ]),
      ),
    );
  }

  Widget _list(Size panel) {
    const gap = 14.0;
    final all = widget.beside.all;
    if (all.isEmpty) {
      return const Center(
          child: Text('No other windows open',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.white70, fontSize: 16)));
    }
    final g = duoBesideGrid(side, panel);
    return side.across
        ? GridView.builder(
            padding: EdgeInsets.zero,
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: g.columns,
                mainAxisSpacing: gap,
                crossAxisSpacing: gap,
                childAspectRatio: g.card.aspectRatio),
            itemCount: all.length,
            itemBuilder: (_, i) => _card(all[i]))
        : ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: all.length,
            separatorBuilder: (_, __) => const SizedBox(width: gap),
            itemBuilder: (_, i) =>
                SizedBox(width: g.card.width, child: _card(all[i])));
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: Listenable.merge([_t, DuoWindows.instance]),
        builder: (context, _) {
          final t = Curves.easeOutCubic.transform(_t.value);
          final away = (1 - t) * 60;
          return Transform.translate(
            offset: switch (side) {
              DuoSide.left => Offset(away, 0),
              DuoSide.right => Offset(-away, 0),
              DuoSide.top => Offset(0, away),
              DuoSide.bottom => Offset(0, -away),
            },
            child: Opacity(
              opacity: t,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {}, // not one on the windows behind it
                // All of the free half, and nothing shows through it (the owner,
                // 2026-12-28).
                child: ClipRect(
                  child: ColoredBox(
                    color: const Color(0xFF1E2024),
                    child: _more == _More.library
                        ? _library()
                        : Padding(
                            padding: EdgeInsets.fromLTRB(
                                22, 18, 22, 18 + widget.below),
                            child: Column(children: [
                              Expanded(
                                  child: LayoutBuilder(
                                      builder: (_, c) => _list(c.biggest))),
                              if (widget.pickApp != null) ...[
                                const SizedBox(height: 10),
                                _more == _More.dock
                                    ? _dock()
                                    : FittedBox(
                                        fit: BoxFit.scaleDown,
                                        child: Row(children: [
                                          _button('Dock', Icons.dock_rounded,
                                              _More.dock),
                                          const SizedBox(width: 10),
                                          _button('App Library', Icons.apps,
                                              _More.library),
                                        ]),
                                      ),
                              ],
                            ]),
                          ),
                  ),
                ),
              ),
            ),
          );
        },
      );
}
