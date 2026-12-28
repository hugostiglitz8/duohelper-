// DuoDesk: a no-connection preview of the session UI (rail + keyboard bar)
// over a fake desktop, for checking layout in the simulator without a remote
// computer. Start the app with the environment variable DUO_UI_PREVIEW=1:
// or a file Documents/duo-ui-preview in the app's data folder
// (duo/run-sim.sh preview makes it; plain run-sim.sh removes it). Buttons that talk to the remote computer
// do nothing here.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/duo/duo_display_size.dart';
import 'package:flutter_hbb/duo/duo_actions.dart';
import 'package:flutter_hbb/duo/duo_apps.dart';
import 'package:flutter_hbb/duo/duo_gesture_engine.dart';
import 'package:flutter_hbb/duo/duo_gestures.dart';
import 'package:flutter_hbb/duo/duo_hd.dart';
import 'package:flutter_hbb/duo/duo_hd_still.dart';
import 'package:flutter_hbb/duo/duo_keybar.dart';
import 'package:flutter_hbb/duo/duo_keyboard.dart';
import 'package:flutter_hbb/duo/duo_keypad.dart';
import 'package:flutter_hbb/duo/duo_cards.dart';
import 'package:flutter_hbb/duo/duo_context.dart';
import 'package:flutter_hbb/duo/duo_dock.dart';
import 'package:flutter_hbb/duo/duo_frame.dart';
import 'package:flutter_hbb/duo/duo_editor.dart';
import 'package:flutter_hbb/duo/duo_island.dart';
import 'package:flutter_hbb/duo/duo_laptop.dart';
import 'package:flutter_hbb/duo/duo_library.dart';
import 'package:flutter_hbb/duo/duo_icon_bar.dart';
import 'package:flutter_hbb/duo/duo_menus.dart';
import 'package:flutter_hbb/duo/duo_monitor.dart';
import 'package:flutter_hbb/duo/duo_pill.dart';
import 'package:flutter_hbb/duo/duo_pointer_show.dart';
import 'package:flutter_hbb/duo/duo_preview_split.dart';
import 'package:flutter_hbb/duo/duo_rail.dart';
import 'package:flutter_hbb/duo/duo_remote.dart';
import 'package:flutter_hbb/duo/duo_remote_link.dart';
import 'package:flutter_hbb/duo/duo_screen_fit.dart';
import 'package:flutter_hbb/duo/duo_sidebar.dart';
import 'package:flutter_hbb/duo/duo_space_cursor.dart';
import 'package:flutter_hbb/duo/duo_toolbar.dart';
import 'package:flutter_hbb/duo/duo_windows.dart';
import 'package:flutter_hbb/duo/duo_status.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/models/platform_model.dart';

/// On when launched with DUO_UI_PREVIEW=1, or when the app's Documents folder
/// has a file named duo-ui-preview (duo/run-sim.sh preview makes it).
Set<String> duoPreviewOptions = {};

bool get duoUiPreview {
  if (!duoRailEnabled) return false;
  if (Platform.environment['DUO_UI_PREVIEW'] == '1') return true;
  final dir = platformFFI.duoDocumentsDir;
  final f = File('$dir/duo-ui-preview');
  if (dir.isEmpty || !f.existsSync()) return false;
  // Optional words in the file, for screenshots: keyboard, fn, arrows.
  duoPreviewOptions = f.readAsStringSync().split(RegExp(r'\s+')).toSet();
  return true;
}

bool _micTimed = false;

