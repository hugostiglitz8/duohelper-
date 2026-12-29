import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_hbb/duo/duo_library.dart';
import 'package:flutter_hbb/duo/duo_status.dart';
import 'package:flutter_hbb/duo/duo_toolbar.dart';
import 'package:flutter_test/flutter_test.dart';

Future<ui.Image> picture(int w, int h) {
  final r = ui.PictureRecorder();
  Canvas(r).drawRect(Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
      Paint()..color = const Color(0xFF336699));
  return r.endRecording().toImage(w, h);
}

void main() {
  final bar = DuoToolbar.instance;
  const all = Rect.fromLTWH(0, 0, 400, 800);
  final sent = <Map<String, dynamic>>[];

  setUp(() {
    sent.clear();
    bar.onForTest = true;
    DuoLibrary.instance
      ..features = {'toolbar'}
      ..send = sent.add;
    bar.handle({
      'type': 'toolbar-at',
      'n': 5,
      'at': [0, 0.01, 1, 0.05],
      'read': true,
    });
  });

  test('off: the helper is told to stop, and what still comes is not kept', () {
    bar.onForTest = false;
    bar.connected();
    expect(sent, isEmpty);
    bar.handle({
      'type': 'toolbar-at',
      'n': 5,
      'at': [0, 0, 1, 0.1],
      'read': true
    });
    expect(bar.area, isNull);
    bar.onForTest = true;
    bar.connected();
    expect(sent.single, {'cmd': 'toolbar', 'watch': true});
  });

  test('sizes and place: over the real one, as wide as the picture', () {
    expect(20 * DuoToolbarZoomed.zoomFor(const Size(390, 40)), 44);
    expect(DuoToolbarZoomed.zoomFor(const Size(390, 200)), 1);
    const screen = Size(400, 800);
    expect(duoToolbarPlace(const Rect.fromLTWH(0, 10, 400, 40), all, screen),
        const Rect.fromLTWH(0, 10, 400, 88));
    // Beside the side rail.
    expect(
        duoToolbarPlace(const Rect.fromLTWH(0, 10, 340, 40),
            const Rect.fromLTWH(0, 0, 340, 800), screen),
        const Rect.fromLTWH(0, 10, 340, 88));
    // Small windows: at the right edge, and low on the screen.
    expect(duoToolbarPlace(const Rect.fromLTWH(290, 10, 100, 40), all, screen),
        rectMoreOrLessEquals(const Rect.fromLTWH(276, 10, 124, 88)));
    expect(
        duoToolbarPlace(const Rect.fromLTWH(0, 760, 400, 40), all, screen).top,
        700);
  });

  test('nothing over the sidebar (Finder): that goes too', () {
    const area = Rect.fromLTWH(0, 0, 1, .06),
        own = Rect.fromLTWH(.01, .02, .08, .02);
    expect(duoToolbarGap(area, own).wide, closeTo(.09, .001));
    expect(duoToolbarGap(area, own, .28).wide, closeTo(.28, .001));
    // A button right beside the lights, or a second row below them.
    expect(duoToolbarGap(area, own, .05).wide, closeTo(.09, .001));
  });

  test("the gap of the window's own lights", () {
    // Safari, 52 high; with tabs below it 90.
    const lights = Rect.fromLTWH(20, 19, 54, 14);
    expect(duoToolbarGap(const Rect.fromLTWH(0, 0, 800, 52), lights),
        (wide: 74.0, row: true));
    expect(duoToolbarGap(const Rect.fromLTWH(0, 0, 800, 90), lights),
        (wide: 74.0, row: false));
    // Without the gap a narrow one can be less wide than its window.
    const screen = Size(400, 800);
    expect(
        duoToolbarPlace(const Rect.fromLTWH(100, 10, 120, 40), all, screen, 60)
            .width,
        closeTo(132, .01));
    expect(
        duoToolbarPlace(const Rect.fromLTWH(0, 10, 400, 40), all, screen, 60),
        const Rect.fromLTWH(0, 10, 400, 88));
  });

  test('room to slide out from under the camera', () {
    const place = Rect.fromLTWH(0, 0, 466, 78);
    final camera = Rect.fromCircle(center: const Offset(418, 48), radius: 18.5);
    expect(duoToolbarRoom(place, const []), (0, 0));
    expect(duoToolbarRoom(place, [camera]), (0, 74.5));
    // As iOS says it, with the corner around the camera.
    const ios = [Rect.fromLTWH(399, 29, 37, 37), Rect.fromLTWH(382, 0, 84, 82)];
    expect(duoOnlyCameras(ios), [ios.first]);
    expect(duoToolbarRoom(place, duoOnlyCameras(ios)), (0, 75));
    // Upside down, or on its side: at the left, or lower than the toolbar.
    expect(
        duoToolbarRoom(place,
            [Rect.fromCircle(center: const Offset(48, 48), radius: 18.5)]),
        (74.5, 0));
    expect(
        duoToolbarRoom(place,
            [Rect.fromCircle(center: const Offset(418, 600), radius: 18.5)]),
        (0, 0));
    // Beside the side rail, which is under the camera.
    expect(
        duoToolbarRoom(const Rect.fromLTWH(0, 0, 382, 78), [camera]), (0, 0));
  });

  test('a tap means the button under it, or the nearest close by', () {
    const tools = [
      DuoTool(0, 'Back', Rect.fromLTWH(0.1, 0.01, 0.05, 0.02)),
      DuoTool(1, 'Forward', Rect.fromLTWH(0.16, 0.01, 0.05, 0.02)),
    ];
    int? at(double x, double y) =>
        duoToolAt(tools, Offset(x / 400, y / 800), all.size, 5)?.index;
    expect(at(50, 16), 0);
    expect(at(61, 16), 0); // between them, nearer to the first
    expect(at(63, 16), 1);
    expect(at(50, 28), 0); // 4 below
    expect(at(50, 31), isNull);
    expect(at(200, 16), isNull);
  });

  testWidgets('zoomed: grows out of the real one, a tap is the same place',
      (t) async {
    final image = (await t.runAsync(() => picture(800, 1600)))!;
    const small = Rect.fromLTWH(0, 0, 400, 40);
    final paint = find.descendant(
        of: find.byType(DuoToolbarZoomed), matching: find.byType(CustomPaint));
    Future<Offset?> tap(double x,
        {double slide = 0, (double, double) room = (0, 0)}) async {
      Offset? at;
      await t.pumpWidget(MaterialApp(
          key: UniqueKey(),
          home: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                  width: 400,
                  height: 88,
                  child: DuoToolbarZoomed(
                      image: image,
                      area: const Rect.fromLTWH(0, 0.01, 1, 0.05),
                      small: small,
                      left: 0,
                      room: room,
                      onTap: (p, zoom, _) => at = p)))));
      // The first picture of it is the real one.
      final scale = t.getRect(paint).width / (880 + room.$1 + room.$2);
      final all = t.getRect(paint);
      final r = Rect.fromLTRB(all.left + room.$1 * scale, all.top,
          all.right - room.$2 * scale, all.bottom);
      for (final (a, b) in [
        (r.left, small.left),
        (r.top, small.top),
        (r.right, small.right),
        (r.bottom, small.bottom)
      ]) {
        expect(a, closeTo(b, 0.01));
      }
      await t.tapAt(Offset(x, 20));
      expect(at, isNull); // not while it grows
      await t.pumpAndSettle();
      expect(t.getRect(paint).width, closeTo(880 + room.$1 + room.$2, 0.01));
      if (slide != 0) {
        await t.drag(find.byType(DuoToolbarZoomed), Offset(slide, 0));
        await t.pumpAndSettle();
      }
      await t.tapAt(Offset(x, 44));
      return at;
    }

    expect((await tap(220))!.dx, closeTo(0.25, 0.001));
    expect((await tap(220))!.dy, closeTo(0.5, 0.001));
    expect((await tap(378, slide: -900))!.dx, closeTo(0.975, 0.001));
    // Further, at both ends. A tap beside it does nothing.
    const room = (60.0, 74.5);
    // The left one is clear of the camera from the start (the owner).
    expect((await tap(280, room: room))!.dx, closeTo(0.25, 0.001));
    expect((await tap(82, room: room))!.dx, closeTo(0.025, 0.001));
    expect(
        (await tap(303.5, slide: -900, room: room))!.dx, closeTo(0.975, 0.001));
    expect(await tap(378, slide: -900, room: room), isNull);
    expect((await tap(82, slide: 900, room: room))!.dx, closeTo(0.025, 0.001));
    expect(await tap(30, slide: 900, room: room), isNull);
  });
}
