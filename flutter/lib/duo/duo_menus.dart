// DuoDesk: the front app's menus (File, Edit, View...) as a list on the phone,
// like Sill's, so the Mac's own menu bar can stay hidden.
//
// It is in what a swipe down from the top edge or the rail's Menu button brings
// (duo_icon_bar.dart). From a list beside that button, if the computer can't do
// that. DuoDesk's own settings are at the end of it. The pill with the app's name
// at the top left is gone (the owner, 2026-12-28).
//
// DuoDisplay reads the menus on the Mac when we ask (feature "menus"), one
// level at a time, and hides the menu bar while we are connected ("menubar").

import 'dart:async';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/duo/duo_apps.dart';
import 'package:flutter_hbb/duo/duo_icon_bar.dart' show kDuoPullWidth;
import 'package:flutter_hbb/duo/duo_keybar.dart' show duoKeyboardCut;
import 'package:flutter_hbb/duo/duo_library.dart';
import 'package:flutter_hbb/duo/duo_rail.dart';
import 'package:flutter_hbb/models/platform_model.dart';

const kDuoOptionMenuBar = 'duo-menu-bar'; // 'show' = leave the Mac's alone
const kDuoOptionBarTouch =
    'duo-menu-bar-touch'; // 'show' = there for a finger too

class DuoMenuItem {
  final int index;
  final String title;
  final String? keys; // ⌘S
  final String? mark; // a tick
  final bool enabled, submenu, line;

  /// It takes the place of the item with this [index] while Option is on.
  final int? insteadOf;
  const DuoMenuItem(this.index, this.title,
      {this.keys,
      this.insteadOf,
      this.mark,
      this.enabled = true,
      this.submenu = false,
      this.line = false});

  factory DuoMenuItem.of(Map<String, dynamic> m) =>
      DuoMenuItem(m['i'] as int, m['t'] as String? ?? '',
          keys: m['key'] as String?,
          insteadOf: m['alt'] as int?,
          mark: m['mark'] as String?,
          enabled: m['on'] == true,
          submenu: m['sub'] == true,
          line: m['sep'] == true);
}

/// What is in the list, as on the Mac: with [option] some items are others
/// (Close, Close All).
List<DuoMenuItem> duoMenuShown(List<DuoMenuItem> all, bool option) => [
      for (final i in all)
        if (i.insteadOf == null)
          option ? all.where((a) => a.insteadOf == i.index).firstOrNull ?? i : i
    ];

class DuoMenuPage {
  final int pid;
  final String app;
  final List<DuoMenuItem> items;
  const DuoMenuPage(this.pid, this.app, this.items);
}

class DuoMenus {
  static final DuoMenus instance = DuoMenus._();
  DuoMenus._();

  /// Set by the UI preview: made-up menus instead of a Mac's.
  DuoMenuPage Function(List<int> path)? sample;

  /// Whether the Mac's menu bar hides itself now. Null = not known.
  final barHidden = ValueNotifier<bool?>(null);

  /// DuoDesk's own settings. Set by the rail.
  VoidCallback? settings;

  final List<(List<int>, Completer<DuoMenuPage?>)> _asked = [];

  Set<String> get _can => DuoLibrary.instance.features;
  bool get available => sample != null || _can.contains('menus');
  bool get canHideBar => _can.contains('menubar');

  bool get wantsBarHidden =>
      bind.mainGetLocalOption(key: kDuoOptionMenuBar) != 'show';

  Future<void> setBarHidden(bool hide) async {
    await bind.mainSetLocalOption(
        key: kDuoOptionMenuBar, value: hide ? '' : 'show');
    barHidden.value = hide || _touch && hidesForTouch;
    connected();
  }

  /// "Hide Menu Bar for Touch" (the owner, 2026-12-25): its menus are small for a
  /// finger. With the pointer it shows as chosen above, and on the unfolded
  /// phone whenever no window fills the screen.
  bool get hidesForTouch =>
      bind.mainGetLocalOption(key: kDuoOptionBarTouch) != 'show';

  Future<void> setHidesForTouch(bool hide) async {
    await bind.mainSetLocalOption(
        key: kDuoOptionBarTouch, value: hide ? '' : 'show');
    connected();
  }

  /// A finger touches what it wants, it doesn't move the pointer.
  bool _touch = false;
  void touchIs(bool touch) {
    if (touch == _touch) return;
    _touch = touch;
    if (hidesForTouch) connected();
  }

  void _send(Map<String, dynamic> m) => DuoLibrary.instance.send?.call(m);

