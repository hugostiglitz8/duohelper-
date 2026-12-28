// DuoDesk: choosing the modifier pill's buttons (Settings > Pill Buttons): the set
// for all apps, sets for single apps, and what each button holds.
// Changes count at once; the pill itself is in duo_pill.dart.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/duo/duo_actions.dart';
import 'package:flutter_hbb/duo/duo_apps.dart';
import 'package:flutter_hbb/duo/duo_library.dart';
import 'package:flutter_hbb/duo/duo_pill.dart';
import 'package:flutter_hbb/models/input_model.dart';
import 'package:flutter_hbb/models/model.dart';

/// More don't fit under a thumb.
const kDuoPillMost = 10;

void showDuoPillSheet(BuildContext context, FFI ffi) {
  duoCover(true); // our buttons would show through the sheet
  showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    backgroundColor: const Color(0xFF1C1C1E),
    shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
    builder: (_) => SizedBox(
      height: MediaQuery.of(context).size.height * 0.9,
      child: SafeArea(
        child: Material(
            type: MaterialType.transparency, child: DuoPillEditor(ffi: ffi)),
      ),
    ),
  ).whenComplete(() {
    duoCover(false);
    DuoPill.instance.tidy(); // swiped away with a button half made
  });
}

enum _Page { set, button, apps }

class DuoPillEditor extends StatefulWidget {
  final FFI ffi;
  const DuoPillEditor({super.key, required this.ffi});

  @override
  State<DuoPillEditor> createState() => _DuoPillEditorState();
}

class _DuoPillEditorState extends State<DuoPillEditor> {
  final pill = DuoPill.instance;
  _Page _page = _Page.set;
  late String _app = pill.keyFor(DuoAppsLink.instance.front);
  int _at = 0; // the button being changed

  bool get mac => duoIsMac(widget.ffi);
  List<DuoPillButton> get _buttons => pill.sets[_app] ?? [];

  String _name(String app) => app.isEmpty ? 'All Apps' : pill.names[app] ?? app;

  void _change(List<DuoPillButton> b) =>
      setState(() => pill.setButtons(_app, b));

  void _go(_Page p) {
    HapticFeedback.selectionClick();
    setState(() => _page = p);
  }

  void _add(DuoApp a) {
    // Start from what is there now.
    pill.setButtons(a.id, [...pill.sets['']!], name: a.name);
    _app = a.id;
    _go(_Page.set);
  }

  /// A button left empty isn't one.
  void _done() {
    pill.tidy();
    _go(_Page.set);
  }

  @override
  Widget build(BuildContext context) => switch (_page) {
        _Page.set => _set(),
        _Page.button => _button(),
        _Page.apps => _apps(),
      };

  // -------------------------------------------------------------- parts