/// "remote": the phone as a remote (duo_remote.dart) for the Mac this runs on, or
/// with "offline" for none. "monitor": plugged into one, with a drawing on it.
/// "arrows", "numbers", "mac" and "keyboard" pick keys. On a monitor, "settings"
/// opens the remote's settings after 5 seconds, as for a Mac, or with "windows"
/// for Windows.
/// "mic", here and in the session: its microphone button by itself, on after 6
/// seconds and off after 16.
Widget duoPreviewHome() {
  final o = duoPreviewOptions;
  void mic(VoidCallback button) {
    if (!o.contains('mic') || _micTimed) return;
    _micTimed = true; // built again: not twice
    for (final s in const [6, 16]) {
      Timer(Duration(seconds: s), button);
    }
  }

  if (o.contains('monitor')) {
    isTest = true; // as if the helper were there, see DuoAppsLink.supports
    DuoAppsLink.instance.features = {'fit', 'monitor'};
    gFFI.ffiModel.pi.platform =
        o.contains('windows') ? kPeerPlatformWindows : kPeerPlatformMacOS;
    DuoMonitor.instance.preview(gFFI);
    return DuoMonitorPhone(ffi: gFFI, typed: () {});
  }
  if (!o.contains('remote')) {
    mic(DuoAppsLink.instance.toggleMic);
    return const DuoUiPreview();
  }
  final port = o.contains('copy') // see duo/mac-test
      ? 47700
      : o.contains('test') // where the session preview looks first
          ? 47699
          : kDuoHelperPort;
  final link = DuoRemoteLink('', directPort: o.contains('offline') ? 0 : port);
  mic(link.toggleMic);
  return DuoRemotePage(
      link: link,
      panel: o.contains('arrows')
          ? DuoRemotePanel.arrows
          : o.contains('numbers')
              ? DuoRemotePanel.numbers
              : o.contains('mac')
                  ? DuoRemotePanel.laptop
                  : o.contains('keyboard')
                      ? DuoRemotePanel.iPhone
                      : null);
}

class DuoUiPreview extends StatefulWidget {
  const DuoUiPreview({super.key});

  @override
  State<DuoUiPreview> createState() => _DuoUiPreviewState();
}

