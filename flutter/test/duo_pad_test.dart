// An iPad: which device is one, its sizes on the computer, a small window beside
// another app, and a mouse that is the computer's only over its picture.
// Pictures of it: DUO_SHOTS with duo_island_test.dart.
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/duo/duo_display_size.dart';
import 'package:flutter_hbb/duo/duo_island.dart';
import 'package:flutter_hbb/duo/duo_assistive.dart';
import 'package:flutter_hbb/duo/duo_keyboard.dart';
import 'package:flutter_hbb/duo/duo_keypad.dart';
import 'package:flutter_hbb/duo/duo_monitor.dart';
import 'package:flutter_hbb/duo/duo_monitor_display.dart';
import 'package:flutter_hbb/duo/duo_mouse.dart';
import 'package:flutter_hbb/duo/duo_pad.dart';
import 'package:flutter_hbb/duo/duo_rail.dart';
import 'package:flutter_hbb/duo/duo_status.dart';
import 'package:flutter_hbb/generated_bridge.dart';
import 'package:flutter_hbb/models/input_model.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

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

/// What the computer would get.
class _Computer implements InputModel {
  final got = <String>[];
  void _add(String what, PointerEvent e) => got
      .add('$what ${e.localPosition.dx.round()},${e.localPosition.dy.round()}');

  @override
  bool get isViewOnly => false;
  @override
  RxBool get isPhysicalMouse => false.obs;
  @override
  void onPointHoverImage(PointerHoverEvent e) => _add('hover', e);
  @override
  void onPointDownImage(PointerDownEvent e) => _add('${e.kind.name} down', e);
  @override
  void onPointMoveImage(PointerMoveEvent e) => _add('move', e);
  @override
  void onPointUpImage(PointerUpEvent e) => _add('up', e);
  @override
  void onPointerSignalImage(PointerSignalEvent e) => _add('wheel', e);
  @override
  dynamic noSuchMethod(Invocation i) => null;
}

