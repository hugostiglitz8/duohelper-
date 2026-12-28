// DuoDesk: the clean text editor (the owner, 2026-12-23). A button above the
// keyboard opens the text of the field in use on the computer as a plain iOS
// page: iOS's own selection, corrections and space bar cursor, fonts where the
// app has them, and scrolling puts the keyboard away.
//
//   back:    the text goes back into the field, the keyboard stays
//   return:  (blue) the same, then Enter, and the keyboard goes. Only where
//            Enter does something: an address bar, a search, a password
//
// The helper reads and writes the field (feature "text", FieldText.swift). It
// never reads a password: that page starts empty. Where a field can't be read
// (a terminal) the page starts empty too and its text goes in at the cursor.

import 'dart:async';
import 'dart:math';

import 'package:flutter/cupertino.dart'
    show
        CupertinoAlertDialog,
        CupertinoButton,
        CupertinoDialogAction,
        CupertinoSlidingSegmentedControl,
        CupertinoTheme,
        CupertinoThemeData,
        showCupertinoDialog;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/duo/duo_actions.dart';
import 'package:flutter_hbb/duo/duo_editor_text.dart';
import 'package:flutter_hbb/duo/duo_icons.dart';
import 'package:flutter_hbb/duo/duo_island.dart';
import 'package:flutter_hbb/duo/duo_keyboard.dart';
import 'package:flutter_hbb/duo/duo_library.dart';
import 'package:flutter_hbb/duo/duo_pad.dart';
import 'package:flutter_hbb/duo/duo_questions.dart';
import 'package:flutter_hbb/duo/duo_rail.dart';
import 'package:flutter_hbb/duo/duo_status.dart';

/// The editor is up: the session page leaves the keyboard alone.
bool duoEditorOpen = false;

/// The way to the field on the computer.
class DuoFieldText {
  static final DuoFieldText instance = DuoFieldText._();
  DuoFieldText._();

  Completer<Map<String, dynamic>?>? _read, _put;
  final _reads = DuoQuestions(), _puts = DuoQuestions();

  /// UI preview: what a field says.
  Map<String, dynamic> Function()? sample;
  FutureOr<String?> Function(Map<String, dynamic>)? samplePut;

  bool get available =>
      sample != null ||
      DuoLibrary.instance.send != null &&
          DuoLibrary.instance.features.contains('text');

  /// [again]: the number of the reading whose text changed. The helper keeps
  /// that one too, or replacing it after all wouldn't work.
  Future<Map<String, dynamic>?> read({Object? again}) {
    if (sample != null) return Future.value(sample!());
    _end(_read);
    return _ask(_reads, _read = Completer(),
        {'cmd': 'text', if (again != null) 'again': again}, 4);
  }

  /// Null, or why it didn't work.
  Future<String?> put(Map<String, dynamic> m) async {
    if (samplePut != null) {
      return samplePut!(m);
    }
    _end(_put);
    // Longer than the helper ever takes: an answer that comes too late would
    // have us think the text isn't there.
    final a =
        await _ask(_puts, _put = Completer(), {'cmd': 'text-put', ...m}, 12);
    return a == null ? 'lost' : (a['ok'] == true ? null : '${a['why']}');
  }

  void _end(Completer<Map<String, dynamic>?>? c) {
    if (c != null && !c.isCompleted) c.complete(null);
  }

  Future<Map<String, dynamic>?> _ask(
      DuoQuestions asked,
      Completer<Map<String, dynamic>?> c,
      Map<String, dynamic> m,
      int seconds) async {
    final send = DuoLibrary.instance.send;
    if (send == null) return null;
    send(asked.ask(m, (a) {
      if (!c.isCompleted) c.complete(a);
    }));
    try {
      return await c.future.timeout(Duration(seconds: seconds));
    } on TimeoutException {
      return null;
    } finally {
      if (identical(c, _read)) _read = null;
      if (identical(c, _put)) _put = null;
    }
  }

  bool handle(Map<String, dynamic> m) {
    final asked =
        switch (m['type']) { 'text' => _reads, 'text-put' => _puts, _ => null };
    asked?.answered(m);
    return asked != null;
  }

  /// The connection ended.
  void reset() {
    _end(_read);
    _end(_put);
    _read = _put = null;
    _reads.reset();
    _puts.reset();
  }
}

bool _opening = false;