class _DuoUiPreviewState extends State<DuoUiPreview>
    with WidgetsBindingObserver {
  final _focus = FocusNode();
  final _text = TextEditingController(text: '1' * 1024); // as in a session
  bool _open = false;
  final _demo = _DemoSink();

  Timer? _turned;

  /// Opened, closed or turned: the first picture in the new size comes a while
  /// after the size, as from a Mac.
  @override
  void didChangeMetrics() {
    if (!duoPreviewOptions.contains('picture')) return;
    _turned?.cancel();
    _turned = Timer(const Duration(milliseconds: 900), _samplePicture);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    duoIslandSession(true);
    duoHoldTurns(true);
    DuoPill.instance.sample = (what) => _demo._say(what);
    DuoPointerShow.sampleAt = () => _demo.pointer;
    DuoPointerShow.sampleMove = _demo.moveTo;
    var x = 0, y = 0;
    DuoSpaceCursor.instance.sample = (across, down) =>
        _demo._say('Text cursor: ${x += across} across, ${y += down} down');
    DuoKeyboardHooks.open = () => _set(true);
    DuoKeyboardHooks.close = () => _set(false);
    DuoKeyboardHooks.isOpen = () => _open;
    // "full" / "side" pick the view.
    if (duoPreviewOptions.contains('full')) setDuoFullScreen(true, gFFI);
    if (duoPreviewOptions.contains('side')) setDuoFullScreen(false, gFFI);
    DuoAppsLink.instance
        .startPreview(offline: duoPreviewOptions.contains('offline'))
        .then((_) async {
      // Made-up menus unless a helper offers its own.
      await Future.delayed(const Duration(milliseconds: 800));
      if (!DuoLibrary.instance.features.contains('menus')) {
        DuoMenus.instance.sample = _sampleMenus;
        final kind = ['password', 'address', 'plain']
            .where(duoPreviewOptions.contains)
            .firstOrNull;
        // "conflict": the text changes on the computer meanwhile, once.
        var conflict = duoPreviewOptions.contains('conflict'), newer = false;
        DuoFieldText.instance
          ..sample = (() {
            final m = _sampleText(kind);
            if (!newer) return m;
            const more = 'PS: the electrician comes on Monday.\n\n';
            return {
              ...m,
              'text': '$more${m['text']}',
              'sel': [0, 0],
              if (m['runs'] != null)
                'runs': [
                  {'n': more.length, 'f': 'Helvetica', 'z': 12},
                  ...m['runs'] as List
                ]
            };
          })
          ..samplePut = (m) {
            if (conflict) {
              conflict = false;
              newer = true;
              return 'changed';
            }
            // Never a password, not even made up.
            final t = kind == 'password' ? '(hidden)' : m['text'];
            _demo._say('Put back${m['enter'] == true ? ' + Enter' : ''}'
                '${m['runs'] != null ? ', formatted' : ''}: $t');
            return null;
          };
        DuoSidebar.instance.sample = () => showToast('Sidebar shown or hidden');
        DuoContext.instance.sample = _sampleContext;
        // Its place: the green bar at the top (with 'picture').
        DuoToolbar.instance
          ..sample = _demo._say
          ..handle({
            'type': 'toolbar-at',
            'n': 1,
            // "small": that of the small window.
            'at': duoPreviewOptions.contains('small')
                ? [0.15, 0.3, 0.6, 0.045]
                : [0, 0, 1, 0.05],
            'read': false,
          });
        DuoPhoneDock.instance.others = const [
          DuoDockOther('a', 'Downloads'),
          DuoDockOther('b', 'Trash'),
        ];
        // "min": some are minimized.
        final min = duoPreviewOptions.contains('min');
        DuoWindows.instance
          ..sample = true
          ..handle({
            'type': 'windows',
            'windows': [
              {'n': 1, 'app': 'Claude', 'title': 'Claude'},
              {'n': 2, 'app': 'Safari', 'title': 'Apple'},
              {'n': 3, 'app': 'Finder', 'title': 'Downloads'},
              {
                'n': 4,
                'app': 'Safari',
                'title': 'Weather in Paris',
                'min': min
              },
              {'n': 5, 'app': 'Finder', 'title': 'Documents'},
              {'n': 6, 'app': 'Notes', 'title': 'Notes', 'min': min},
              {'n': 0, 'app': 'Music', 'title': ''},
              {'n': 7, 'app': 'Claude', 'title': 'Recipes', 'min': min},
              {'n': 8, 'app': 'Claude', 'title': 'Trip to Japan'},
              {'n': 9, 'app': 'Claude', 'title': 'Budget', 'min': min},
            ]
          })
          ..handle({
            'type': 'front-windows',
            'app': 'Claude',
            'front': 1,
            'free': true,
            'windows': [
              {'n': 1, 'title': 'Claude'},
              {'n': 7, 'title': 'Recipes'},
              {'n': 8, 'title': 'Trip to Japan'},
              // More than fit beside the windows button.
              if (duoPreviewOptions.contains('many'))
                for (var i = 9; i < 18; i++)
                  {'n': i, 'title': 'Window ${i - 5}'},
            ]
          });
        // A small window with others behind it (with 'picture').
        if (duoPreviewOptions.contains('small')) {
          DuoFrame.instance.handle({
            'type': 'front-frame',
            'n': 1,
            'at': [0.15, 0.3, 0.6, 0.35],
            'clear': [
              [0.15, 0.3, 0.6, 0.35]
            ],
            'behind': true,
            'lights': [0.17, 0.31, 0.08, 0.018],
            'can': ['close', 'min', 'full'],
          });
        }
        if (duoPreviewOptions.contains('split')) {
          DuoSampleSplit(MediaQuery.of(context).size,
              taken: duoPreviewOptions.contains('taken'));
        }
        DuoIconBar.instance.sample = const [
          DuoMenuBarIcon('a', 0, 'Dot'),
          DuoMenuBarIcon('c', 0, 'Yosei'),
          DuoMenuBarIcon('d', 0, 'DuoDisplay'),
          DuoMenuBarIcon('e', 0, 'ChatGPT'),
          DuoMenuBarIcon('f', 0, 'Claude'),
          DuoMenuBarIcon('b', 0, 'RustDesk', menu: [
            {'i': 0, 't': 'Open', 'on': true},
            {
              'i': 1,
              't': 'More',
              'on': true,
              'sub': true,
              'items': [
                {'i': 0, 't': 'Below', 'on': true}
              ]
            },
            {'i': 2, 't': 'Stop service', 'on': false},
          ]),
        ];
        DuoIconBar.instance.connected();
        duoViewChanged.value++;
      }
      if (mounted &&
          (duoPreviewOptions.contains('library') ||
              duoPreviewOptions.contains('icons'))) _previewLibrary();
      if (duoPreviewOptions.contains('picture')) await _samplePicture();
      if (duoPreviewOptions.contains('laptop')) setDuoLaptop(true);
      if (duoPreviewOptions.contains('dock')) DuoPhoneDock.instance.setOn(true);
      if (duoPreviewOptions.contains('nodock'))
        DuoPhoneDock.instance.setOn(false);
      if (duoPreviewOptions.contains('home')) {
        DuoPhoneDock.instance.onDesktop();
      }
      if (duoPreviewOptions.contains('cards')) {
        Future.delayed(const Duration(milliseconds: 1500), () {
          if (mounted) duoOpenCards(context, gFFI);
        });
      }
    });
    // "pad-arrows", "pad-numbers", "pad-trackpad"
    for (final k in DuoKeypad.values) {
      if (duoPreviewOptions.contains('pad-${k.name}')) {
        Future.delayed(const Duration(milliseconds: 900), () {
          if (mounted) duoOpenKeypad(k);
        });
      }
    }
    if (duoPreviewOptions.contains('resizing')) duoResizing.value = true;
    if (duoPreviewOptions.contains('keyboard')) {
      Future.delayed(const Duration(milliseconds: 800), () {
        if (mounted) _set(true);
      });
    }
  }

  /// A remote picture, for what copies it: the still over the Mac's menu bar
  /// and the way into the dock. It isn't shown otherwise.
  Future<void> _samplePicture() async {
    final view = WidgetsBinding.instance.platformDispatcher.views.first;
    final size = duoScreen(view).size * view.devicePixelRatio;
    final rec = ui.PictureRecorder();
    final c = Canvas(rec);
    c.drawRect(Offset.zero & size, Paint()..color = const Color(0xFFE8E4DA));
    c.drawRect(Offset.zero & Size(size.width, 104),
        Paint()..color = const Color(0xFF2E7D6B));
    // Buttons for the big toolbar, the first and the last one orange.
    for (var i = 0; i < 14; i++) {
      c.drawRRect(
          RRect.fromRectAndRadius(
              Rect.fromLTWH(16 + i * (size.width - 92) / 13, 22, 60, 60),
              const Radius.circular(14)),
          Paint()
            ..color = i % 13 == 0
                ? const Color(0xFFFF9500)
                : const Color(0xFFE8E4DA));
    }
    // "small": its window, with the three lights and some buttons.
    if (duoPreviewOptions.contains('small')) {
      final w = Rect.fromLTWH(size.width * .15, size.height * .3,
          size.width * .6, size.height * .35);
      c.drawRect(w, Paint()..color = Colors.white);
      final bar = Rect.fromLTWH(w.left, w.top, w.width, size.height * .045);
      c.drawRect(bar, Paint()..color = const Color(0xFFD9DEE6));
      for (var i = 0; i < 3; i++) {
        c.drawCircle(
            Offset(size.width * (.185 + .025 * i), size.height * .319),
            size.width * .009,
            Paint()
              ..color = const [
                Color(0xFFFF5F57),
                Color(0xFFFEBC2E),
                Color(0xFF28C840)
              ][i]);
      }
      for (var i = 0; i < 6; i++) {
        c.drawRect(
            Rect.fromLTWH(w.left + w.width * (.25 + .12 * i),
                bar.top + bar.height * .3, w.width * .06, bar.height * .4),
            Paint()..color = const Color(0xFF55606E));
      }
    }
    final image = await rec
        .endRecording()
        .toImage(size.width.round(), size.height.round());
    try {
      await gFFI.imageModel.update(image);
    } catch (e) {
      debugPrint('Duo sample picture: $e');
    }
    gFFI.canvasModel.update(0, 0, 1 / view.devicePixelRatio);
    DuoMenus.instance.barHidden.value = true; // as in a session
  }

  /// "password", "address" and "plain" in the preview's file, else formatted.
  static Map<String, dynamic> _sampleText(String? kind) {
    const a = 'Hi Sam,\n\nThanks for sending the drawings over. I went through '
        'them last night and I like where the kitchen is going.\n\nCould you '
        'send me photos of the old plans, and the ';
    const b = 'exact width';
    const c = ' of the pantry door?\n\nWhat I\'d like to settle this week:\n'
        '\t•\tCounter height, 36 or 37 inches\n\t•\tWhere the outlets go\n'
        '\t•\tWhether the window moves\n\nI\'m home Tuesday and Thursday '
        'after four, so come by whenever suits you. If you\'d rather talk '
        'first, call me any evening.\n\nThanks again, it\'s looking great.';
    final base = {'type': 'text', 'ok': true, 'id': 1};
    switch (kind) {
      case 'password':
        return {
          ...base,
          'app': 'Safari',
          'secret': true,
          'line': true,
          'enter': true
        };
      case 'address':
        return {
          ...base,
          'app': 'Safari',
          'line': true,
          'enter': true,
          'text': 'apple.com/iphone',
          'sel': [0, 16]
        };
      case 'plain':
        return {
          ...base,
          'app': 'Claude',
          'text': '$a$b$c',
          'sel': [a.length, a.length]
        };
    }
    return {
      ...base,
      'app': 'Mail',
      'text': '$a$b$c',
      'sel': [a.length, a.length],
      'runs': [
        {'n': a.length, 'f': 'Helvetica', 'z': 12},
        {'n': b.length, 'f': 'Helvetica', 'z': 12, 'b': true},
        {'n': c.length, 'f': 'Helvetica', 'z': 12},
      ]
    };
  }

  static List<DuoMenuItem> _sampleContext(List<int> path) => path.isEmpty
      ? [
          const DuoMenuItem(0, 'New Folder'),
          const DuoMenuItem(1, '', line: true),
          const DuoMenuItem(2, 'Get Info'),
          const DuoMenuItem(3, 'Rename', enabled: false),
          const DuoMenuItem(4, 'Sort By', submenu: true),
          const DuoMenuItem(5, 'Show View Options'),
          if (duoPreviewOptions.contains('many'))
            for (var i = 6; i < 26; i++) DuoMenuItem(i, 'Item $i'),
        ]
      : const [
          DuoMenuItem(0, 'Name', mark: '✓'),
          DuoMenuItem(1, 'Size'),
          DuoMenuItem(2, 'Date Added'),
        ];

  static DuoMenuPage _sampleMenus(List<int> path) => DuoMenuPage(
      1,
      'Safari',
      path.isEmpty
          ? [
              for (final (i, t) in const [
                'Safari', 'File', 'Edit', 'View', 'History', 'Bookmarks', //
                'Window', 'Help', 'Apple Menu'
              ].indexed)
                DuoMenuItem(i, t, submenu: true)
            ]
          : const [
              DuoMenuItem(0, 'New Window', keys: '⌘N'),
              DuoMenuItem(1, 'New Private Window', keys: '⇧⌘N'),
              DuoMenuItem(2, '', line: true),
              DuoMenuItem(3, 'Show Sidebar', mark: '✓'),
              DuoMenuItem(4, 'Undo', keys: '⌘Z', enabled: false),
              DuoMenuItem(5, 'Open Recent', submenu: true),
            ]);

  /// The App Library with this Mac's own apps: from a test build of DuoDisplay
  /// (DUODISPLAY_PORT=47699 ... --apps) if it runs, else the installed one.
  Future<void> _previewLibrary() async {
    final lib = DuoLibrary.instance;
    for (final port in const [47699, 47653]) {
      try {
        final s = await Socket.connect('127.0.0.1', port,
            timeout: const Duration(seconds: 2));
        DuoIconBar.instance.sample = null; // the real ones
        lib.send = (m) => s.write('${jsonEncode(m)}\n');
        s.write('{"duo":1}\n');
        s
            .cast<List<int>>()
            .transform(utf8.decoder)
            .transform(const LineSplitter())
            .listen((l) => lib.handle(jsonDecode(l) as Map<String, dynamic>),
                onError: (_) => lib.reset(), onDone: lib.reset);
        break;
      } catch (e) {
        debugPrint('Duo library preview: $e');
      }
    }
    await Future.delayed(const Duration(milliseconds: 1500));
    if (mounted && duoPreviewOptions.contains('library')) {
      duoOpenLibrary(context);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    duoIslandSession(false);
    _turned?.cancel();
    DuoKeyboardHooks.open = null;
    DuoKeyboardHooks.close = null;
    DuoKeyboardHooks.isOpen = null;
    _focus.dispose();
    super.dispose();
  }

  void _set(bool open) {
    setState(() => _open = open);
    if (open) {
      _focus.requestFocus();
    } else {
      _focus.unfocus();
    }
  }

  Widget _fakeDesktop() => !duoPreviewOptions.contains('split')
      ? _plainDesktop()
      : Stack(fit: StackFit.expand, children: [
          _plainDesktop(),
          const DuoSampleSplitWindows(),
        ]);

  Widget _plainDesktop() => Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF1F2A44), Color(0xFF4A2F5E), Color(0xFFB0643C)],
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (duoFullScreen)
              const _DemoTitleBar()
            else
              Container(
                height: 24,
                color: Colors.black38,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                alignment: Alignment.centerLeft,
                child: const Text(' Finder   File   Edit   View   Go   Window',
                    style: TextStyle(color: Colors.white, fontSize: 12)),
              ),
            const Expanded(
              child: Center(
                child: Text('DuoDesk UI preview\n(no remote computer)',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.white70, fontSize: 18)),
              ),
            ),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Colors.black,
        body: duoWithRail(
          DuoRail(
            ffi: gFFI,
            toggleKeyboard: () => _set(!_open),
            showRustDeskToolbar: () {},
          ),
          duoWithKeyboardBar(
            gFFI,
            Stack(children: [
              Positioned.fill(
                child: DuoGestureRegion(
                    ffi: gFFI,
                    sink: _demo,
                    child: Stack(children: [
                      Positioned.fill(child: _fakeDesktop()),
                      if (duoPreviewOptions.contains('hd'))
                        const Positioned.fill(child: _HdSample()),
                      Positioned.fill(child: _DemoView(_demo)),
                    ])),
              ),
              Positioned(
                left: 0,
                top: 0,
                width: 1,
                height: 1,
                child: Opacity(
                  opacity: 0,
                  child: TextField(focusNode: _focus, controller: _text),
                ),
              ),
            ]),
          ),
          padSink: _demo,
        ),
      );
}

