import 'package:flutter_hbb/duo/duo_editor.dart';
import 'package:flutter_hbb/duo/duo_display_size.dart';
import 'package:flutter_hbb/duo/duo_keybar.dart';
import 'package:flutter_hbb/duo/duo_preview.dart';
// Offline phone-sized previews. DUO_SHOTS points to an existing output folder.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/duo/duo_gestures.dart';
import 'package:flutter_hbb/duo/duo_keyboard.dart';
import 'package:flutter_hbb/duo/duo_keypad.dart';
import 'package:flutter_hbb/duo/duo_laptop.dart';
import 'package:flutter_hbb/duo/duo_remote.dart';
import 'package:flutter_hbb/duo/duo_remote_link.dart';
import 'package:flutter_hbb/generated_bridge.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_test/flutter_test.dart';

class _NoRust implements RustdeskImpl {
  @override
  dynamic noSuchMethod(Invocation i) {
    final name = '${i.memberName}';
    if (name.contains('translate')) return '${i.namedArguments[#name]}';
    if (name.contains('"is')) return false;
    if ('${i.namedArguments[#key]}'.contains('awake')) return 'N'; // a plugin
    return name.contains('Sync') || name.contains('et') ? '' : null;
  }
}

final _shots = Platform.environment['DUO_SHOTS'];

Future<void> _fonts() async {
  final flutter = Platform.environment['FLUTTER_ROOT'];
  final dir = '$flutter/bin/cache/artifacts/material_fonts';
  const mac = '/System/Library/Fonts/SFNS.ttf';
  for (final (family, file) in [
    ('Roboto', '$dir/Roboto-Regular.ttf'),
    ('MaterialIcons', '$dir/MaterialIcons-Regular.otf'),
    for (final f in ['CupertinoSystemText', 'CupertinoSystemDisplay'])
      (f, File(mac).existsSync() ? mac : '$dir/Roboto-Regular.ttf'),
  ]) {
    final bytes = File(file).readAsBytesSync();
    await (FontLoader(family)
          ..addFont(Future.value(ByteData.sublistView(bytes))))
        .load();
  }
}

void main() {
  setUpAll(() async {
    platformFFI.setBindingForTesting(_NoRust());
    isTest = true;
    await initGlobalFFI();
    if (_shots != null) await _fonts();
  });

  for (final wide in [false, true]) {
    for (final name in [
      'keybar',
      'size',
      'remote-settings',
      'style',
      'tall-keyboard',
      'remote',
      'arrows',
      'numbers',
      'typing',
      'editor',
      'address',
      'password',
      'monitor',
      'monitor-settings',
      'monitor-windows'
    ]) {
      testWidgets('${wide ? "landscape" : "portrait"} $name', (t) async {
        addTearDown(t.view.reset);
        t.view.devicePixelRatio = 3;
        t.view.physicalSize =
            wide ? const Size(2796, 1290) : const Size(1290, 2796);
        t.view.viewPadding = wide
            ? const FakeViewPadding(left: 177, right: 177, bottom: 63)
            : const FakeViewPadding(top: 177, bottom: 102);
        t.view.padding = t.view.viewPadding;
        if ([
          'keybar',
          'typing',
          'editor',
          'address',
          'password',
          'style',
          'tall-keyboard'
        ].contains(name)) {
          t.view.viewInsets = FakeViewPadding(
              bottom: wide ? (name == 'tall-keyboard' ? 780 : 600) : 1014);
        }
        final panel = switch (name) {
          'typing' || 'tall-keyboard' => DuoRemotePanel.iPhone,
          'numbers' => DuoRemotePanel.numbers,
          'arrows' => DuoRemotePanel.arrows,
          _ => null,
        };
        duoPreviewOptions = {
          'offline',
          if (name.startsWith('monitor')) 'monitor',
          if (name == 'monitor-settings') 'settings',
          if (name == 'monitor-windows') 'windows'
        };
        final home = name == 'size'
            ? Scaffold(
                backgroundColor: Colors.black,
                body: SafeArea(
                    child:
                        Center(child: DuoDisplaySizePicker(onChanged: () {}))))
            : name == 'keybar'
                ? Scaffold(body: Center(child: DuoKeyBar(ffi: gFFI)))
                : name.startsWith('monitor')
                    ? duoPreviewHome()
                    : ['editor', 'address', 'password', 'style'].contains(name)
                        ? DuoEditor(field: {
                            if (name == 'style')
                              'runs': [
                                {'n': 12, 'f': 'Helvetica', 'z': 14}
                              ],
                            'id': 1,
                            'app': 'Test',
                            'text': 'Example text',
                            'sel': [12, 12],
                            if (name != 'editor' && name != 'style')
                              'enter': true,
                            if (name == 'password') 'secret': true,
                          })
                        : DuoRemotePage(
                            link: DuoRemoteLink('', directPort: 0),
                            panel: panel);
        await t.pumpWidget(MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: ThemeData(platform: TargetPlatform.iOS),
            home: home));
        await t.pump();
        await t.pump(const Duration(milliseconds: 600));
        if (name == 'remote-settings') {
          await t.tap(find.byIcon(Icons.tune));
          await t.pump();
          await t.pump(const Duration(milliseconds: 600));
        }
        if (name == 'style' && find.text('Aa').evaluate().isNotEmpty) {
          await t.tap(find.text('Aa'));
          await t.pump();
          await t.pump(const Duration(milliseconds: 600));
        }
        for (final pad in find.byType(DuoGestureRegion).evaluate()) {
          debugPrint('PAD $name $wide ${(pad.renderObject as RenderBox).size}');
        }
        if (name == 'monitor-settings') {
          await t.pump(const Duration(seconds: 5));
          await t.pump(const Duration(milliseconds: 600));
        }
        final error = t.takeException();
        if (error != null) debugPrint('LAYOUT $name $wide $error');
        await expectLater(find.byType(MaterialApp),
            matchesGoldenFile('$_shots/${wide ? "wide" : "tall"}-$name.png'));
        await t.pumpWidget(const SizedBox());
        await t.pump(const Duration(seconds: 1));
      }, skip: _shots == null); // it only draws pictures
    }
  }
}