/// Opens the text field in use.
Future<void> duoOpenEditor(BuildContext context) async {
  if (_opening || duoEditorOpen) return;
  _opening = true;
  HapticFeedback.selectionClick();
  final m = await DuoFieldText.instance.read();
  _opening = false;
  if (!context.mounted) return;
  if (m == null || m['ok'] != true) {
    showToast(switch (m?['why']) {
      'long' => 'This text is too long to edit here',
      'locked' => 'Not on the lock screen',
      _ => 'The Mac didn\'t answer',
    });
    return;
  }
  duoEditorOpen = true;
  duoCover(true);
  await showGeneralDialog(
    context: context,
    barrierDismissible: false,
    barrierColor: Colors.transparent,
    transitionDuration: const Duration(milliseconds: 220),
    pageBuilder: (_, __, ___) => DuoEditor(field: m),
    transitionBuilder: (_, a, __, child) => FadeTransition(
        opacity: CurvedAnimation(parent: a, curve: Curves.easeOut),
        child: child),
  );
}

const _kEdit =
    '<svg width="24" height="24" viewBox="0 0 24 24" fill="none" xmlns="http://www.w3.org/2000/svg"><path d="M12 5H7a2.500 2.500 0 0 0-2.500 2.500v9.500A2.500 2.500 0 0 0 7 19.500h9.500A2.500 2.500 0 0 0 19 17v-5" stroke="#1C1C1E" stroke-width="1.8" stroke-linecap="round"/><path d="M10 14l.6-2.700 7.600-7.600a1.500 1.500 0 0 1 2.100 2.100l-7.600 7.600z" stroke="#1C1C1E" stroke-width="1.8" stroke-linejoin="round"/></svg>';
const _kBack =
    '<svg width="24" height="24" viewBox="0 0 24 24" fill="none" xmlns="http://www.w3.org/2000/svg"><path d="M14.800 5L8 12l6.800 7" stroke="#1C1C1E" stroke-width="2.200" stroke-linecap="round" stroke-linejoin="round"/></svg>';

/// On the bar above the keyboard.
Widget duoEditIcon() => const DuoSvgIcon(_kEdit, width: kDuoGlassIcon + 1);

const _fonts = [
  'Helvetica', 'Arial', 'Avenir Next', 'Verdana', 'Times New Roman', //
  'Georgia', 'Palatino', 'Courier New', 'Menlo'
];

/// After the text wasn't put back.
enum _Next { edit, over, leave }

class DuoEditor extends StatefulWidget {
  final Map<String, dynamic> field; // the helper's answer
  const DuoEditor({super.key, required this.field});

  @override
  State<DuoEditor> createState() => _DuoEditorState();
}

class _DuoEditorState extends State<DuoEditor> {
  /// What goes back to the Mac.
  late DuoTextController _main;

  /// Tabs with what was written here, from when the text changed on the Mac
  /// meanwhile (the owner, 2026-12-26). Mostly none, then there are no tabs.
  final List<DuoTextController> _kept = [];
  int _tab = 0; // 0: the main one
  final Map<DuoTextController, double> _scrolled = {};

  DuoTextController get _text => _tab == 0 ? _main : _kept[_tab - 1];

  final _focus = FocusNode();
  final _scroll = ScrollController();
  late String _was;
  bool _busy = false;
  bool _panel = false; // Aa, in the keyboard's place
  double _keyboard = 0; // its height when it was last up

  late Map<String, dynamic> field = widget.field;
  bool get _secret => field['secret'] == true;
  bool get _line => field['line'] == true;
  bool get _enter => field['enter'] == true;

  @override
  void initState() {
    super.initState();
    _load();
    _focus.addListener(_focused);
    duoStatusBottom.addListener(_changed);
    // The session's own hidden field had the keyboard: it stays up.
    WidgetsBinding.instance.addPostFrameCallback((_) => _focus.requestFocus());
  }

  /// The main text, from [field].
  void _load() {
    _was = field['text'] as String? ?? '';
    final sel = (field['sel'] as List?)?.cast<int>();
    _main = DuoTextController(_was,
        from: sel?[0],
        to: sel?[1],
        runs: (field['runs'] as List?)?.cast<Map<String, dynamic>>())
      ..addListener(_changed);
  }

