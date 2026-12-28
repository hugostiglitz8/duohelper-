// DuoDesk: copies of HiFi's picture for our own controls.

import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter_hbb/duo/duo_hd_still.dart';
import 'package:flutter_test/flutter_test.dart';

ui.Image _image() {
  final rec = ui.PictureRecorder();
  ui.Canvas(rec);
  return rec.endRecording().toImageSync(2, 2);
}

void main() {
  testWidgets('often while a control shows it, else seldom', (t) async {
    var live = false, taken = 0;
    final given = <ui.Image>[];
    final stills = DuoHdStills(
        take: () async {
          taken++;
          return taken == 1 ? null : _image(); // none yet
        },
        give: (i) async => given.add(i),
        live: () => live);
    stills.start();
    await t.pump();
    expect(taken, 1);
    expect(given, isEmpty);
    for (var i = 0; i < 10; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(taken, inInclusiveRange(4, 5));
    live = true;
    await t.pump(DuoHdStills.seldom);
    final before = taken;
    for (var i = 0; i < 10; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(taken - before, inInclusiveRange(12, 13));
    stills.stop();
    final all = taken;
    await t.pump(const Duration(seconds: 1));
    expect(taken, all);
    expect(given.length, taken - 1);
  });

  testWidgets('one that comes after the end is thrown away', (t) async {
    final late = Completer<ui.Image?>();
    var given = 0;
    final stills = DuoHdStills(
        take: () => late.future, give: (_) async => given++, live: () => true);
    stills.start();
    await t.pump();
    stills.stop();
    final image = _image();
    late.complete(image);
    await t.pump(const Duration(seconds: 1));
    expect(given, 0);
    expect(image.debugDisposed, true);
  });

  testWidgets('goes on after an error', (t) async {
    var taken = 0;
    final stills = DuoHdStills(
        take: () async {
          if (taken++ == 0) throw 'no';
          return null;
        },
        give: (_) async {},
        live: () => false);
    stills.start();
    await t.pump();
    await t.pump(DuoHdStills.seldom);
    expect(taken, 2);
    stills.stop();
    await t.pump(DuoHdStills.seldom);
  });
}