/// "hd": the texture of HD mode, with the simulator's own pictures in the shape
/// of the gaming PC's screen.
class _HdSample extends StatefulWidget {
  const _HdSample();

  @override
  State<_HdSample> createState() => _HdSampleState();
}

class _HdSampleState extends State<_HdSample> {
  static const _screen = Size(3024, 1890);
  final _texture = ValueNotifier<int?>(null);

  @override
  void initState() {
    super.initState();
    const MethodChannel('duo/hd').invokeMethod<int>('sample', [
      _screen.width.round(),
      _screen.height.round()
    ]).then((id) => _texture.value = id);
    _stills.start();
    // "hd-toolbar": the big toolbar over it, which has to move as well.
    if (!duoPreviewOptions.contains('hd-toolbar')) return;
    Future.delayed(const Duration(seconds: 2), () {
      if (mounted) DuoToolbar.instance.openAlone(context, gFFI);
    });
  }

  final _stills = DuoHdStills(
      take: () => duoHdStill(_screen.width.round(), _screen.height.round()),
      give: gFFI.imageModel.update);

  @override
  void dispose() {
    _stills.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (_, box) {
        final room = box.biggest;
        final fit = applyBoxFit(BoxFit.contain, _screen, room).destination;
        // Where the toolbar takes it from; not while things are being built.
        WidgetsBinding.instance.addPostFrameCallback((_) => gFFI.canvasModel
            .update((room.width - fit.width) / 2,
                (room.height - fit.height) / 2, fit.width / _screen.width));
        return DuoHdPicture(
            texture: _texture,
            at: Offset(
                (room.width - fit.width) / 2, (room.height - fit.height) / 2),
            size: fit,
            child: const SizedBox.expand());
      });
}

