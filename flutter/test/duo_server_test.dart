// The card that a fresh install without a built-in server shows.
import 'package:flutter/material.dart';
import 'package:flutter_hbb/duo/duo_defaults.dart';
import 'package:flutter_hbb/duo/duo_server.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('no server is built in unless the build names one', () {
    expect(kDuoServer, '');
    expect(kDuoServerKey, '');
  });

  // The closed Duo, the narrowest iPhone with iOS 15, one on its side.
  for (final size in const [Size(466, 678), Size(320, 568), Size(844, 390)]) {
    testWidgets('the card fits ${size.width} x ${size.height}', (t) async {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final did = <String>[];
      await t.pumpWidget(MaterialApp(
          home: Scaffold(
              body: SingleChildScrollView(
                  child: DuoServerCardBody(
                      onServer: () => did.add('server'),
                      onClose: () => did.add('close'))))));
      expect(t.takeException(), isNull);
      expect(find.textContaining('Enable direct IP access'), findsOneWidget);
      await t.ensureVisible(find.text('Enter My Server'));
      await t.tap(find.text('Enter My Server'));
      await t.ensureVisible(find.byIcon(Icons.close));
      await t.tap(find.byIcon(Icons.close));
      expect(did, ['server', 'close']);
    });
  }
}
