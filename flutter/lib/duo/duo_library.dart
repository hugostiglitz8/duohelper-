// DuoDesk: the App Library. Every app installed on the other computer, laid
// out like iOS's own App Library list: a search field, apps by letter, and a
// letter index in the status column. It replaces Spotlight's Apps view, which
// is wider than a phone-sized display and gets cut off.
//
// The list comes from the helper on the other computer (DuoDisplay on a Mac)
// when its hello has the feature "library". Icons are asked for as rows appear.
// This file doesn't know about the connection: whoever owns it sets [send] and
// passes every line to [handle].

import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/duo/duo_asks.dart';
import 'package:flutter_hbb/duo/duo_context.dart';
import 'package:flutter_hbb/duo/duo_dock.dart';
import 'package:flutter_hbb/duo/duo_frame.dart';
import 'package:flutter_hbb/duo/duo_editor.dart';
import 'package:flutter_hbb/duo/duo_lights.dart';
import 'package:flutter_hbb/duo/duo_rail.dart';
import 'package:flutter_hbb/duo/duo_icon_bar.dart';
import 'package:flutter_hbb/duo/duo_menus.dart';
import 'package:flutter_hbb/duo/duo_minimized.dart';
import 'package:flutter_hbb/duo/duo_shots.dart';
import 'package:flutter_hbb/duo/duo_sidebar.dart';
import 'package:flutter_hbb/duo/duo_status.dart';
import 'package:flutter_hbb/duo/duo_keyboard.dart';
import 'package:flutter_hbb/duo/duo_toolbar.dart';
import 'package:flutter_hbb/duo/duo_window.dart';
import 'package:flutter_hbb/duo/duo_windows.dart';

class DuoLibraryApp {
  final String id;
  final String name;
  const DuoLibraryApp(this.id, this.name);

  /// A to Z, or # for the rest.
  String get letter {
    final c = name.isEmpty ? '#' : name[0].toUpperCase();
    return RegExp('[A-Z]').hasMatch(c) ? c : '#';
  }
}