/// A Mac window's title bar at the size it would have: the menu pill has to
/// hide its buttons. Bright, so that anything left over shows.
class _DemoTitleBar extends StatelessWidget {
  const _DemoTitleBar();

  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: duoViewChanged,
      builder: (ctx, _) {
        final phone = MediaQuery.of(ctx).size;
        final k = duoPointSize(phone, phone, duoDisplaySize);
        return Container(
          height: 52 * k,
          color: const Color(0xFF303036),
          child: Stack(children: [
            for (final (i, c) in const [
              Colors.redAccent,
              Colors.yellowAccent,
              Colors.greenAccent
            ].indexed)
              for (final (x, y) in const [(18.0, 18.0), (10.0, 7.0)])
                Positioned(
                  left: (x + i * 23) * k,
                  top: y * k,
                  width: 16 * k,
                  height: 16 * k,
                  child: DecoratedBox(
                      decoration:
                          BoxDecoration(color: c, shape: BoxShape.circle)),
                ),
          ]),
        );
      });
}

/// Gestures in the preview: a pretend pointer, and what each touch would do.
class _DemoSink extends DuoGestureSink with ChangeNotifier {
  Offset pointer = const Offset(180, 200);
  String text = 'Try a gesture';
  double _amount = 0;
  Offset _scrolled = Offset.zero;