  /// iOS picks the keyboard's colors when it comes up: start it over when dark
  /// mode goes on or off meanwhile.
  bool? _dark;
  bool _again = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final dark = MediaQuery.platformBrightnessOf(context) == Brightness.dark;
    if (_dark != null && _dark != dark && _focus.hasFocus && !_panel) {
      _again = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() => _again = false);
      });
    }
    _dark = dark;
  }

  @override
  void dispose() {
    duoEditorOpen = false;
    duoStatusBottom.removeListener(_changed);
    WidgetsBinding.instance.addPostFrameCallback((_) => duoCover(false));
    for (final t in [_main, ..._kept]) {
      t.dispose();
    }
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  final _fieldKey = GlobalKey();
  final _moved = Stopwatch()
    ..start(); // since the last change of the text or cursor

  void _changed() {
    if (!mounted) return;
    _moved.reset();
    setState(() {});
  }

  void _focused() {
    // The list of fonts takes the focus for a moment: Aa stays.
    if (!_focus.hasFocus && (ModalRoute.of(context)?.isCurrent ?? true)) {
      _panel = false;
    }
    _changed();
  }

  // ----------------------------------------------------------------- leaving

  Future<void> _done({bool enter = false, bool over = false}) async {
    if (_busy) return;
    HapticFeedback.selectionClick();
    final changed = _main.text != _was || _main.restyled;
    if (changed || enter || over) {
      setState(() => _busy = true);
      final why = await DuoFieldText.instance.put({
        'id': field['id'],
        'text': _main.text,
        'at': max(0, _main.selection.extentOffset),
        if (_main.rich) 'runs': _main.runs,
        if (enter) 'enter': true,
        if (over) 'over': true,
      });
      if (!mounted) return;
      final newer = why == 'changed' ? await _newer() : null;
      if (!mounted) return;
      setState(() => _busy = false);
      if (newer != null) return _bothTexts(newer, written: changed);
      if (why != null) {
        final next = await _notPut(why);
        if (!mounted || next == _Next.edit) return;
        if (next == _Next.over) return _done(enter: enter, over: true);
      }
      if (why != null) enter = false;
    }
    _leave(keyboard: !enter);
  }

  void _leave({required bool keyboard}) {
    duoEditorOpen = false;
    if (!keyboard) {
      DuoKeyboardHooks.close?.call();
      // Going back gives the session's field the focus again.
      WidgetsBinding.instance
          .addPostFrameCallback((_) => DuoKeyboardHooks.close?.call());
    }
    Navigator.of(context).pop();
    if (keyboard) {
      // It goes over to the session's field by itself, unless it was away.
      if (MediaQueryData.fromView(View.of(context)).viewInsets.bottom <= 0) {
        DuoKeyboardHooks.open?.call();
      }
    }
  }

  /// What is in the field now. Null if it can't be told, or it isn't this one.
  Future<Map<String, dynamic>?> _newer() async {
    final m = await DuoFieldText.instance.read(again: field['id']);
    final same = m != null &&
        m['ok'] == true &&
        m['text'] is String &&
        m['blind'] != true &&
        m['secret'] != true &&
        m['app'] == field['app'] &&
        (m['line'] == true) == _line;
    return same ? m : null;
  }

  /// The text changed on the Mac meanwhile. Says so; then the main tab has the
  /// Mac's text, and what was [written] here gets a tab of its own.
  Future<void> _bothTexts(Map<String, dynamic> newer,
      {required bool written}) async {
    await showCupertinoDialog<void>(
      context: context,
      builder: (ctx) => CupertinoTheme(
        data: CupertinoThemeData(
            brightness: MediaQuery.platformBrightnessOf(ctx)),
        child: CupertinoAlertDialog(
          title: const Text('The text changed on the Mac'),
          content: Text(written
              ? 'Someone or something changed this field while you were '
                  'editing, so your text wasn\'t put in.\n\nNext you\'ll see two '
                  'tabs: the Mac\'s text as it is now, and yours. Copy what you '
                  'need from one to the other, then go back from the Mac\'s tab. '
                  'Your tab is gone after that.'
              : 'Someone or something changed this field while the editor was '
                  'open, so nothing was sent.\n\nNext you\'ll see the Mac\'s text '
                  'as it is now.'),
          actions: [
            CupertinoDialogAction(
                isDefaultAction: true,
                onPressed: () => Navigator.of(ctx).pop(),
                child: Text(written ? 'Show Both Texts' : 'Show the Text')),
          ],
        ),
      ),
    );
    if (!mounted) return;
    final mine = _main;
    setState(() {
      if (written) _kept.add(mine);
      field = newer;
      _tab = 0;
      _load();
    });
    if (!written) {
      WidgetsBinding.instance.addPostFrameCallback((_) => mine.dispose());
    }
    _toTop(0);
    _focus.requestFocus();
  }

  void _toTop(double at) => WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _scroll.hasClients) {
          _scroll.jumpTo(min(at, _scroll.position.maxScrollExtent));
        }
      });

  void _show(int tab) {
    if (tab == _tab) return;
    HapticFeedback.selectionClick();
    ContextMenuController.removeAny(); // Paste and so on, of the other text
    if (_scroll.hasClients) _scrolled[_text] = _scroll.offset;
    _moved.reset();
    setState(() => _tab = tab);
    _toTop(_scrolled[_text] ?? 0);
  }

  /// Your own text after all, in one go: asks first, then puts it in the field
  /// and closes (the owner, 2026-12-26 and 27). If the Mac can't take it, the editor
  /// stays, with your text in the Mac's tab.
  Future<void> _useThis() async {
    final mine = _text;
    final yes = await showCupertinoDialog<bool>(
      context: context,
      builder: (ctx) => CupertinoTheme(
        data: CupertinoThemeData(
            brightness: MediaQuery.platformBrightnessOf(ctx)),
        child: CupertinoAlertDialog(
          title: const Text('Replace the Mac\'s text?'),
          content: const Text(
              'Your text goes into the field on the Mac, in place of what is '
              'there now, and the editor closes.'),
          actions: [
            CupertinoDialogAction(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: const Text('Cancel')),
            CupertinoDialogAction(
                isDestructiveAction: true,
                onPressed: () => Navigator.of(ctx).pop(true),
                child: const Text('Replace')),
          ],
        ),
      ),
    );
    if (yes != true || !mounted) return;
    _main.takeFrom(mine);
    _show(0);
    await _done();
  }

  /// It didn't get there: never lose what was written.
  Future<_Next> _notPut(String why) async {
    // Newer text on the Mac is only replaced if you say so.
    final over = switch (why) {
      'changed' => 'Replace the Mac\'s Text',
      'place' => 'Put It at the Cursor',
      'enter' => 'Press Return',
      'again' => 'Add It at the Cursor',
      _ => null,
    };
    final next = await showCupertinoDialog<_Next>(
      context: context,
      builder: (ctx) => CupertinoTheme(
          // The page's, not the app's own light or dark.
          data: CupertinoThemeData(
              brightness: MediaQuery.platformBrightnessOf(ctx)),
          child: CupertinoAlertDialog(
            title: Text(switch (why) {
              'unsure' => 'The text may not be all there',
              'enter' => 'Return wasn\'t pressed',
              'lost' => 'The Mac didn\'t answer',
              _ => 'The text wasn\'t put back',
            }),
            content: Text(switch (why) {
              'moved' || 'gone' => 'That text field isn\'t in use anymore.',
              'lost' =>
                'The text may be in the field already. Look at it before you '
                    'try again.',
              'refused' => 'This app doesn\'t let its text be changed.',
              'locked' => 'The Mac is locked.',
              'unsure' =>
                'The field doesn\'t show what you wrote. Look at it before you '
                    'go on.',
              'enter' =>
                'The Mac can\'t tell if the text is in the right place. Look at '
                    'the field first.',
              'again' =>
                'What you wrote before is already in the field. This would be '
                    'added to it.',
              'place' => 'The cursor is somewhere else on the Mac now.',
              _ => 'The text in this field changed on the Mac while you were '
                  'editing.',
            }),
            actions: [
              CupertinoDialogAction(
                  isDefaultAction: true,
                  onPressed: () => Navigator.of(ctx).pop(_Next.edit),
                  child: const Text('Keep Editing')),
              if (over != null)
                CupertinoDialogAction(
                    isDestructiveAction: why == 'changed',
                    onPressed: () => Navigator.of(ctx).pop(_Next.over),
                    child: Text(over)),
              CupertinoDialogAction(
                  onPressed: () {
                    // A password stays out of the clipboard.
                    if (!_secret) {
                      Clipboard.setData(ClipboardData(text: _main.text));
                    }
                    Navigator.of(ctx).pop(_Next.leave);
                  },
                  child: Text(_secret ? 'Go Back' : 'Copy It and Go Back')),
            ],
          )),
    );
    return next ?? _Next.edit;
  }

  // ---------------------------------------------------------------- the page

  void _showPanel(bool on) {
    HapticFeedback.selectionClick();
    // Read only: no keyboard, but still in use, so you see what is selected.
    setState(() => _panel = on);
    if (!_focus.hasFocus) _focus.requestFocus();
  }

  Widget _glassCircle(Widget icon, String label, VoidCallback onTap) =>
      DuoRailCircle(icon: icon, label: label, onTap: onTap, glass: true);

  /// Only the main tab goes back.
  Widget _onlyMain(Widget button) => _tab == 0
      ? button
      : GestureDetector(
          onTap: () => showToast('Go back from the Mac\'s tab'),
          child: Opacity(
              opacity: 0.35,
              child: AbsorbPointer(child: ExcludeSemantics(child: button))));

  Widget _column(bool dark) =>
      Column(mainAxisSize: MainAxisSize.min, children: [
        _onlyMain(_glassCircle(
            const DuoSvgIcon(_kBack, width: 24), 'Back to the Mac', _done)),
        if (_enter) ...[
          const SizedBox(height: 10),
          _onlyMain(Semantics(
            button: true,
            label: 'Return',
            child: GestureDetector(
              onTap: () => _done(enter: true),
              child: Container(
                width: kDuoCapsuleWidth,
                height: kDuoCapsuleWidth,
                decoration: const BoxDecoration(
                    color: Color(0xFF0A7AFF), shape: BoxShape.circle),
                child: const Icon(Icons.keyboard_return,
                    color: Colors.white, size: kDuoRailIconSize),
              ),
            ),
          )),
        ],
        const SizedBox(height: 10),
        DuoRailCapsule(glass: true, children: [
          for (final (svg, label, can, go) in [
            (DuoSvg.undo, 'Undo', _text.canUndo, _text.undo),
            (DuoSvg.redo, 'Redo', _text.canRedo, _text.redo),
          ])
            Opacity(
              opacity: can ? 1 : 0.35,
              child: DuoRailButton(
                  icon: DuoSvgIcon(svg, width: kDuoRailIconSize),
                  label: label,
                  onTap: go),
            ),
        ]),
      ]);

  /// Also there for plain text (the owner missed the row), but gray, and a tap says
  /// why.
  VoidCallback _styled(VoidCallback go) => _text.rich
      ? go
      : () => showToast(field['blind'] == true
          ? "This app doesn't share how its text looks"
          : 'This is plain text: it can\'t have fonts or bold');

  Widget _bar() {
    DuoGlassItem mark(String t, String label, DuoMark m, TextStyle s) =>
        DuoGlassItem(
            text: t,
            textStyle: s.copyWith(fontSize: 18),
            label: label,
            active: _text.rich && _text.has(m),
            onLift: true,
            onTap: _styled(() => _text.toggle(m)));
    return Row(mainAxisSize: MainAxisSize.min, children: [
      DuoGlassCircle(
          width: 46,
          item: DuoGlassItem(
              text: 'Aa',
              textStyle:
                  const TextStyle(fontSize: 18, fontWeight: FontWeight.w500),
              label: 'Text style',
              active: _panel,
              onLift: true,
              onTap: _styled(() => _showPanel(!_panel)))),
      const SizedBox(width: 6),
      DuoGlassPill(itemWidth: 38, padding: 6, items: [
        mark('B', 'Bold', DuoMark.bold,
            const TextStyle(fontWeight: FontWeight.w700)),
        mark(
            'I',
            'Italic',
            DuoMark.italic,
            const TextStyle(
                fontFamily: 'Georgia',
                fontStyle: FontStyle.italic,
                fontWeight: FontWeight.w400)),
        mark(
            'U',
            'Underline',
            DuoMark.under,
            const TextStyle(
                decoration: TextDecoration.underline,
                fontWeight: FontWeight.w400)),
      ]),
      const SizedBox(width: 6),
      DuoGlassCircle(
          width: 46,
          item: DuoGlassItem(
              icon: const Icon(Icons.format_list_bulleted, size: kDuoGlassIcon),
              label: 'Bulleted list',
              active: _text.rich && _text.list == false,
              onLift: true,
              onTap: _styled(() => _text.toggleList(numbers: false)))),
    ]);
  }

  static const _tabsHeight = 44.0;

  Widget _tabs(bool dark) => SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        // The page's light or dark, not the app's.
        child: CupertinoTheme(
            data: CupertinoThemeData(
                brightness: dark ? Brightness.dark : Brightness.light),
            child: CupertinoSlidingSegmentedControl<int>(
              groupValue: _tab,
              onValueChanged: (t) => _show(t ?? 0),
              children: {
                for (var i = 0; i <= _kept.length; i++)
                  i: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Text(
                        i == 0
                            ? 'On the Mac'
                            : _kept.length == 1
                                ? 'From $duoDeviceWord'
                                : 'From $duoDeviceWord $i',
                        style: TextStyle(
                            fontSize: 14,
                            fontWeight:
                                i == _tab ? FontWeight.w600 : FontWeight.w400,
                            color:
                                dark ? Colors.white : const Color(0xFF1C1C1E))),
                  ),
              },
            )),
      );

  Widget _field(bool dark, double minHeight) {
    final ink = dark ? Colors.white : const Color(0xFF111111);
    return TextField(
      key: _fieldKey,
      controller: _text,
      focusNode: _focus,
      // The page around it scrolls.
      scrollPhysics: _secret ? null : const NeverScrollableScrollPhysics(),
      maxLines: _secret ? 1 : null,
      obscureText: _secret,
      keyboardType: _secret ? TextInputType.text : TextInputType.multiline,
      // Always the plain return key: Enter on the Mac is the blue button.
      readOnly: _panel || _again,
      showCursor: true,
      onTap: _panel ? () => _showPanel(false) : null,
      textInputAction: TextInputAction.newline,
      onEditingComplete: () {}, // return in a password: nothing
      keyboardAppearance: dark ? Brightness.dark : Brightness.light,
      autocorrect: !_line && !_secret,
      enableSuggestions: !_secret,
      smartDashesType: _line ? SmartDashesType.disabled : null,
      smartQuotesType: _line ? SmartQuotesType.disabled : null,
      textCapitalization:
          _line ? TextCapitalization.none : TextCapitalization.sentences,
      inputFormatters: [
        if (_line) FilteringTextInputFormatter.deny(RegExp('[\r\n]')),
        if (_text.rich) DuoListTyping(),
      ],
      cursorColor: const Color(0xFF0A7AFF),
      style: TextStyle(
          color: ink,
          fontSize: DuoTextController.shown,
          height: 24 / 17,
          letterSpacing: 0),
      // Else every line is as high as one of normal text, and a title runs into
      // the line above it (the owner, build 105).
      strutStyle: _text.rich ? StrutStyle.disabled : null,
      decoration: InputDecoration(
        border: InputBorder.none,
        enabledBorder: InputBorder.none,
        focusedBorder: InputBorder.none,
        filled: false,
        isCollapsed: true,
        hintText: _secret ? 'Password' : null,
        hintStyle: const TextStyle(color: Color(0xFF8E8E93)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final dark = mq.platformBrightness == Brightness.dark;
    final page = dark ? Colors.black : Colors.white; // as iOS's own
    final inset = mq.viewInsets.bottom;
    if (inset > 120) _keyboard = inset;
    final panelH = max(290.0, _keyboard);
    // With a Bluetooth keyboard the bar is at the bottom.
    final bar = !_line && !_secret && (_focus.hasFocus || _panel);
    // A regular iPhone on its side has room for it beside the text only.
    final beside = duoWidePhone(mq.size);
    final bottom = _panel && !beside
        ? panelH
        : inset > 0 || !bar
            ? inset
            : mq.viewPadding.bottom;
    final right = duoRailColumnWidth(mq);
    final top = max(mq.padding.top + 8, 18.0);
    final left = max(20.0, mq.padding.left + 12);
    final tabs = _kept.isEmpty ? 0.0 : top + _tabsHeight;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
      child: Theme(
        data: dark ? ThemeData.dark() : ThemeData.light(),
        child: DuoGlassDark(
            dark: dark,
            child: Material(
              color: page,
              child: Stack(children: [
                if (tabs > 0)
                  Positioned(
                      left: 0,
                      right: 0,
                      top: top,
                      child: CustomSingleChildLayout(
                          delegate: _TabsPlace(
                              left, right + (_panel && beside ? _kBeside : 0)),
                          child: _tabs(dark))),
                Positioned(
                  left: 0,
                  right: right + (_panel && beside ? _kBeside : 0),
                  top: tabs,
                  bottom: bottom + (bar ? kDuoGlassHeight + 14 : 0),
                  child: LayoutBuilder(
                    builder: (_, box) => SingleChildScrollView(
                      controller: _scroll,
                      physics: const AlwaysScrollableScrollPhysics(
                          parent: BouncingScrollPhysics()),
                      // As in iOS: scroll, and the keyboard makes room.
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTapUp: (d) {
                          // Below the last line. Not the tap on Select All in the
                          // menu over it, which arrives here too.
                          final f =
                              _fieldKey.currentContext?.findRenderObject();
                          if (f is! RenderBox ||
                              f.globalToLocal(d.globalPosition).dy <
                                  f.size.height ||
                              _moved.elapsedMilliseconds < 200) return;
                          if (_panel) _showPanel(false);
                          _focus.requestFocus();
                          _text.selection = TextSelection.collapsed(
                              offset: _text.text.length);
                        },
                        child: Container(
                          constraints: BoxConstraints(minHeight: box.maxHeight),
                          padding: EdgeInsets.fromLTRB(
                              left, tabs > 0 ? 0 : top, 12, 24),
                          alignment: Alignment.topLeft,
                          child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('${field['app'] ?? ''}',
                                    style: TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w600,
                                        color: dark
                                            ? const Color(0xFFAEAEB2)
                                            : const Color(0xFF5E5E63))),
                                if (_tab > 0)
                                  CupertinoButton(
                                      padding: const EdgeInsets.only(top: 6),
                                      minSize: 36,
                                      onPressed: _useThis,
                                      child: const Text('Use This Text',
                                          style: TextStyle(
                                              fontSize: 16,
                                              color: Color(0xFF0A7AFF)))),
                                const SizedBox(height: 14),
                                _field(dark, box.maxHeight),
                              ]),
                        ),
                      ),
                    ),
                  ),
                ),
                if (bar)
                  Positioned(
                      left: 8,
                      bottom: bottom + 8,
                      child: Opacity(
                          opacity: _text.rich ? 1 : 0.45,
                          // Down: the keyboard goes, as in a session.
                          child: GestureDetector(
                              onVerticalDragUpdate: (d) {
                                if (d.delta.dy > 0) _focus.unfocus();
                              },
                              child: _bar()))),
                if (_panel)
                  Positioned(
                      left: beside ? null : 0,
                      right: beside ? right : 0,
                      width: beside ? _kBeside : null,
                      top: beside ? 10 : null,
                      bottom: 0,
                      height: beside ? null : panelH,
                      child: _StylePanel(
                          text: _text,
                          dark: dark,
                          close: () => _showPanel(false))),
                Positioned(
                  top: duoEditorTop(mq),
                  right: right - duoRailLeft(mq) - kDuoCapsuleWidth,
                  child: _column(dark),
                ),
                if (_busy)
                  const Positioned.fill(
                    child: AbsorbPointer(
                      child: ColoredBox(
                        color: Color(0x22000000),
                        child:
                            Center(child: CircularProgressIndicator.adaptive()),
                      ),
                    ),
                  ),
              ]),
            )),
      ),
    );
  }
}

