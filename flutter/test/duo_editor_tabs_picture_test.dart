// Draws the text editor's two tabs and their questions to PNG files:
//   DUO_SHOT=<folder> flutter test test/duo_editor_tabs_picture_test.dart
// Without DUO_SHOT it only checks that everything has room (on a Mac: with its
// font).
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/duo/duo_editor.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final sf = File('/System/Library/Fonts/SFNS.ttf');
  final dir = Platform.environment['DUO_SHOT'];
  for (final (name, size, dark) in [
    ('cover', const Size(466, 678), false),
    ('cover-dark', const Size(466, 678), true),
    ('small', const Size(375, 667), false),
    ('open', const Size(880, 678), false),
  ]) {
    testWidgets(name, skip: !sf.existsSync(), (t) async {
      if (sf.existsSync()) {
        await t.runAsync(() async {
          for (final f in [
            'SF',
            'Roboto',
            'CupertinoSystemText',
            'CupertinoSystemDisplay'
          ]) {
            await (FontLoader(f)
                  ..addFont(
                      Future.value(ByteData.sublistView(sf.readAsBytesSync()))))
                .load();
          }
        });
      }
      t.view.physicalSize = size * 2;
      t.view.devicePixelRatio = 2;
      t.platformDispatcher.platformBrightnessTestValue =
          dark ? Brightness.dark : Brightness.light;
      addTearDown(t.view.reset);
      addTearDown(t.platformDispatcher.clearPlatformBrightnessTestValue);
      Map<String, dynamic> field(int id, String text) => {
            'ok': true,
            'id': id,
            'app': 'Notes',
            'text': text,
            'sel': [0, 0]
          };
      var id = 1;
      DuoFieldText.instance
        ..samplePut = ((_) => 'changed')
        ..sample = () => field(
            ++id,
            'PS: the electrician comes on Monday.\n\nCould you send me photos '
            'of the old plans, and the exact width of the pantry door?');
      addTearDown(() => DuoFieldText.instance
        ..samplePut = null
        ..sample = null);
      final key = GlobalKey();
      await t.pumpWidget(RepaintBoundary(
          key: key,
          child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: ThemeData(fontFamily: 'SF'),
              builder: (c, w) => MediaQuery(
                  data: MediaQuery.of(c).copyWith(
                      padding: const EdgeInsets.only(right: 84, bottom: 20)),
                  child: w!),
              home: DuoEditor(field: field(1, 'Could you send me photos?')))));

      Future<void> look(String what) async {
        for (var i = 0; i < 4; i++) {
          await t.pump(const Duration(milliseconds: 300));
        }
        expect(t.takeException(), null);
        if (dir == null) return;
        await t.runAsync(() async {
          final box =
              key.currentContext!.findRenderObject() as RenderRepaintBoundary;
          final png = await (await box.toImage(pixelRatio: 2))
              .toByteData(format: ui.ImageByteFormat.png);
          File('$dir/$name-$what.png')
              .writeAsBytesSync(png!.buffer.asUint8List());
        });
      }

      await look('0');
      await t.enterText(find.byType(EditableText),
          'Could you send me photos of the kitchen before Friday?');
      await t.tap(find.bySemanticsLabel('Back to the Mac'));
      await look('1-popup');
      await t.tap(find.text('Show Both Texts'));
      await look('2-mac');
      if (name != 'small') {
        final pill =
            t.getRect(find.byType(CupertinoSlidingSegmentedControl<int>));
        expect(pill.center.dx, closeTo(size.width / 2, 1));
      }
      await t.tap(find.text('From iPhone'));
      await look('3-iphone');
      await t.tap(find.text('Use This Text'));
      await look('4-warning');
      await t.tap(find.text('Cancel'));
      await look('3-iphone');
      await t.tap(find.text('On the Mac'));
      await look('2-mac');
      // Changed once more: three tabs.
      await t.enterText(find.byType(EditableText), 'Both.');
      await t.tap(find.bySemanticsLabel('Back to the Mac'));
      await look('5-again');
      await t.tap(find.text('Show Both Texts'));
      await look('6-three');
    });
  }
}