  /// The helper said what it can do, or something else was chosen.
  void connected() {
    // Not from the UI preview: that talks to the Mac it runs on.
    if (canHideBar && !DuoAppsLink.instance.isPreview) {
      final always = _touch && hidesForTouch;
      _send({
        'cmd': 'menubar',
        'hidden': always || wantsBarHidden,
        'always': always,
      });
    }
  }

  void reset() {
    barHidden.value = null;
    for (final (_, c) in _asked) {
      c.complete(null);
    }
    _asked.clear();
  }

  /// What is at [path] in the front app's menus, or in [pid]'s. Null if the
  /// computer doesn't answer.
  Future<DuoMenuPage?> read(List<int> path, {int? pid}) {
    final s = sample;
    if (s != null) return Future.value(s(path));
    if (DuoLibrary.instance.send == null) return Future.value(null);
    final c = Completer<DuoMenuPage?>();
    final entry = (path, c);
    _asked.add(entry);
    _send({'cmd': 'menu', 'path': path, if (pid != null) 'pid': pid});
    return c.future.timeout(const Duration(seconds: 5), onTimeout: () {
      _asked.remove(entry);
      return null;
    });
  }

  void press(int pid, List<int> path, String title) {
    if (sample != null) return;
    _send({'cmd': 'press', 'pid': pid, 'path': path, 'title': title});
  }

  /// Answers from the helper. True if it was one of ours.
  bool handle(Map<String, dynamic> m) {
    switch (m['type']) {
      case 'menu':
        final path = (m['path'] as List).cast<int>();
        final i = _asked.indexWhere((a) => listEquals(a.$1, path));
        if (i < 0) return true; // too late
        final c = _asked.removeAt(i).$2;
        c.complete(m['ok'] == true
            ? DuoMenuPage(m['pid'] as int, m['app'] as String, [
                for (final it in m['items'] as List)
                  DuoMenuItem.of(it as Map<String, dynamic>)
              ])
            : null);
        return true;
      case 'pressed':
        if (m['ok'] != true) {
          showToast("That menu item can't be used right now");
        }
        return true;
      case 'menubar':
        barHidden.value = m['hidden'] as bool;
        return true;
    }
    return false;
  }
}

// ---------------------------------------------------------------- the list

/// Where the list gets its menus from, if not the front app.
class DuoMenuSource {
  final Future<DuoMenuPage?> Function(List<int> path) read;
  final void Function(List<int> path, String title) press;
  const DuoMenuSource({required this.read, required this.press});
}

/// Opens the menus beside, under or above [anchor], whichever has the room;
/// those of a [source] under it, or over it if it is low. [settings] is what
/// the row at the end of the first page does. Done when the list is closed.
Future<void> showDuoMenus(BuildContext context, GlobalKey anchor,
    {DuoMenuSource? source, VoidCallback? settings}) async {
  final box = anchor.currentContext?.findRenderObject() as RenderBox?;
  if (box == null) return;
  HapticFeedback.selectionClick();
  final at = box.localToGlobal(Offset.zero) & box.size;
  // Asked before the animation, so the list is usually there in time.
  final first = source?.read(const []) ?? DuoMenus.instance.read(const []);
  await showGeneralDialog(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Close menus',
    barrierColor: Colors.black12,
    transitionDuration: const Duration(milliseconds: 170),
    pageBuilder: (ctx, _, __) {
      final mq = MediaQuery.of(ctx);
      final size = mq.size;
      final width = min(270.0, size.width - 24);
      // Those of a menu icon stay as wide as what it is in.
      final right = size.width - duoRailBandWidth(mq);
      final double edge = max(12.0, (right - kDuoPullWidth) / 2);
      // It stops short of the keyboard (the owner, 2026-12-27).
      final low = max(mq.padding.bottom, duoKeyboardCut(ctx)) + 12;
      final double left, top, bottom;
      final Alignment grow;
      if (source != null && at.center.dy > size.height * 0.45) {
        left = (at.center.dx - width / 2)
            .clamp(edge, max(edge, right - width - edge));
        top = mq.padding.top + 36;
        bottom = size.height - at.top + 8;
        grow = Alignment.bottomCenter;
      } else if (source != null) {
        left = (at.center.dx - width / 2)
            .clamp(edge, max(edge, right - width - edge));
        top = at.bottom + 8;
        bottom = low;
        grow = Alignment.topCenter;
      } else if (at.left > size.width * 0.6 && at.height < size.height / 3) {
        // In the rail: beside it.
        left = max(12, at.left - 12 - width);
        top = (at.top - 8).clamp(mq.padding.top + 12, size.height * 0.3);
        bottom = low;
        grow = Alignment.topRight;
      } else if (at.top < size.height / 3) {
        // High up: under it.
        left = at.left;
        top = at.bottom + 8;
        bottom = low;
        grow = Alignment.topLeft;
      } else {
        // Laptop mode's buttons: above them, over the picture.
        left = at.left.clamp(12, size.width - width - 12);
        top = mq.padding.top + 12;
        bottom = size.height - at.top + 8;
        grow = Alignment.bottomLeft;
      }
      return Stack(children: [
        Positioned(
          left: left,
          width: width,
          top: top,
          bottom: bottom,
          child: Align(
            alignment: grow,
            child:
                DuoMenuPanel(first: first, source: source, settings: settings),
          ),
        ),
      ]);
    },
    transitionBuilder: (_, a, __, child) =>
        FadeTransition(opacity: a, child: child),
  );
}

