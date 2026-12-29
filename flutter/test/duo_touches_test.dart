// Show Touches: circles where the fingers are, and the app gets the same touches.
// DUO_SHOTS=<existing folder> draws a picture of them.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_hbb/duo/duo_island.dart';
import 'package:flutter_hbb/duo/duo_touches.dart';
import 'package:flutter_hbb/generated_bridge.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_test/flutter_test.dart';

class _Binding extends AutomatedTestWidgetsFlutterBinding
    with DuoIslandBinding {}

final _saved = <String, String>{};

class _NoRust implements RustdeskImpl {
  @override
  dynamic noSuchMethod(Invocation i) {
    final name = '${i.memberName}', key = '${i.namedArguments[#key]}';
    if (name.contains('mainSetLocalOption')) {
      _saved[key] = '${i.namedArguments[#value]}';
      return Future<void>.value();
    }
    return _saved[key] ?? '';
  }
}

void main() {
  _Binding();
  final touches = DuoTouches.instance;
  final circles = find.byWidgetPredicate(
      (w) => w is CustomPaint && '${w.painter.runtimeType}' == '_Circles');
  List<Offset> shown() => [for (final f in touches.fingers) f.at];
  setUpAll(() => platformFFI.setBindingForTesting(_NoRust()));
  tearDown(() async {
    await touches.setOn(false);
    _saved.clear();
  });

  void send(WidgetTester t, PointerEvent e) => t.binding.handlePointerEvent(e);

  testWidgets('off: nothing; on: kept, and the app does not start over',
      (t) async {
    var made = 0;
    await t.pumpWidget(_Kept(made: () => made++));
    expect(circles, findsNothing);
    send(t, const PointerDownEvent(pointer: 1, position: Offset(50, 50)));
    expect(touches.fingers, isEmpty);
    // On with a finger still down: it counts from the next touch.
    await touches.setOn(true);
    await t.pump();
    expect(circles, findsOneWidget);
    expect(_saved[kDuoOptionShowTouches], 'Y');
    send(t, const PointerMoveEvent(pointer: 1, position: Offset(60, 50)));
    send(t, const PointerUpEvent(pointer: 1, position: Offset(60, 50)));
    expect(touches.fingers, isEmpty);
    await touches.setOn(false);
    await t.pump();
    expect(circles, findsNothing);
    expect(made, 1);
    _saved[kDuoOptionShowTouches] = 'Y'; // the app's next start
    touches.load();
    expect(touches.on.value, true);
  });

  testWidgets('several fingers, each followed, then a short fade', (t) async {
    await t.pumpWidget(const SizedBox.expand());
    await touches.setOn(true);
    await t.pump();
    for (final i in [1, 2, 3]) {
      send(t, PointerDownEvent(pointer: i, position: Offset(100.0 * i, 200)));
    }
    send(t, const PointerMoveEvent(pointer: 2, position: Offset(210, 260)));
    await t.pump();
    expect(shown(),
        const [Offset(100, 200), Offset(210, 260), Offset(300, 200)]);
    expect(
        circles,
        paints
          ..circle(x: 100, y: 200)
          ..circle(x: 100, y: 200)
          ..circle(x: 100, y: 200)
          ..circle(x: 210, y: 260));
    expect(t.binding.hasScheduledFrame, false, reason: 'still while held');
    send(t, const PointerUpEvent(pointer: 1, position: Offset(100, 200)));
    send(t, const PointerCancelEvent(pointer: 2));
    await t.pump();
    await t.pump(const Duration(milliseconds: 150));
    expect(touches.fingers.map((f) => f.shows.toStringAsFixed(2)),
        ['0.50', '0.50', '1.00']);
    expect(shown()[1], const Offset(210, 260));
    // Lifted during that fade: a whole one of its own.
    send(t, const PointerUpEvent(pointer: 3, position: Offset(300, 200)));
    await t.pump(const Duration(milliseconds: 150));
    expect(touches.fingers.single.shows, closeTo(0.5, 0.01));
    await t.pump(const Duration(milliseconds: 160));
    expect(touches.fingers, isEmpty);
    await t.pump();
    expect(t.binding.hasScheduledFrame, false, reason: 'nothing runs on');
  });

  testWidgets('the app gets the same touches', (t) async {
    final seen = <String>[];
    void say(PointerEvent e) =>
        seen.add('${e.runtimeType} ${e.pointer} ${e.localPosition}');
    var taps = 0;
    await t.pumpWidget(Listener(
        onPointerDown: say,
        onPointerMove: say,
        onPointerUp: say,
        child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => taps++,
            child: const SizedBox.expand())));
    Future<List<String>> run() async {
      seen.clear();
      send(t, const PointerDownEvent(pointer: 7, position: Offset(40, 40)));
      send(t, const PointerDownEvent(pointer: 8, position: Offset(90, 40)));
      send(t, const PointerMoveEvent(pointer: 8, position: Offset(90, 99)));
      send(t, const PointerUpEvent(pointer: 8, position: Offset(90, 99)));
      send(t, const PointerUpEvent(pointer: 7, position: Offset(40, 40)));
      await t.pump();
      await t.pump(const Duration(seconds: 1));
      return [...seen];
    }

    final off = await run(), before = taps;
    expect(off.length, 5);
    await touches.setOn(true);
    await t.pump();
    expect(await run(), off);
    expect(taps, before * 2);
    expect(before, greaterThan(0));
  });

  testWidgets('no circle for a mouse or a tap of our own', (t) async {
    await t.pumpWidget(const SizedBox.expand());
    await touches.setOn(true);
    await t.pump();
    send(
        t,
        const PointerDownEvent(
            pointer: 1, kind: PointerDeviceKind.mouse, position: Offset(9, 9)));
    send(
        t,
        const PointerDownEvent(
            pointer: 2, device: kDuoNoFinger, position: Offset(9, 9)));
    expect(touches.fingers, isEmpty);
  });

  testWidgets('under the finger on a regular iPhone, also on the black',
      (t) async {
    addTearDown(t.view.reset);
    t.view.devicePixelRatio = 3;
    t.view.physicalSize = const Size(430, 932) * 3;
    t.view.viewPadding =
        t.view.padding = const FakeViewPadding(top: 59 * 3, bottom: 34 * 3);
    await t.pumpWidget(const ColoredBox(
        color: Colors.white,
        child: Align(
            alignment: Alignment.bottomCenter,
            child: SizedBox(
                height: 400,
                width: double.infinity,
                child: ColoredBox(color: Colors.black)))));
    duoIslandSession(true);
    await t.pump();
    await touches.setOn(true);
    await t.pump();
    send(t, const PointerDownEvent(pointer: 1, position: Offset(100, 200)));
    send(t, const PointerDownEvent(pointer: 2, position: Offset(60, 30)));
    send(t, const PointerDownEvent(pointer: 3, position: Offset(300, 700)));
    await t.pump();
    // The session begins 59 down, so 141 there is 200 on the glass.
    expect(
        circles,
        paints
          ..circle(x: 100, y: 141)
          ..circle(x: 100, y: 141)
          ..circle(x: 100, y: 141)
          ..circle(x: 60, y: -29));
    if (Platform.environment['DUO_SHOTS'] case final dir?) {
      await t.runAsync(() async {
        final layer = t.binding.renderViews.first.debugLayer! as OffsetLayer;
        final image = await layer.toImage(Offset.zero & t.view.physicalSize,
            pixelRatio: 0.5);
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        File('$dir/touches.png').writeAsBytesSync(png!.buffer.asUint8List());
      });
    }
    duoIslandSession(false);
    await t.pump();
  });
}

class _Kept extends StatefulWidget {
  final VoidCallback made;
  const _Kept({required this.made});

  @override
  State<_Kept> createState() => _KeptState();
}

class _KeptState extends State<_Kept> {
  @override
  void initState() {
    super.initState();
    widget.made();
  }

  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}