/// The width of [_StylePanel] beside the text.
const double _kBeside = 350;

/// The tabs: in the middle of the screen (the owner, 2026-12-26), or as far to the
/// left as it takes to stay clear of what is on the right.
class _TabsPlace extends SingleChildLayoutDelegate {
  final double left, right;
  const _TabsPlace(this.left, this.right);

  @override
  Size getSize(BoxConstraints c) =>
      Size(c.maxWidth, _DuoEditorState._tabsHeight);
  @override
  BoxConstraints getConstraintsForChild(BoxConstraints c) =>
      BoxConstraints(maxWidth: max(0, c.maxWidth - left - right));
  @override
  Offset getPositionForChild(Size size, Size child) => Offset(
      max(
          left,
          min((size.width - child.width) / 2,
              size.width - right - child.width)),
      0);
  @override
  bool shouldRelayout(_TabsPlace oldDelegate) =>
      left != oldDelegate.left || right != oldDelegate.right;
}

/// Fonts and formatting, where the keyboard was.
class _StylePanel extends StatelessWidget {
  final DuoTextController text;
  final bool dark;
  final VoidCallback close;
  const _StylePanel(
      {required this.text, required this.dark, required this.close});

  Color get _ink => dark ? Colors.white : const Color(0xFF1C1C1E);
  Color get _tile => dark ? const Color(0xFF3A3A3C) : Colors.white;