class _Level {
  final List<int> path;
  final String title;
  final DuoMenuPage page;
  const _Level(this.path, this.title, this.page);
}

class DuoMenuPanel extends StatefulWidget {
  final Future<DuoMenuPage?> first;
  final DuoMenuSource? source;
  final VoidCallback? settings;

  /// Part of something else instead of a dialog of its own: [close] puts that
  /// away, and a swipe the list has no use for goes to it.
  final VoidCallback? close;
  const DuoMenuPanel(
      {super.key, required this.first, this.source, this.settings, this.close});

  @override
  State<DuoMenuPanel> createState() => _MenuPanelState();
}

class _MenuPanelState extends State<DuoMenuPanel> {
  final List<_Level> _open = [];
  bool _forward = true;
  bool _failed = false;
  int? _busy; // the row we are waiting for
  bool _option = false; // held down, as it were

  @override
  void initState() {
    super.initState();
    widget.first.then((p) {
      if (!mounted) return;
      setState(() => p == null || p.items.isEmpty
          ? _failed = true
          : _open.add(_Level(const [], p.app, p)));
    });
  }

  void _close() =>
      widget.close != null ? widget.close!() : Navigator.of(context).pop();

  Future<void> _tap(_Level at, DuoMenuItem it) async {
    if (!it.enabled || _busy != null) return;
    HapticFeedback.selectionClick();
    final path = [...at.path, it.index];
    if (!it.submenu) {
      final source = widget.source;
      source != null
          ? source.press(path, it.title)
          : DuoMenus.instance.press(at.page.pid, path, it.title);
      _close();
      return;
    }
    setState(() => _busy = it.index);
    final p = await (widget.source?.read(path) ??
        DuoMenus.instance.read(path, pid: at.page.pid));
    if (!mounted) return;
    setState(() {
      _busy = null;
      if (p == null) return;
      _forward = true;
      _open.add(_Level(path, it.title, p));
    });
  }