  void _say(String t) {
    text = t;
    notifyListeners();
  }

  @override
  void touched() {
    _amount = 0;
    _scrolled = Offset.zero;
  }

  @override
  void moveBy(Offset d) {
    pointer += d;
    _say(text.startsWith('Drag') ? text : 'Move pointer');
  }

  @override
  void moveTo(Offset p) {
    pointer = p;
    notifyListeners();
  }

  @override
  void click() => _say(
      DuoPhoneDock.instance.click(pointer) ? 'Click on the dock' : 'Click');
  @override
  void rightClick() {
    super.rightClick();
    _say('Right-click');
  }

  @override
  void middleClick() => _say('Middle click');
  @override
  void press() => _say('Dragging');
  @override
  void release() => _say('Dropped');
  @override
  void lifted() => _say('Held: let go or drag');
  @override
  void scroll(Offset d) {
    _scrolled += d;
    _say('Scroll ${_scrolled.dx.round()}, ${_scrolled.dy.round()}');
  }

  @override
  void scrollEnd(Offset v) => _say('$text, glide ${v.distance.round()}');
  @override
  void pinch(double f, Offset c) {
    _amount = (_amount == 0 ? 1 : _amount) * f;
    _say('Pinch in app ${(_amount * 100).round()} %');
  }

