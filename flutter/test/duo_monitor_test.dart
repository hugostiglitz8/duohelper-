// The phone plugged into a monitor (duo_monitor.dart). The Rust side is a
// stand-in that answers nothing.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/duo/duo_apps.dart';
import 'package:flutter_hbb/duo/duo_gestures.dart';
import 'package:flutter_hbb/duo/duo_keyboard.dart';
import 'package:flutter_hbb/duo/duo_monitor.dart';
import 'package:flutter_hbb/duo/duo_mouse.dart';
import 'package:flutter_hbb/duo/duo_remote.dart';
import 'package:flutter_hbb/duo/duo_screen_fit.dart';
import 'package:flutter_hbb/generated_bridge.dart' hide Display;
import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_test/flutter_test.dart';

class _NoRust implements RustdeskImpl {
  @override
  dynamic noSuchMethod(Invocation i) {
    final name = '${i.memberName}';
    if (name.contains('translate')) return '${i.namedArguments[#name]}';
    if (name.contains('"is')) return false;
    if (name.contains('SetLocalOption')) return Future<void>.value();
    if ('${i.namedArguments[#key]}'.contains('awake')) return 'N'; // a plugin
    return name.contains('Sync') || name.contains('et') ? '' : null;
  }
}

void main() {
  setUpAll(() async {
    platformFFI.setBindingForTesting(_NoRust());
    isTest = true;
    await initGlobalFFI();
  });

  test('the size to ask for', () {
    (int, int, bool) ask(String platform, double w, double h,
        {bool plain = true}) {
      final t = duoMonitorTarget(platform, Size(w, h), canPlain: plain);
      return (t.size.width, t.size.height, t.sharp);
    }

    const mac = kPeerPlatformMacOS;
    expect(ask(mac, 3840, 2160), (2560, 1440, true));
    expect(ask(mac, 2560, 1440), (2560, 1440, false));
    expect(ask(mac, 1920, 1080), (1920, 1080, false));
    expect(ask(mac, 3440, 1440), (3440, 1440, false));
    // An older DuoDisplay only makes sharp ones.
    expect(ask(mac, 1920, 1080, plain: false), (1920, 1080, true));
    expect(ask(kPeerPlatformWindows, 3840, 2160), (3840, 2160, false));
    expect(ask(kPeerPlatformLinux, 1920, 1080), (1920, 1080, false));
    // It doesn't say what it is.
    expect(ask(mac, 720, 480), (1920, 1080, false));
    expect(ask(kPeerPlatformWindows, 640, 480), (1920, 1080, false));
    // Too wide for the helpers.
    expect(ask(mac, 5120, 1440), (4096, 1152, false));
    expect(ask(mac, 5120, 2880), (2560, 1440, true));
    expect(ask(mac, 6016, 3384), (3008, 1692, true));
    // A TV's cinema 4K.
    expect(ask(mac, 4096, 2160), (2730, 1440, true));
  });

  test('the sizes to choose from', () {
    List<String> list(String platform, double w, double h) => [
          for (final o in duoMonitorChoices(platform, Size(w, h)))
            '${o.size.width}x${o.size.height}${o.sharp ? '@2' : ''}'
        ];
    expect(list(kPeerPlatformMacOS, 3840, 2160), [
      '2560x1440@2',
      '3008x1692@2',
      '2304x1296@2',
      '1920x1080@2',
      '1280x720@2',
      '2560x1440',
      '1920x1080',
    ]);
    expect(list(kPeerPlatformMacOS, 2560, 1440),
        ['2560x1440', '1920x1080', '1280x720@2', '1280x720']);
    expect(list(kPeerPlatformWindows, 1920, 1080), ['1920x1080', '1280x720']);
    expect(list(kPeerPlatformWindows, 3440, 1440),
        ['3440x1440', '2580x1080', '1720x720']);
  });

  test('from Larger Text to More Space', () {
    List<String> list(String platform, double w, double h,
            {bool plain = true}) =>
        [
          for (final o
              in duoMonitorSteps(platform, Size(w, h), canPlain: plain))
            '${o.size.width}x${o.size.height}${o.sharp ? '@2' : ''}'
        ];
    expect(list(kPeerPlatformMacOS, 3840, 2160), [
      '1600x900@2',
      '1920x1080@2',
      '2304x1296@2',
      '2560x1440@2',
      '3008x1692@2'
    ]);
    expect(list(kPeerPlatformMacOS, 1920, 1080),
        ['1280x720', '1600x900', '1920x1080']);
    expect(list(kPeerPlatformMacOS, 2560, 1440),
        ['1280x720@2', '1600x900', '1920x1080', '2560x1440']);
    expect(list(kPeerPlatformWindows, 3840, 2160),
        ['1600x900', '1920x1080', '2560x1440', '3200x1800', '3840x2160']);
    expect(list(kPeerPlatformMacOS, 5120, 1440),
        ['2560x720@2', '3200x900', '3840x1080', '4096x1152']);
  });

  test('the mouse goes by the Mac\'s own settings', () {
    final m = DuoMouse.instance;
    addTearDown(() => m
      ..reset()
      ..heard(null));
    m.heard({'speed': 3, 'natural': false, 'linear': true});
    expect((m.speed, m.natural, m.accelerates), (3.0, false, false));
    m.speed = .5; // picked on the phone
    m.heard({'speed': 2.0, 'natural': true, 'linear': false});
    expect((m.speed, m.natural, m.accelerates), (.5, true, true));
    m.reset();
    expect(m.speed, 2.0);
    m.heard(null); // Windows, or an older DuoDisplay
    expect((m.speed, m.knows), (1.0, false));

    // Slow is careful, fast goes further, and a faster setting more so.
    expect(duoMouseGain(1, 1, true), closeTo(1, .05));
    expect(duoMouseGain(20, 1, true), greaterThan(2.5));
    expect(duoMouseGain(5, 3, true), greaterThan(2 * duoMouseGain(5, 1, true)));
    expect(duoMouseGain(1, 1, false), duoMouseGain(20, 1, false));
  });

  testWidgets('the mouse\'s click is no tap on the phone', (t) async {
    gFFI.ffiModel.pi.platform = kPeerPlatformMacOS;
    DuoAppsLink.instance.features = {'fit', 'monitor'};
    final m = DuoMonitor.instance..preview(gFFI);
    addTearDown(() {
      m.stop(gFFI);
      gFFI.ffiModel.pi.platform = '';
      DuoAppsLink.instance.features = {};
    });
    m.changed(
        size: const Size(3840, 2160), mouse: true, keyboard: true, hdr: true);
    m.mouseUsed();
    await t.pumpWidget(
        MaterialApp(home: DuoMonitorPhone(ffi: gFFI, typed: () {})));
    await t.tap(find.text('Display'));
    await t.pumpAndSettle();
    expect(find.text('On'), findsOneWidget);
    await t.ensureVisible(find.text('Resolution'));
    void click() {
      m.lastButton = DateTime.now();
      m.clicks.value++;
    }

    // The mouse's own word first, then the touch.
    click();
    await t.tap(find.text('Resolution'));
    await t.pumpAndSettle();
    expect(find.textContaining('recommended'), findsNothing);
    // The other way around. Beside the sheet it would close it.
    m.lastButton = DateTime(0);
    final g = await t.startGesture(const Offset(400, 5));
    click();
    await t.pump();
    await g.up();
    await t.pumpAndSettle();
    expect(find.text('More Space'), findsOneWidget);
    // A finger.
    m.lastButton = DateTime(0);
    await t.tap(find.text('Resolution'));
    await t.pumpAndSettle();
    expect(find.textContaining('recommended'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('the phone keeps still when turned, but not on a monitor',
      (t) async {
    const turn = MethodChannel('duo/turn');
    final held = <bool>[];
    final messenger = t.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(turn, (c) async {
      if (c.method == 'hold') held.add(c.arguments as bool);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(turn, null));
    final m = DuoMonitor.instance;
    final fit = DuoScreenFit(gFFI)..start();
    await t.pump();
    expect(held.last, true);
    m.preview(gFFI);
    m.changed(size: const Size(2560, 1440));
    await t.pump();
    expect((m.active, held.last), (true, false));
    m.changed(); // unplugged
    await t.pump();
    expect((m.active, held.last), (false, true));
    fit.stop();
    m.stop(gFFI);
    await t.pump(const Duration(seconds: 9));
    expect(held.last, false);
  });

  test('plugged in again, a mouse has to move again', () {
    final m = DuoMonitor.instance;
    addTearDown(() => m.stop(gFFI));
    TestWidgetsFlutterBinding.ensureInitialized();
    m.preview(gFFI);
    const uhd = Size(3840, 2160);
    m.changed(size: uhd, mouse: true, keyboard: true);
    m.mouseUsed();
    expect(m.paired, true);
    // iOS lists it all the time, also with AssistiveTouch off.
    m.changed(mouse: true, keyboard: true);
    m.changed(size: uhd, mouse: true, keyboard: true);
    expect(m.mouseWorks, false);
    expect(m.paired, false);
  });

  testWidgets('a size chosen on the computer stays', (t) async {
    final pi = gFFI.ffiModel.pi;
    final helper = DuoAppsLink.instance, m = DuoMonitor.instance;
    final fit = DuoScreenFit(gFFI)..start();
    addTearDown(() {
      fit.stop();
      m.stop(gFFI);
      helper.features = {};
      pi.isSet.value = false;
      pi.displays.clear();
      pi.platform = '';
    });
    void screen(int w, int h) {
      pi.displays
        ..clear()
        ..add(Display()
          ..width = w
          ..height = h);
      gFFI.ffiModel.notifyListeners();
    }

    pi.platform = kPeerPlatformWindows;
    pi.currentDisplay = 0;
    pi.isSet.value = true;
    helper.features = {'fit'};
    screen(1000, 1400);
    m.preview(gFFI);
    m.changed(size: const Size(2560, 1440));
    await t.pump(const Duration(milliseconds: 200));
    expect(duoResizing.value, true);
    screen(2560, 1440);
    await t.pump(const Duration(seconds: 6));
    expect(m.choice, null);

    // Windows' own settings.
    screen(1920, 1080);
    await t.pump(const Duration(seconds: 3)); // it stays
    expect(duoResizing.value, false);
    expect('${m.wanted(pi.platform).size}', 'Resolution(1920,1080)');
    fit.refit(); // the helper's connection came back
    await t.pump(const Duration(seconds: 1));
    expect(duoResizing.value, false);

    // Gone with the helper: that was no choice.
    helper.features = {};
    screen(3000, 2000);
    await t.pump(const Duration(seconds: 1));
    expect('${m.wanted(pi.platform).size}', 'Resolution(1920,1080)');

    // A size it can't make, then 1080p neither.
    m.choose((size: Resolution(1280, 720), sharp: false));
    expect('${m.wanted(pi.platform).size}', 'Resolution(1280,720)');
    helper.onFit!(null);
    expect('${m.wanted(pi.platform).size}', 'Resolution(1920,1080)');
    expect(m.fallBack(), false);
    await t.pump(const Duration(seconds: 6));
  });

  testWidgets('no choice: another screen, and one of a moment', (t) async {
    final pi = gFFI.ffiModel.pi;
    final helper = DuoAppsLink.instance, m = DuoMonitor.instance;
    final fit = DuoScreenFit(gFFI)..start();
    addTearDown(() {
      fit.stop();
      m.stop(gFFI);
      helper.features = {};
      pi.isSet.value = false;
      pi.displays.clear();
      pi.platform = '';
      pi.currentDisplay = 0;
    });
    void screens(List<(int, int)> all) {
      pi.displays.clear();
      for (final (w, h) in all) {
        pi.displays.add(Display()
          ..width = w
          ..height = h);
      }
      gFFI.ffiModel.notifyListeners();
    }

    pi.platform = kPeerPlatformWindows;
    pi.currentDisplay = 0;
    pi.isSet.value = true;
    helper.features = {'fit'};
    screens([(2560, 1440), (1280, 1024)]);
    m.preview(gFFI);
    m.changed(size: const Size(2560, 1440));
    await t.pump(const Duration(seconds: 6));
    expect(m.choice, null);

    // While the helper makes its screen, the computer can have another.
    screens([(1024, 768), (1280, 1024)]);
    await t.pump(const Duration(milliseconds: 700));
    screens([(2560, 1440), (1280, 1024)]);
    await t.pump(const Duration(seconds: 3));
    expect(m.choice, null);

    // The other of the computer's two screens is looked at.
    pi.currentDisplay = 1;
    gFFI.ffiModel.notifyListeners();
    await t.pump(const Duration(milliseconds: 100));
    expect(m.choice, null);
    await t.pump(const Duration(seconds: 6));
    expect(m.choice, null);
  });

  test('the pointer stays on the screen', () {
    const screen = Rect.fromLTWH(100, 0, 1920, 1080);
    expect(duoPointerBy(const Offset(200, 50), const Offset(10, -20), screen),
        const Offset(210, 30));
    expect(
        duoPointerBy(const Offset(200, 50), const Offset(-900, -900), screen),
        const Offset(100, 0));
    expect(
        duoPointerBy(const Offset(200, 50), const Offset(9000, 9000), screen),
        const Offset(2019, 1079));
    // Nowhere yet, as before the computer has said where it is.
    expect(
        duoPointerBy(const Offset(-10000, -10000), const Offset(1, 1), screen),
        const Offset(100, 0));
  });

  testWidgets('the phone: a remote, dark with a mouse and keyboard', (t) async {
    addTearDown(t.view.reset);
    t.view.devicePixelRatio = 3;
    t.view.physicalSize = const Size(466, 678) * 3;
    final m = DuoMonitor.instance..preview(gFFI);
    addTearDown(() => m.stop(gFFI));
    void before() {}
    DuoKeyboardHooks.open = before;
    addTearDown(() => DuoKeyboardHooks.open = null);
    const uhd = Size(3840, 2160);

    m.changed(size: uhd);
    expect(m.active, true);
    await t.pumpWidget(
        MaterialApp(home: DuoMonitorPhone(ffi: gFFI, typed: () {})));
    await t.pump();
    expect(find.byType(DuoGestureRegion), findsOneWidget);

    // Only one of them: still the remote.
    m.changed(size: uhd, mouse: true);
    await t.pump();
    expect(find.byType(DuoRemotePage), findsOneWidget);

    // Paired, but iOS doesn't pass it on: the remote stays, and says why.
    m.changed(size: uhd, mouse: true, keyboard: true);
    await t.pump();
    expect(find.byType(DuoRemotePage), findsOneWidget);
    expect(find.textContaining('A mouse is paired'), findsOneWidget);
    const native = MethodChannel('duo/monitor');
    final asked = <String>[];
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(native,
        (c) async {
      asked.add(c.method);
      return true;
    });
    await t.tap(find.text('Open AssistiveTouch settings'));
    await t.pump();
    expect(asked, ['assistive']);
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(native, null);

    m.mouseUsed();
    await t.pump();
    expect(find.byType(DuoRemotePage), findsNothing);
    expect(DuoKeyboardHooks.open, before);

    // A tap does nothing, the mouse can click there too. A swipe up does.
    await t.tapAt(const Offset(200, 300));
    await t.pump();
    expect(find.byType(DuoRemotePage), findsNothing);
    await t.dragFrom(const Offset(200, 500), const Offset(0, -200));
    await t.pump();
    expect(find.byType(DuoRemotePage), findsOneWidget);

    // A mouse alone: its clicks don't land on the remote's keys.
    m.changed(size: uhd, mouse: true);
    m.mouseUsed();
    await t.pump();
    AbsorbPointer shield() => t.widget(find
        .ancestor(
            of: find.byType(DuoGestureRegion),
            matching: find.byType(AbsorbPointer))
        .first);
    expect(shield().absorbing, true);
    await t.tapAt(const Offset(200, 300)); // a finger
    await t.pump(const Duration(milliseconds: 200));
    expect(shield().absorbing, false);

    // Unplugged.
    m.changed(mouse: true, keyboard: true);
    expect(m.active, false);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 1));
  });

  testWidgets('display settings from the dark page', (t) async {
    addTearDown(t.view.reset);
    t.view.devicePixelRatio = 3;
    t.view.physicalSize = const Size(466, 678) * 3;
    gFFI.ffiModel.pi.platform = kPeerPlatformMacOS;
    DuoAppsLink.instance.features = {'fit', 'monitor'};
    final m = DuoMonitor.instance..preview(gFFI);
    addTearDown(() {
      m.stop(gFFI);
      gFFI.ffiModel.pi.platform = '';
      DuoAppsLink.instance.features = {};
    });
    m.changed(size: const Size(3840, 2160), mouse: true, keyboard: true);
    m.mouseUsed();
    await t.pumpWidget(
        MaterialApp(home: DuoMonitorPhone(ffi: gFFI, typed: () {})));
    await t.tap(find.text('Display'));
    await t.pumpAndSettle();
    expect(find.text('More Space'), findsOneWidget);
    // The row: more room, and back.
    await t.tap(find.bySemanticsLabel('3008 × 1692'));
    await t.pump();
    expect('${m.wanted(kPeerPlatformMacOS)}',
        '(sharp: true, size: Resolution(3008,1692))');
    await t.tap(find.bySemanticsLabel('2560 × 1440'));
    await t.pump();
    expect(m.choice, null);
    // The list.
    expect(find.text('1920 × 1080'), findsNothing);
    await t.tap(find.text('Resolution'));
    await t.pumpAndSettle();
    expect(find.text('2560 × 1440 (recommended)'), findsOneWidget);
    await t.ensureVisible(find.text('1920 × 1080').first);
    await t.tap(find.text('1920 × 1080').first);
    await t.pump();
    expect('${m.wanted(kPeerPlatformMacOS)}',
        '(sharp: true, size: Resolution(1920,1080))');
    await t.tap(find.byTooltip('Close'));
    await t.pumpAndSettle();
    expect(find.text('More Space'), findsNothing);
    m.choose(null);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 1));
  });

  test('⌥Tab and ⌥Space for a Mac', () {
    const alt = PhysicalKeyboardKey.altLeft, tab = PhysicalKeyboardKey.tab;
    String run(List<(PhysicalKeyboardKey, bool)> keys, {bool mac = true}) {
      final k = DuoMonitorKeys(), held = <PhysicalKeyboardKey>{};
      final out = <String>[];
      for (final (key, down) in keys) {
        down ? held.add(key) : held.remove(key);
        const logical = LogicalKeyboardKey.keyA; // only passed on
        final e = down
            ? KeyDownEvent(
                physicalKey: key, logicalKey: logical, timeStamp: Duration.zero)
            : KeyUpEvent(
                physicalKey: key,
                logicalKey: logical,
                timeStamp: Duration.zero);
        for (final o in k.events(e, mac: mac, held: held)) {
          final name = o.physicalKey.debugName!.replaceAll(' Left', '');
          out.add('${o is KeyUpEvent ? '-' : '+'}$name');
        }
      }
      return out.join(' ');
    }

    const twice = [
      (alt, true),
      (tab, true),
      (tab, false),
      (tab, true),
      (tab, false),
      (alt, false)
    ];
    expect(run(twice), '+Alt -Alt +Meta +Tab -Tab +Tab -Tab -Meta');
    expect(run(twice, mac: false), '+Alt +Tab -Tab +Tab -Tab -Alt');
    expect(
        run(const [
          (alt, true),
          (PhysicalKeyboardKey.space, true),
          (PhysicalKeyboardKey.space, false),
          (alt, false),
          (alt, true),
          (PhysicalKeyboardKey.keyA, true)
        ]),
        '+Alt -Alt +Meta +Space -Space -Meta +Alt +Key A');
    expect(
        run(const [
          (PhysicalKeyboardKey.controlLeft, true),
          (alt, true),
          (PhysicalKeyboardKey.space, true)
        ]),
        '+Control +Alt +Space');

    // Unplugged with ⌥ still down: ⌘ is let go, once.
    final k = DuoMonitorKeys();
    expect(k.release(), null);
    k.events(
        const KeyDownEvent(
            physicalKey: tab,
            logicalKey: LogicalKeyboardKey.tab,
            timeStamp: Duration.zero),
        mac: true,
        held: {alt, tab});
    expect(k.release()?.physicalKey, PhysicalKeyboardKey.metaLeft);
    expect(k.release(), null);
  });
}