  Widget _seg(List<(Widget, String, bool, VoidCallback)> items) => Expanded(
        child: Container(
          height: 46,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
              color: _tile, borderRadius: BorderRadius.circular(12)),
          child: Row(children: [
            for (final (w, label, on, tap) in items)
              Expanded(
                child: Semantics(
                  button: true,
                  selected: on,
                  label: label,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () {
                      HapticFeedback.selectionClick();
                      tap();
                    },
                    child: Container(
                      color: on ? const Color(0xFF0A7AFF) : null,
                      alignment: Alignment.center,
                      child: IconTheme(
                        data: IconThemeData(
                            size: 22, color: on ? Colors.white : _ink),
                        child: DefaultTextStyle(
                            style: TextStyle(
                                fontSize: 19, color: on ? Colors.white : _ink),
                            child: w),
                      ),
                    ),
                  ),
                ),
              ),
          ]),
        ),
      );

  void _style(DuoLook Function(DuoLook) f) => text.change(f, lines: true);

  Future<void> _pickFont(BuildContext context) async {
    final box = context.findRenderObject() as RenderBox;
    final at = box.localToGlobal(Offset.zero) & box.size;
    final now = text.look.font;
    final f = await showMenu<String>(
      context: context,
      color: dark ? const Color(0xFF3A3A3C) : null,
      surfaceTintColor: Colors.transparent,
      position: RelativeRect.fromLTRB(at.left, at.top - 200, 200, at.bottom),
      items: [
        for (final n in {
          if (now.isNotEmpty && !now.startsWith('.')) now,
          ..._fonts
        })
          PopupMenuItem(
              value: n,
              height: 42,
              child: Text(n,
                  style: TextStyle(
                      fontFamily: n,
                      fontSize: 17,
                      fontWeight:
                          n == now ? FontWeight.bold : FontWeight.normal))),
      ],
    );
    if (f != null) text.change((l) => l.copy(font: f));
  }

  @override
  Widget build(BuildContext context) {
    final l = text.look, base = text.base;
    final fixed =
        ['Menlo', 'Courier', 'Courier New', 'Monaco'].contains(l.font);
    final kind = l.size >= base.size * 1.8
        ? 'Title'
        : l.size >= base.size * 1.3
            ? 'Heading'
            : fixed
                ? 'Fixed width'
                : 'Body';
    Widget style(String n, TextStyle s, DuoLook Function(DuoLook) f) {
      final on = n == kind;
      return GestureDetector(
        onTap: () {
          HapticFeedback.selectionClick();
          _style(f);
        },
        child: Container(
          height: 44,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          alignment: Alignment.center,
          decoration: BoxDecoration(
              color:
                  on ? (dark ? Colors.white : const Color(0xFF1C1C1E)) : null,
              borderRadius: BorderRadius.circular(12)),
          child: Text(n,
              style: s.copyWith(
                  color: on ? (dark ? Colors.black : Colors.white) : _ink)),
        ),
      );
    }

    void size(double by) =>
        text.change((l) => l.copy(size: (l.size + by).clamp(6, 96).toDouble()));
    final z = l.size;
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 12, 18, 12),
      decoration: BoxDecoration(
          color: dark ? const Color(0xFF2C2C2E) : const Color(0xFFE9E9EE),
          borderRadius: const BorderRadius.vertical(top: Radius.circular(26))),
      child: SingleChildScrollView(
        child: Column(children: [
          Row(children: [
            Text('Text style',
                style: TextStyle(
                    color: _ink, fontSize: 17, fontWeight: FontWeight.w600)),
            const Spacer(),
            Semantics(
              button: true,
              label: 'Back to the keyboard',
              child: GestureDetector(
                onTap: close,
                child: Container(
                  width: 44,
                  height: 36,
                  decoration: BoxDecoration(
                      color: _tile, borderRadius: BorderRadius.circular(18)),
                  child: Icon(Icons.close, size: 20, color: _ink),
                ),
              ),
            ),
          ]),
          const SizedBox(height: 10),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(children: [
              style(
                  'Title',
                  const TextStyle(fontSize: 23, fontWeight: FontWeight.w700),
                  (l) =>
                      l.copy(font: base.font, size: base.size * 2, bold: true)),
              style(
                  'Heading',
                  const TextStyle(fontSize: 19, fontWeight: FontWeight.w600),
                  (l) => l.copy(
                      font: base.font,
                      size: (base.size * 1.5).roundToDouble(),
                      bold: true)),
              style('Body', const TextStyle(fontSize: 17),
                  (l) => l.copy(font: base.font, size: base.size, bold: false)),
              style(
                  'Fixed width',
                  const TextStyle(fontSize: 15, fontFamily: 'Menlo'),
                  (l) => l.copy(font: 'Menlo', size: base.size, bold: false)),
            ]),
          ),
          const SizedBox(height: 10),
          Row(children: [
            _seg([
              (
                const Text('B', style: TextStyle(fontWeight: FontWeight.bold)),
                'Bold',
                text.has(DuoMark.bold),
                () => text.toggle(DuoMark.bold)
              ),
              (
                const Text('I',
                    style: TextStyle(
                        fontFamily: 'Georgia', fontStyle: FontStyle.italic)),
                'Italic',
                text.has(DuoMark.italic),
                () => text.toggle(DuoMark.italic)
              ),
              (
                const Text('U',
                    style: TextStyle(decoration: TextDecoration.underline)),
                'Underline',
                text.has(DuoMark.under),
                () => text.toggle(DuoMark.under)
              ),
              (
                const Text('S',
                    style: TextStyle(decoration: TextDecoration.lineThrough)),
                'Strikethrough',
                text.has(DuoMark.strike),
                () => text.toggle(DuoMark.strike)
              ),
            ]),
            const SizedBox(width: 10),
            _seg([
              (
                const Icon(Icons.format_list_bulleted),
                'Bulleted list',
                text.list == false,
                () => text.toggleList(numbers: false)
              ),
              (
                const Icon(Icons.format_list_numbered),
                'Numbered list',
                text.list == true,
                () => text.toggleList(numbers: true)
              ),
            ]),
          ]),
          const SizedBox(height: 10),
          Row(children: [
            Expanded(
              child: Builder(
                builder: (ctx) => GestureDetector(
                  onTap: () => _pickFont(ctx),
                  child: Container(
                    height: 46,
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    decoration: BoxDecoration(
                        color: _tile, borderRadius: BorderRadius.circular(12)),
                    child: Row(children: [
                      Expanded(
                        child: Text(
                            l.font.isEmpty || l.font.startsWith('.')
                                ? 'System'
                                : l.font,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: _ink, fontSize: 16)),
                      ),
                      const Text('Font',
                          style: TextStyle(
                              color: Color(0xFF8E8E93), fontSize: 16)),
                    ]),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 10),
            _seg([
              (
                const Text('A', style: TextStyle(fontSize: 14)),
                'Smaller text',
                false,
                () => size(-1)
              ),
              (
                Text(z == z.roundToDouble() ? '${z.round()}' : '$z',
                    style: const TextStyle(fontSize: 16)),
                'Text size',
                false,
                () {}
              ),
              (
                const Text('A', style: TextStyle(fontSize: 22)),
                'Larger text',
                false,
                () => size(1)
              ),
            ]),
          ]),
        ]),
      ),
    );
  }
}