void main() {
  setUpAll(() async {
    platformFFI.setBindingForTesting(_NoRust());
    isTest = true;
    await initGlobalFFI();
  });
  tearDown(() => duoPadForTest = null);

  void screen(WidgetTester t, Size points, {double density = 2}) {
    addTearDown(t.view.reset);
    t.view.devicePixelRatio = density;
    t.view.physicalSize = points * density;
  }

  // the owner's two, and the smallest there is.
  const pads = [Size(834, 1194), Size(1024, 1366), Size(744, 1133)];

  testWidgets('which device is one', (t) async {
    for (final p in pads) {
      for (final s in [p, p.flipped]) {
        screen(t, s);
        expect(duoOnPad, true, reason: '$s');
        expect(duoPhoneOpen, true);
        expect(duoOnRegularPhone, false);
      }
    }
    for (final s in const [
      Size(669, 951),
      Size(466, 678),
      Size(440, 956),
      Size(956, 440),
    ]) {
      screen(t, s, density: 3);
      expect(duoOnPad, false, reason: '$s');
    }
    expect(duoDeviceWord, 'iPhone');
  });

  testWidgets('a small window beside another app', (t) async {
    duoPadForTest = true;
    duoRailForTest = true;
    addTearDown(() => duoRailForTest = false);
    // As narrow as a regular iPhone: no island, no camera, no side rail.
    for (final s in const [Size(375, 1194), Size(507, 1024), Size(417, 834)]) {
      screen(t, s);
      expect(duoOnRegularPhone, false);
      expect(duoIslandRoom(s, const EdgeInsets.only(top: 24)), EdgeInsets.zero);
      expect(duoCameras(s), isEmpty);
      expect(duoPhoneOpen, false);
      expect(duoFullScreen, true);
    }
    expect(duoDeviceWord, 'iPad');
  });

  testWidgets('sizes on the computer', (t) async {
    List<String> sizes(Size points, [Size? desktop]) {
      screen(t, points);
      return [
        for (final s in DuoDisplaySize.values)
          () {
            final area = (desktop ?? points) * 2;
            final k = duoPointSize(area, points * 2, s);
            return '${(area.width / k).floor()}x${(area.height / k).floor()}';
          }()
      ];
    }

    expect(sizes(pads[0]), ['667x955', '834x1194', '1042x1492']);
    expect(sizes(pads[0].flipped), ['955x667', '1194x834', '1492x1042']);
    expect(sizes(pads[1]), ['819x1092', '1024x1366', '1280x1707']);
    // Above the keyboard in laptop mode everything is as big as before.
    expect(sizes(pads[0], const Size(834, 577))[1], '834x577');
    // DuoDisplay takes no more than 4096 (pixels are twice that size).
    expect(1707 * 2, lessThan(4096));
  });

  testWidgets('a click on our button is not one on the computer', (t) async {
    screen(t, pads[0]);
    final computer = _Computer();
    var pressed = 0;
    await t.pumpWidget(MaterialApp(
        home: DuoMouseRegion(
            inputModel: computer,
            child: Stack(children: [
              const Positioned.fill(
                  child: DuoMousePicture(child: SizedBox.expand())),
              Positioned(
                  right: 0,
                  top: 100,
                  width: 60,
                  height: 60,
                  child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => pressed++)),
            ]))));
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(300, 300));
    await mouse.moveTo(const Offset(310, 300));
    await mouse.down(const Offset(310, 300));
    // A drag that ends over the button is the computer's to the end.
    await mouse.moveTo(const Offset(804, 130));
    await mouse.up();
    expect(computer.got.where((g) => !g.startsWith('hover')),
        ['mouse down 310,300', 'move 804,130', 'up 804,130']);
    expect(pressed, 0);
    computer.got.clear();
    await mouse.moveTo(const Offset(805, 131));
    await mouse.down(const Offset(805, 131));
    await mouse.up();
    await t.pump();
    expect(computer.got, isEmpty);
    expect(pressed, 1);
    // The wheel, and a finger, which ends the mouse's time wherever it is.
    t.binding.handlePointerEvent(const PointerScrollEvent(
        position: Offset(805, 131), scrollDelta: Offset(0, 20)));
    expect(computer.got, isEmpty);
    t.binding.handlePointerEvent(const PointerScrollEvent(
        position: Offset(300, 300), scrollDelta: Offset(0, 20)));
    expect(computer.got, ['wheel 300,300']);
    computer.got.clear();
    await t.tapAt(const Offset(805, 131));
    expect(computer.got.first, 'touch down 805,131');
    await mouse.removePointer();
  });

  testWidgets('a real keyboard: only the Keyboard button brings up iOS\'s',
      (t) async {
    duoPadForTest = true;
    final m = DuoMonitor.instance..preview(gFFI);
    var opened = 0;
    final was = (DuoKeyboardHooks.open, DuoKeyboardHooks.isOpen);
    DuoKeyboardHooks.open = () => opened++;
    DuoKeyboardHooks.isOpen = () => false;
    addTearDown(() {
      m.stop(gFFI);
      DuoKeyboardHooks.open = was.$1;
      DuoKeyboardHooks.isOpen = was.$2;
    });
    duoOpenKeyboard();
    expect(opened, 1);
    m.changed(keyboard: true);
    duoOpenKeyboard(); // as after a click in a text box
    expect(opened, 1);
    await t.pumpWidget(MaterialApp(
        home: Center(
            child: DuoKeyboardButton(
                up: false, toggle: () => DuoKeyboardHooks.open?.call()))));
    await t.tap(find.byType(DuoKeyboardButton));
    await t.pump();
    expect(opened, 2);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('a monitor: nothing about AssistiveTouch', (t) async {
    screen(t, pads[0]);
    final m = DuoMonitor.instance..preview(gFFI);
    addTearDown(() => m.stop(gFFI));
    for (final pad in [false, true]) {
      duoPadForTest = pad;
      final some = pad ? findsNothing : findsWidgets;
      expect(DuoAssistive.instance.offered, !pad);
      m.changed(size: const Size(3840, 2160), mouse: true);
      await t.pumpWidget(MaterialApp(
          key: ValueKey('phone $pad'),
          home: DuoMonitorPhone(ffi: gFFI, typed: () {})));
      await t.pump();
      expect(find.textContaining('AssistiveTouch'), some);
      await t.pumpWidget(MaterialApp(
          key: ValueKey('settings $pad'),
          home: Material(
              child: SingleChildScrollView(
                  child: Column(children: [
            DuoMonitorDisplay(ffi: gFFI),
            const DuoMouseSettings(more: DuoMonitorMouseMore()),
          ])))));
      await t.pump();
      expect(find.textContaining('AssistiveTouch'), some);
      expect(find.textContaining(pad ? 'the iPad\'s' : 'the iPhone\'s'),
          findsOneWidget);
    }
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 1));
  });
}