  @override
  void pinchEnd() {}
  @override
  void rotate(double r) {
    _amount += r;
    _say('Turn ${(_amount * 57.3).round()} degrees');
  }

  @override
  void rotateEnd() {}
  @override
  void swipe(int n, DuoSwipe d) => _say('$n fingers ${d.name}');
  @override
  void zoomPicture(Offset f) => _say('Zoom the picture');
  @override
  void padGesture(DuoPadGesture g) => _say('Mac: ${g.name}');
  @override
  void sessionControls() {
    _say('Session controls');
    duoControlsTap.value++;
  }
}

class _DemoView extends StatelessWidget {
  final _DemoSink demo;
  const _DemoView(this.demo);

  @override
  Widget build(BuildContext context) => IgnorePointer(
        child: AnimatedBuilder(
          animation: demo,
          builder: (_, __) => Stack(children: [
            // What iOS says about its status icon.
            Positioned(
              left: 12,
              right: 12,
              bottom: 60,
              child: ValueListenableBuilder<double>(
                valueListenable: duoStatusBottom,
                builder: (_, v, __) => Text(
                    'below ${v.round()}: $duoStatusInfo',
                    style: const TextStyle(color: Colors.white, fontSize: 11)),
              ),
            ),
            Positioned(
                left: demo.pointer.dx,
                top: demo.pointer.dy,
                child: const DuoPointerIcon(size: 22)),
            Positioned(
              left: 0,
              right: 0,
              top: 60,
              child: Text(demo.text,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white, fontSize: 20)),
            ),
          ]),
        ),
      );
}