/// Letters A to Z with # last, as on iOS.
List<DuoLibraryApp> duoSortLibrary(Iterable<DuoLibraryApp> apps) {
  int rank(DuoLibraryApp a) => a.letter == '#' ? 1 : 0;
  return apps.toList()
    ..sort((a, b) {
      final r = rank(a) - rank(b);
      return r != 0 ? r : a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
}

/// Names that start with [query] first, then a later word, then anywhere.
List<DuoLibraryApp> duoSearchLibrary(List<DuoLibraryApp> apps, String query) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return apps;
  int? score(DuoLibraryApp a) {
    final n = a.name.toLowerCase();
    if (n.startsWith(q)) return 0;
    if (n.contains(' $q')) return 1;
    return n.contains(q) ? 2 : null;
  }

  return [
    for (var s = 0; s < 3; s++) ...apps.where((a) => score(a) == s),
  ];
}

class DuoLibrary extends ChangeNotifier {
  static final DuoLibrary instance = DuoLibrary._();
  DuoLibrary._();

  /// Sends one message to the helper. Null while there is no connection.
  void Function(Map<String, dynamic> message)? send;

  Set<String> features = {}; // what the helper says it can do
  bool get available => features.contains('library');
  bool iconsHaveMargin = true; // Mac icons do, others don't
  List<DuoLibraryApp> apps = [];
  final Map<String, Uint8List> icons = {};
  final Set<String> _asked = {};
  final List<String> _wanted = [];
  Timer? _ask;

  /// The connection ended.
  void reset() {
    _ask?.cancel();
    send = null;
    features = {};
    duoDockHidden.value = null;
    DuoFieldText.instance.reset();
    duoKeyboardReset();
    DuoMenus.instance.reset();
    DuoIconBar.instance.reset();
    DuoMinimized.instance.reset();
    DuoWindows.instance.reset();
    DuoSidebar.instance.reset();
    DuoToolbar.instance.reset();
    DuoContext.instance.reset();
    DuoMove.instance.reset();
    DuoAsks.instance.reset();
    DuoPhoneDock.instance.leftDesktop();
    apps = [];
    icons.clear();
    _asked.clear();
    _wanted.clear();
    notifyListeners();
  }

  /// One message from the helper. True if it was for the library, or for
  /// duo_window.dart.
  bool handle(Map<String, dynamic> m) {
    switch (m['type']) {
      case 'hello': // others read this one too
        features = (m['features'] as List? ?? []).cast<String>().toSet();
        duoDockConnected();
        DuoMenus.instance.connected();
        duoBannersConnected();
        duoTellPosture();
        DuoToolbar.instance.connected();
        DuoIconBar.instance.connected();
        DuoPhoneDock.instance.askPinned();
        if (available && apps.isEmpty) refresh();
        return false;
      case 'library':
        apps = duoSortLibrary([
          for (final a in m['apps'] as List)
            DuoLibraryApp(a['id'] as String, a['name'] as String)
        ]);
        break;
      case 'library-icon':
        icons[m['id'] as String] = base64Decode(m['png'] as String);
        break;
      default:
        return duoWindowMessage(m) ||
            duoKeyboardMessage(m) ||
            DuoMenus.instance.handle(m) ||
            DuoSidebar.instance.handle(m) ||
            DuoToolbar.instance.handle(m) ||
            DuoContext.instance.handle(m) ||
            DuoMove.instance.handle(m) ||
            DuoAsks.instance.handle(m) ||
            DuoFrame.instance.handle(m) ||
            DuoWindows.instance.handle(m) ||
            DuoIconBar.instance.handle(m) ||
            DuoMinimized.instance.handle(m) ||
            DuoPhoneDock.instance.handle(m) ||
            DuoShots.instance.handle(m);
    }
    notifyListeners();
    return true;
  }

  void refresh() => send?.call({'cmd': 'library'});

  void open(DuoLibraryApp a) {
    DuoMove.instance.unsnap();
    send?.call({'cmd': 'open', 'id': a.id});
  }

  /// A row for [id] is on screen. Asks for its icon, a few at a time: the
  /// helpers read at most 4 KB per line.
  void want(String id) {
    if (!_asked.add(id)) return;
    _wanted.add(id);
    _ask ??= Timer(const Duration(milliseconds: 30), () {
      _ask = null;
      for (var i = 0; i < _wanted.length; i += 8) {
        send?.call({
          'cmd': 'icons',
          'ids': _wanted.sublist(i, min(i + 8, _wanted.length))
        });
      }
      _wanted.clear();
    });
  }
}

/// True while the App Library (or the Gestures sheet) covers the session. Our buttons hide: iOS draws
/// their glass itself, so the library's blur can't cover them properly.
final duoLibraryOpen = ValueNotifier<bool>(false);

int _covers = 0;

/// Something covers the session, on top of what may cover it already (the App
/// Library over the app switcher), or goes away again.
void duoCover(bool on) {
  _covers = max(0, _covers + (on ? 1 : -1));
  duoLibraryOpen.value = _covers > 0;
}

/// Opens the App Library over the session. [opened]: an app was picked. False
/// when the other computer doesn't offer one (the caller then opens its own
/// launcher instead).
bool duoOpenLibrary(BuildContext context, {VoidCallback? opened}) {
  final lib = DuoLibrary.instance;
  if (!lib.available || lib.send == null) return false;
  lib.refresh(); // apps may have been installed since
  DuoKeyboardHooks.close?.call();
  duoCover(true);
  showGeneralDialog(
    context: context,
    barrierDismissible: false,
    barrierColor: Colors.transparent,
    transitionDuration: const Duration(milliseconds: 220),
    pageBuilder: (_, __, ___) => DuoLibraryView(opened: opened),
    transitionBuilder: (_, a, __, child) => FadeTransition(
        opacity: CurvedAnimation(parent: a, curve: Curves.easeOut),
        child: child),
  );
  return true;
}

// ------------------------------------------------------------------ the view
// Sizes measured from the owner's screenshot of iOS's App Library (466x678 pt).

const double _kRow = 72;
const double _kHeader = 36;
const double _kTile = 48;
const double _kSide = 24;
const double _kNameLeft = 88;
const String _kLetters = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ#';

class DuoLibraryView extends StatefulWidget {
  final VoidCallback? opened;

  /// In a part of the screen, for something else than opening (duo_split.dart):
  /// what a tap on an app and the cross do.
  final void Function(DuoLibraryApp)? pick;
  final VoidCallback? close;
  const DuoLibraryView({super.key, this.opened, this.pick, this.close});

  @override
  State<DuoLibraryView> createState() => _DuoLibraryViewState();
}

class _DuoLibraryViewState extends State<DuoLibraryView> {
  final _search = TextEditingController();
  final _scroll = ScrollController();
  List<Object> _rows = []; // a String is a letter heading
  String _letter = ''; // under the finger on the index

  DuoLibrary get lib => DuoLibrary.instance;

  @override
  void initState() {
    super.initState();
    lib.addListener(_changed);
    duoStatusBottom.addListener(_statusMoved);
    _search.addListener(_typed);
    _build();
  }

  @override
  void dispose() {
    lib.removeListener(_changed);
    duoStatusBottom.removeListener(_statusMoved);
    // Only now that the fade-out is over, and not while widgets are being
    // taken down.
    if (widget.pick == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => duoCover(false));
    }
    _search.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _statusMoved() {
    if (mounted) setState(() {});
  }

  void _changed() {
    if (!mounted) return;
    if (lib.send == null) {
      if (widget.pick != null) return; // goes with what it is in
      // The connection ended. Close this view and nothing else: a message
      // about it may already be on top.
      lib.removeListener(_changed);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final route = ModalRoute.of(context);
        if (route != null && route.isActive) {
          Navigator.of(context).removeRoute(route);
        }
      });
      WidgetsBinding.instance.scheduleFrame();
      return;
    }
    setState(_build);
  }

  String _last = '';
  void _typed() {
    if (_search.text == _last) return; // only the cursor moved
    _last = _search.text;
    if (_scroll.hasClients) _scroll.jumpTo(0);
    setState(_build);
  }

  bool get _searching => _search.text.trim().isNotEmpty;

  void _build() {
    if (_searching) {
      _rows = duoSearchLibrary(lib.apps, _search.text);
      return;
    }
    _rows = [];
    var letter = '';
    for (final a in lib.apps) {
      if (a.letter != letter) _rows.add(letter = a.letter);
      _rows.add(a);
    }
  }

  double _extent(int i) => _rows[i] is String ? _kHeader : _kRow;

  /// To this letter, or the next one that has apps.
  void _jump(String letter) {
    if (letter == _letter || !_scroll.hasClients) return;
    _letter = letter;
    HapticFeedback.selectionClick();
    final want = _kLetters.indexOf(letter);
    var y = 0.0;
    for (var i = 0; i < _rows.length; i++) {
      final r = _rows[i];
      if (r is String && _kLetters.indexOf(r) >= want) break;
      y += _extent(i);
    }
    _scroll.jumpTo(min(y, _scroll.position.maxScrollExtent));
  }

  void _open(DuoLibraryApp a) {
    HapticFeedback.selectionClick();
    if (widget.pick case final pick?) return pick(a);
    lib.open(a);
    Navigator.of(context).pop();
    widget.opened?.call();
  }

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    // The index sits in the status column when there is one.
    final column = mq.padding.right >= 40 ? mq.padding.right : 34.0;
    final indexCentre = // from the right edge; under iOS's signal icon
        mq.padding.right >= 40 ? mq.padding.right * (1 - 36.17 / 84) : 17.0;
    final left = max(_kSide, mq.padding.left + 12);
    final top = widget.pick != null ? 14.0 : max(mq.padding.top + 8, 54.0);
    final indexTop = max(top + 60, mq.size.height * 0.31);
    return Material(
      type: MaterialType.transparency,
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 40, sigmaY: 40),
        child: Container(
          color: const Color(0x8C10131C),
          child: Stack(children: [
            Positioned(
              left: left,
              right: column + _kSide,
              top: top,
              bottom: 0,
              child: Column(children: [
                _searchBar(),
                const SizedBox(height: 6),
                Expanded(child: _list(mq)),
              ]),
            ),
            if (!_searching && lib.apps.isNotEmpty)
              Positioned(
                right: indexCentre - 17,
                width: 34,
                top: mq.padding.right < 40 || duoFullScreen
                    ? indexTop
                    : duoBelowStatus(
                        indexTop, duoStatusBottom.value, mq.size.height),
                bottom: max(mq.viewInsets.bottom, mq.size.height * 0.14),
                child: _index(),
              ),
          ]),
        ),
      ),
    );
  }

  Widget _searchBar() {
    BoxDecoration glass() => BoxDecoration(
          borderRadius: BorderRadius.circular(24),
          color: Colors.white.withOpacity(0.14),
          border: Border.all(color: Colors.white.withOpacity(0.35), width: 0.7),
        );
    return Row(children: [
      Expanded(
        child: Container(
          height: 48,
          decoration: glass(),
          padding: const EdgeInsets.only(left: 16, right: 14),
          child: Row(children: [
            const Icon(Icons.search, color: Colors.white, size: 22),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                controller: _search,
                autocorrect: false,
                enableSuggestions: false,
                textInputAction: TextInputAction.go,
                keyboardAppearance: Brightness.dark,
                cursorColor: Colors.white,
                style: const TextStyle(color: Colors.white, fontSize: 19),
                decoration: const InputDecoration(
                  isCollapsed: true,
                  filled: false,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  hintText: 'App Library',
                  hintStyle: TextStyle(color: Colors.white, fontSize: 19),
                ),
                onSubmitted: (_) {
                  final first = _rows.whereType<DuoLibraryApp>().firstOrNull;
                  if (_searching && first != null) _open(first);
                },
              ),
            ),
          ]),
        ),
      ),
      const SizedBox(width: 12),
      Semantics(
        label: 'Close',
        button: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.close ?? () => Navigator.of(context).pop(),
          child: Container(
            width: 48,
            height: 48,
            decoration: glass(),
            child: const Icon(Icons.close, color: Colors.white, size: 26),
          ),
        ),
      ),
    ]);
  }

  Widget _list(MediaQueryData mq) {
    if (_rows.isEmpty) {
      return Center(
        child: Text(lib.apps.isEmpty ? 'Getting the apps…' : 'No results',
            style: const TextStyle(color: Colors.white70, fontSize: 17)),
      );
    }
    return ListView.builder(
      controller: _scroll,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: EdgeInsets.only(
          bottom: max(mq.viewInsets.bottom, mq.padding.bottom) + 16),
      itemCount: _rows.length,
      itemExtentBuilder: (i, _) => i < _rows.length ? _extent(i) : null,
      itemBuilder: (_, i) {
        final r = _rows[i];
        if (r is String) {
          return Align(
            alignment: Alignment.centerLeft,
            child: Text(r,
                style: const TextStyle(
                    color: Colors.white,
                    fontSize: 17,
                    fontWeight: FontWeight.w600)),
          );
        }
        final last = i + 1 >= _rows.length || _rows[i + 1] is String;
        return _row(r as DuoLibraryApp, line: !last);
      },
    );
  }

  Widget _row(DuoLibraryApp a, {required bool line}) {
    final png = lib.icons[a.id];
    if (png == null) lib.want(a.id);
    return Semantics(
      label: a.name,
      button: true,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _open(a),
        child: Row(children: [
          SizedBox(
            width: _kTile,
            height: _kTile,
            child: png == null
                ? Container(
                    decoration: BoxDecoration(
                        color: Colors.white12,
                        borderRadius: BorderRadius.circular(11)))
                : Transform.scale(
                    scale: lib.iconsHaveMargin ? 1.22 : 1,
                    child: Image.memory(png,
                        gaplessPlayback: true,
                        filterQuality: FilterQuality.medium)),
          ),
          const SizedBox(width: _kNameLeft - _kSide - _kTile),
          Expanded(
            child: Container(
              height: _kRow,
              alignment: Alignment.centerLeft,
              decoration: BoxDecoration(
                border: line
                    ? const Border(
                        bottom: BorderSide(color: Colors.white24, width: 0.6))
                    : null,
              ),
              child: Text(a.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white, fontSize: 17)),
            ),
          ),
        ]),
      ),
    );
  }

  Widget _index() => LayoutBuilder(builder: (_, box) {
        // iOS's spacing, tighter when there is less room.
        final step = min(13.8, box.maxHeight / _kLetters.length);
        void at(Offset p) => _jump(
            _kLetters[(p.dy / step).floor().clamp(0, _kLetters.length - 1)]);
        return Align(
          alignment: Alignment.topCenter,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onVerticalDragDown: (d) => at(d.localPosition),
            onVerticalDragUpdate: (d) => at(d.localPosition),
            onVerticalDragEnd: (_) => _letter = '',
            onVerticalDragCancel: () => _letter = '',
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              for (final l in _kLetters.split(''))
                SizedBox(
                  width: 34,
                  height: step,
                  child: Center(
                    child: Text(l,
                        style: TextStyle(
                            color: Colors.white,
                            height: 1,
                            fontSize: min(11, step * 0.8),
                            fontWeight: FontWeight.w600)),
                  ),
                ),
            ]),
          ),
        );
      });
}