  Widget _head(String t, {VoidCallback? back}) => Padding(
        padding: const EdgeInsets.fromLTRB(12, 14, 12, 6),
        child: Row(children: [
          if (back != null)
            IconButton(
                onPressed: back,
                tooltip: 'Back',
                icon: const Icon(Icons.chevron_left,
                    color: Colors.white, size: 30))
          else
            const SizedBox(width: 8),
          Expanded(
            child: Text(t,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    color: Colors.white,
                    fontSize: 22,
                    fontWeight: FontWeight.w600)),
          ),
          TextButton(
            onPressed: back ?? () => Navigator.of(context).pop(),
            style: TextButton.styleFrom(
                backgroundColor: Colors.white12,
                shape: const StadiumBorder(),
                padding:
                    const EdgeInsets.symmetric(horizontal: 20, vertical: 10)),
            child: const Text('Done',
                style: TextStyle(color: Colors.white, fontSize: 17)),
          ),
        ]),
      );

  Widget _title(String t) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
        child: Text(t,
            style: const TextStyle(
                color: Colors.white,
                fontSize: 17,
                fontWeight: FontWeight.w600)),
      );

  Widget _note(String t) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
        child: Text(t,
            style: const TextStyle(color: Colors.white54, fontSize: 14)),
      );

  Widget _wide(String t, IconData icon, VoidCallback onTap,
          {Color color = Colors.white}) =>
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 6, 20, 6),
        child: Material(
          color: Colors.white10,
          borderRadius: BorderRadius.circular(22),
          child: InkWell(
            borderRadius: BorderRadius.circular(22),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 13, horizontal: 16),
              child:
                  Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                Icon(icon, color: color, size: 22),
                const SizedBox(width: 10),
                Flexible(
                    child: Text(t,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: color, fontSize: 17))),
              ]),
            ),
          ),
        ),
      );

  /// Something to switch on or off.
  Widget _pick(Widget child, bool on, VoidCallback onTap,
          {double height = 40, String? label}) =>
      Semantics(
        label: label,
        button: true,
        selected: on,
        child: GestureDetector(
          onTap: () {
            HapticFeedback.selectionClick();
            onTap();
          },
          child: Container(
            constraints: BoxConstraints(minWidth: 40, minHeight: height),
            padding: const EdgeInsets.symmetric(horizontal: 11),
            decoration: BoxDecoration(
                color: on ? const Color(0xFF0A84FF) : Colors.white12,
                borderRadius: BorderRadius.circular(11)),
            child: Center(widthFactor: 1, heightFactor: 1, child: child),
          ),
        ),
      );

  Widget _text(String t) =>
      Text(t, style: const TextStyle(color: Colors.white, fontSize: 16));

  Widget _wrap(List<Widget> w) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: Wrap(spacing: 7, runSpacing: 7, children: w),
      );

  // -------------------------------------------------------------- a set

  Widget _set() {
    final b = _buttons;
    final link = DuoAppsLink.instance;
    final front = link.apps.where((a) => a.id == link.front).firstOrNull;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _head('Modifier Pill'),
      SizedBox(
        height: 46,
        child: ListView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.fromLTRB(20, 3, 20, 3),
          children: [
            for (final app in pill.sets.keys) ...[
              _pick(
                  Row(mainAxisSize: MainAxisSize.min, children: [
                    if (app.isNotEmpty) ...[
                      DuoAppIcon(id: app, name: _name(app), size: 22),
                      const SizedBox(width: 7),
                    ],
                    _text(_name(app)),
                  ]),
                  app == _app,
                  () => setState(() => _app = app)),
              const SizedBox(width: 7),
            ],
            _pick(
                Row(mainAxisSize: MainAxisSize.min, children: [
                  const Icon(Icons.add, color: Colors.white, size: 20),
                  const SizedBox(width: 4),
                  _text('App'),
                ]),
                false,
                () => _go(_Page.apps),
                label: 'Add an app'),
          ],
        ),
      ),
      _note(_app.isEmpty
          ? 'For every app that has no buttons of its own.'
          : 'Shows while ${_name(_app)} is in front.'),
      Expanded(
        child: ReorderableListView(
          buildDefaultDragHandles: false,
          proxyDecorator: (child, _, __) =>
              Material(color: const Color(0xFF3A3A3C), child: child),
          onReorder: (from, to) {
            final l = [...b];
            final x = l.removeAt(from);
            l.insert(to > from ? to - 1 : to, x);
            _change(l);
          },
          footer:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (b.isEmpty)
              _note(_app.isEmpty
                  ? 'No buttons, so no pill.'
                  : 'No buttons, so no pill in ${_name(_app)}.'),
            if (b.length < kDuoPillMost)
              _wide('Add Button', Icons.add, () {
                pill.setButtons(_app, [...b, DuoPillButton()]);
                _at = b.length;
                _go(_Page.button);
              }),
            if (_app.isEmpty &&
                front != null &&
                !pill.sets.containsKey(front.id))
              _wide('Different Buttons for ${front.name}',
                  Icons.library_add_outlined, () => _add(front)),
            if (_app.isNotEmpty)
              _wide('Use the Same as All Apps', Icons.delete_outline, () {
                final gone = _app;
                _app = '';
                setState(() => pill.setButtons(gone, null));
              }, color: const Color(0xFFFF6961))
            else
              _wide('Back to the First Ones', Icons.restart_alt,
                  () => _change(duoPillDefaults())),
            const SizedBox(height: 16),
          ]),
          children: [
            for (final (i, x) in b.indexed)
              ListTile(
                key: ObjectKey(x),
                contentPadding: const EdgeInsets.only(left: 20, right: 8),
                leading: _face(x, 42),
                title: Text(x.text(mac: mac),
                    style: const TextStyle(color: Colors.white, fontSize: 17)),
                subtitle: Text(
                    x.stays ? 'Hold, or tap to keep it down' : 'Hold',
                    style:
                        const TextStyle(color: Colors.white54, fontSize: 13)),
                onTap: () {
                  _at = i;
                  _go(_Page.button);
                },
                trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                  IconButton(
                      tooltip: 'Remove',
                      onPressed: () => _change([...b]..removeAt(i)),
                      icon: const Icon(Icons.remove_circle_outline,
                          color: Color(0xFFFF6961))),
                  ReorderableDragStartListener(
                      index: i,
                      child: const Padding(
                        padding: EdgeInsets.all(10),
                        child: Icon(Icons.drag_handle, color: Colors.white54),
                      )),
                ]),
              ),
          ],
        ),
      ),
    ]);
  }

  Widget _face(DuoPillButton b, double size) => Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration:
            const BoxDecoration(color: Colors.white12, shape: BoxShape.circle),
        child: DuoPillFace(button: b, mac: mac, color: Colors.white),
      );

  // -------------------------------------------------------------- a button

  Widget _button() {
    final b = _buttons[_at];
    void put(
        {List<int>? mods,
        List<int>? keys,
        MouseButtons? mouse,
        bool noMouse = false,
        bool? stays}) {
      _change([..._buttons]..[_at] = DuoPillButton(
          mods: mods ?? b.mods,
          keys: keys ?? b.keys,
          mouse: noMouse ? null : mouse ?? b.mouse,
          stays: stays ?? b.stays));
    }

    List<int> flip(List<int> l, int k) =>
        l.contains(k) ? ([...l]..remove(k)) : [...l, k];

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _head('Button', back: _done),
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 4),
        child: Row(children: [
          _face(b, 54),
          const SizedBox(width: 14),
          Expanded(
              child: Text(b.text(mac: mac),
                  style: const TextStyle(color: Colors.white, fontSize: 18))),
        ]),
      ),
      Expanded(
        child: ListView(padding: const EdgeInsets.only(bottom: 20), children: [
          _title('Modifiers'),
          _wrap([
            for (final m in kDuoMods)
              _pick(
                  _text(mac
                      ? '${duoKeyName(m)} ${duoModName(m)}'
                      : duoModName(m, mac: false)),
                  b.mods.contains(m),
                  () => put(mods: flip(b.mods, m))),
          ]),
          _title('Mouse Button'),
          _wrap([
            _pick(_text('None'), b.mouse == null, () => put(noMouse: true)),
            for (final (m, t) in const [
              (MouseButtons.left, 'Left'),
              (MouseButtons.right, 'Right'),
              (MouseButtons.wheel, 'Middle'),
              (MouseButtons.back, 'Back'),
              (MouseButtons.forward, 'Forward'),
            ])
              _pick(_text(t), b.mouse == m, () => put(mouse: m)),
          ]),
          const SizedBox(height: 10),
          SwitchListTile.adaptive(
            contentPadding: const EdgeInsets.symmetric(horizontal: 20),
            title: const Text('Tap Keeps It Down',
                style: TextStyle(color: Colors.white, fontSize: 17)),
            subtitle: const Text(
                'Until you tap it again. Holding always works.',
                style: TextStyle(color: Colors.white54, fontSize: 13)),
            value: b.stays,
            onChanged: (v) => put(stays: v),
          ),
          _title('Keys'),
          for (final row in kDuoPillKeys)
            Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: _wrap([
                for (final (code, name) in row)
                  _pick(
                      _text(duoKeyName(code, mac: mac)),
                      b.keys.contains(code),
                      () => put(keys: flip(b.keys, code)),
                      label: name),
              ]),
            ),
        ]),
      ),
    ]);
  }

  // -------------------------------------------------------------- an app

  Widget _apps() {
    final link = DuoAppsLink.instance;
    final open = [
      for (final a in link.apps)
        if (!pill.sets.containsKey(a.id)) a
    ];
    final seen = {...pill.sets.keys, ...open.map((a) => a.id)};
    final rest = [
      for (final a in DuoLibrary.instance.apps)
        if (seen.add(a.id)) DuoApp(a.id, a.name)
    ];
    Widget row(DuoApp a) => ListTile(
          leading: DuoAppIcon(id: a.id, name: a.name, size: 32),
          title: Text(a.name,
              style: const TextStyle(color: Colors.white, fontSize: 17)),
          onTap: () => _add(a),
        );
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _head('Buttons for an App', back: () => _go(_Page.set)),
      Expanded(
        child: open.isEmpty && rest.isEmpty
            ? _note('The list of apps comes from DuoDisplay on the computer, '
                'which is not connected.')
            : ListView(children: [
                if (open.isNotEmpty) _title('Open Now'),
                ...open.map(row),
                if (rest.isNotEmpty) _title('Other Apps'),
                ...rest.map(row),
              ]),
      ),
    ]);
  }
}