  void _back() {
    HapticFeedback.selectionClick();
    setState(() {
      _forward = false;
      _open.removeLast();
    });
  }

  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(26),
        child: BackdropFilter(
          filter: ui.ImageFilter.blur(sigmaX: 30, sigmaY: 30),
          child: Material(
            color: const Color(0xCC2A2C30),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(26),
              side: const BorderSide(color: Colors.white12, width: 0.7),
            ),
            child: AnimatedSize(
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOut,
              alignment: Alignment.topCenter,
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Flexible(child: _list()),
                // Also when the computer has no menus to show.
                if (widget.settings != null && _open.length < 2) _settings(),
              ]),
            ),
          ),
        ),
      );

  Widget _settings() => Column(mainAxisSize: MainAxisSize.min, children: [
        const Divider(height: 1, thickness: 0.6, color: Colors.white24),
        InkWell(
          onTap: () {
            HapticFeedback.selectionClick();
            _close();
            widget.settings!();
          },
          child: const SizedBox(
            height: 50,
            child: Row(children: [
              SizedBox(width: 20),
              Expanded(
                child: Text('DuoDesk Settings',
                    style: TextStyle(color: Colors.white, fontSize: 17)),
              ),
              Icon(Icons.settings_outlined, color: Colors.white70, size: 21),
              SizedBox(width: 16),
            ]),
          ),
        ),
      ]);

  Widget _list() => _open.isEmpty
      ? _message()
      : AnimatedSwitcher(
          duration: const Duration(milliseconds: 180),
          transitionBuilder: (child, a) {
            final incoming = child.key == ValueKey(_open.last.path.join('.'));
            return SlideTransition(
              position: Tween(
                      begin: Offset(incoming == _forward ? 0.35 : -0.35, 0),
                      end: Offset.zero)
                  .animate(CurvedAnimation(parent: a, curve: Curves.easeOut)),
              child: FadeTransition(opacity: a, child: child),
            );
          },
          layoutBuilder: (cur, prev) => Stack(
              alignment: Alignment.topCenter,
              children: [
                for (final p in prev) Positioned.fill(child: p),
                if (cur != null) cur
              ]),
          child: _page(_open.last),
        );

  Widget _message() => SizedBox(
        height: 88,
        width: double.infinity,
        child: Center(
          child: _failed
              ? const Text('No menus to show',
                  style: TextStyle(color: Colors.white70, fontSize: 16))
              : const SizedBox.square(
                  dimension: 20,
                  child: CircularProgressIndicator(
                      strokeWidth: 2, color: Colors.white54)),
        ),
      );

  Widget _page(_Level l) => Column(
        key: ValueKey(l.path.join('.')),
        mainAxisSize: MainAxisSize.min,
        children: [
          if (l.path.isNotEmpty) ...[
            InkWell(
              onTap: _back,
              child: SizedBox(
                height: 48,
                child: Row(children: [
                  const SizedBox(width: 10),
                  const Icon(Icons.chevron_left, color: Colors.white70),
                  const SizedBox(width: 2),
                  Expanded(
                    child: Text(l.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            color: Colors.white,
                            fontSize: 17,
                            fontWeight: FontWeight.w600)),
                  ),
                  if (l.page.items.any((i) => i.insteadOf != null))
                    _optionKey(),
                ]),
              ),
            ),
            const Divider(height: 1, thickness: 0.6, color: Colors.white24),
          ],
          Flexible(
            child: ListView(
              shrinkWrap: true,
              physics: widget.close == null ? null : const ScrollPhysics(),
              padding: const EdgeInsets.symmetric(vertical: 8),
              children: [
                for (final it in duoMenuShown(l.page.items, _option))
                  _row(l, it),
                if (l.page.items.isEmpty) _empty(),
              ],
            ),
          ),
        ],
      );

  /// the owner's idea: some items only show with it.
  Widget _optionKey() => Semantics(
        label: 'Option',
        button: true,
        toggled: _option,
        excludeSemantics: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {
            HapticFeedback.selectionClick();
            setState(() => _option = !_option);
          },
          child: Container(
            height: 32,
            margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            padding: const EdgeInsets.symmetric(horizontal: 12),
            alignment: Alignment.center,
            decoration: BoxDecoration(
                color: _option ? const Color(0xFF0A84FF) : Colors.white12,
                borderRadius: BorderRadius.circular(16)),
            child: const Text('⌥ Option',
                textScaler: TextScaler.noScaling,
                style: TextStyle(
                    color: Colors.white,
                    fontSize: 14,
                    fontWeight: FontWeight.w600)),
          ),
        ),
      );

  Widget _empty() => const Padding(
      padding: EdgeInsets.all(18),
      child: Text('Empty',
          textAlign: TextAlign.center,
          style: TextStyle(color: Colors.white54, fontSize: 16)));

  Widget _row(_Level l, DuoMenuItem it) {
    if (it.line) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 5, horizontal: 20),
        child: Divider(height: 1, thickness: 0.6, color: Colors.white24),
      );
    }
    final ink = it.enabled ? Colors.white : Colors.white38;
    final marks = l.page.items.any((i) => i.mark != null);
    return InkWell(
      onTap: it.enabled ? () => _tap(l, it) : null,
      child: Container(
        constraints: const BoxConstraints(minHeight: 44),
        padding: const EdgeInsets.fromLTRB(20, 8, 16, 8),
        child: Row(children: [
          if (marks)
            SizedBox(
                width: 22,
                child: Text(it.mark ?? '',
                    style: TextStyle(color: ink, fontSize: 15))),
          Expanded(
            child: Text(it.title,
                style: TextStyle(
                    color: it.insteadOf != null && it.enabled
                        ? const Color(0xFF6CB4FF)
                        : ink,
                    fontSize: 17)),
          ),
          if (it.keys != null && !it.submenu)
            Padding(
              padding: const EdgeInsets.only(left: 10),
              child: Text(it.keys!,
                  style: const TextStyle(color: Colors.white38, fontSize: 15)),
            ),
          if (it.submenu)
            _busy == it.index
                ? const SizedBox.square(
                    dimension: 14,
                    child: CircularProgressIndicator(
                        strokeWidth: 1.6, color: Colors.white54))
                : const Icon(Icons.chevron_right,
                    color: Colors.white70, size: 22),
        ]),
      ),
    );
  }
}
