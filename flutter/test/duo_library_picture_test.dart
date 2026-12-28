// Draws the App Library to PNG files, for a look without the simulator:
//   DUO_SHOT=<folder> flutter test test/duo_library_picture_test.dart
// The folder needs library.json: a JSON list of DuoDisplay's "library" and
// "library-icon" messages. Skipped without DUO_SHOT.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/duo/duo_library.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final dir = Platform.environment['DUO_SHOT'];
  testWidgets('pictures', skip: dir == null, (t) async {
    await t.runAsync(() async {
      Future<void> font(String name, String path) => (FontLoader(name)
            ..addFont(Future.value(
                ByteData.sublistView(File(path).readAsBytesSync()))))
          .load();
      await font('SF', '/System/Library/Fonts/SFNS.ttf');
      await font('MaterialIcons',
          '${Platform.environment['HOME']}/dev/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
    });
    t.view.physicalSize = const Size(1398, 2034); // the cover screen
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    final lib = DuoLibrary.instance;
    lib.send = (_) {};
    lib.handle({
      'type': 'hello',
      'features': ['library']
    });
    for (final m
        in jsonDecode(File('$dir/library.json').readAsStringSync()) as List) {
      lib.handle(m as Map<String, dynamic>);
    }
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
        home: Builder(
            builder: (c) => GestureDetector(
                onTap: () => duoOpenLibrary(c),
                child: Container(
                    decoration: const BoxDecoration(
                        gradient: LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [
                      Color(0xFF1F2A44),
                      Color(0xFF4A2F5E),
                      Color(0xFFB0643C)
                    ]))))),
      ),
    ));
    await t.tapAt(const Offset(200, 300));
    await t.pumpAndSettle();

    Future<void> shot(String name) async {
      await t.runAsync(() async {
        for (final e in find.byType(Image).evaluate()) {
          await precacheImage((e.widget as Image).image, e);
        }
      });
      await t.pumpAndSettle();
      await t.runAsync(() async {
        final box =
            key.currentContext!.findRenderObject() as RenderRepaintBoundary;
        final image = await box.toImage(pixelRatio: 3);
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        File('$dir/$name.png').writeAsBytesSync(png!.buffer.asUint8List());
      });
    }

    await shot('library');
    await t.enterText(find.byType(TextField), 'pro');
    await t.pumpAndSettle();
    await shot('library-search');
  });
}
