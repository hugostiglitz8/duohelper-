import 'package:flutter/material.dart';
import 'package:flutter_hbb/duo/duo_library.dart';
import 'package:flutter_hbb/duo/duo_window.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final names = [
    '8BitDo', 'Xcode', 'iMovie', 'App Store', 'Final Cut Pro', 'AdGuard', //
    'Safari', 'Zoom', 'Mail', 'Notes', 'Music', 'Maps', 'Terminal'
  ];
  final lib = DuoLibrary.instance;
  late List<Map<String, dynamic>> sent;

  setUp(() {
    lib.reset();
    sent = [];
    lib.send = sent.add;
    lib.handle({
      'type': 'hello',
      'features': ['apps', 'library']
    });
    lib.handle({
      'type': 'library',
      'apps': [
        for (final n in names) {'id': n, 'name': n}
      ]
    });
  });

  test('A to Z whatever the case, digits last', () {
    expect(lib.apps.first.name, 'AdGuard');
    expect(lib.apps.last.name, '8BitDo');
    final i = lib.apps.indexWhere((a) => a.name == 'iMovie');
    expect(lib.apps[i - 1].name, 'Final Cut Pro');
  });

  test('search: start of the name, then a later word, then anywhere', () {
    List<String> find(String q) =>
        [for (final a in duoSearchLibrary(lib.apps, q)) a.name];
    expect(find('ma'), ['Mail', 'Maps']);
    expect(find('cut'), ['Final Cut Pro']);
    expect(find('S'), ['Safari', 'App Store', 'Maps', 'Music', 'Notes']);
    expect(find('qq'), isEmpty);
  });

  test('a helper without the feature offers no library', () {
    lib.reset();
    lib.handle({
      'type': 'hello',
      'features': ['apps', 'focus']
    });
    expect(lib.available, false);
  });

  test('dock: asked on hello, set and answered', () {
    lib.handle({
      'type': 'hello',
      'features': ['apps', 'library', 'dock']
    });
    expect(sent.last, {'cmd': 'dock'});
    expect(duoDockHidden.value, null);
    expect(lib.handle({'type': 'dock', 'hidden': false}), true);
    expect(duoDockHidden.value, false);
    duoDock(hide: true);
    expect(sent.last, {'cmd': 'dock', 'hidden': true});
    lib.reset();
    expect(duoDockHidden.value, null);
  });

  Future<void> show(WidgetTester t) async {
    t.view.physicalSize = const Size(466 * 3, 678 * 3);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
        home: Builder(
            builder: (c) => TextButton(
                onPressed: () => duoOpenLibrary(c), child: const Text('go')))));
    await t.tap(find.text('go'));
    await t.pumpAndSettle();
  }

  testWidgets('asks for icons in small lines, once each', (t) async {
    await show(t);
    final asked = [
      for (final m in sent)
        if (m['cmd'] == 'icons') ...(m['ids'] as List)
    ];
    expect(asked, contains('AdGuard'));
    expect(asked.toSet().length, asked.length);
    expect(
        sent.where((m) => m['cmd'] == 'icons' && (m['ids'] as List).length > 8),
        isEmpty);
  });

  testWidgets('tap an app: opens it and closes the library', (t) async {
    await show(t);
    await t.tap(find.text('App Store'));
    await t.pumpAndSettle();
    expect(sent.last, {'cmd': 'open', 'id': 'App Store'});
    expect(find.byType(DuoLibraryView), findsNothing);
  });

  testWidgets('type and press go: opens the first result', (t) async {
    await show(t);
    await t.enterText(find.byType(TextField), 'saf');
    await t.pumpAndSettle();
    expect(find.text('Mail'), findsNothing);
    await t.testTextInput.receiveAction(TextInputAction.go);
    await t.pumpAndSettle();
    expect(sent.last, {'cmd': 'open', 'id': 'Safari'});
  });

  testWidgets('our buttons hide until the library has faded out', (t) async {
    late BuildContext ctx;
    await t.pumpWidget(MaterialApp(home: Builder(builder: (c) {
      ctx = c;
      return const SizedBox();
    })));
    expect(duoOpenLibrary(ctx), true);
    expect(duoLibraryOpen.value, true);
    await t.pumpAndSettle();
    await t.tap(find.byIcon(Icons.close));
    await t.pump(const Duration(milliseconds: 50));
    expect(duoLibraryOpen.value, true);
    await t.pumpAndSettle();
    expect(duoLibraryOpen.value, false);
  });

  testWidgets('the letter index jumps', (t) async {
    await show(t);
    expect(find.text('Xcode'), findsNothing);
    await t.tap(find.text('X').last);
    await t.pumpAndSettle();
    expect(find.text('Xcode'), findsOneWidget);
  });

  testWidgets('losing the connection closes it', (t) async {
    await show(t);
    lib.reset();
    await t.pumpAndSettle();
    expect(find.byType(DuoLibraryView), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('...but not a message on top of it', (t) async {
    await show(t);
    showDialog(
        context: t.element(find.byType(DuoLibraryView)),
        builder: (_) => const Text('Connection closed'));
    await t.pumpAndSettle();
    lib.reset();
    await t.pumpAndSettle();
    expect(find.byType(DuoLibraryView, skipOffstage: false), findsNothing);
    expect(find.text('Connection closed'), findsOneWidget);
  });
}
