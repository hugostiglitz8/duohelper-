import 'package:flutter/material.dart';
import 'package:flutter_hbb/duo/duo_editor.dart';
import 'package:flutter_hbb/duo/duo_library.dart';
import 'package:flutter_test/flutter_test.dart';

// An answer counts for its own question only, however late it comes.
// Only the transport is simulated. No field, key or clipboard is accessed.
void main() {
  final editor = DuoFieldText.instance;
  final library = DuoLibrary.instance;
  final requests = <Map<String, dynamic>>[];

  setUp(() {
    requests.clear();
    editor.reset();
    library.send = requests.add;
  });

  tearDown(() {
    editor.reset();
    library.send = null;
  });

  /// [to]: the request it answers. Older helpers don't say.
  Map<String, dynamic> reply(bool ok, [Map<String, dynamic>? to]) => {
        'type': 'text-put',
        'ok': ok,
        'why': ok ? '' : 'gone',
        if (to != null) 'n': to['n'],
      };

  for (final old in [false, true]) {
    final who = old ? ', older helper' : '';

    testWidgets('a late read does not answer the next one$who', (t) async {
      final first = editor.read();
      await t.pump(const Duration(seconds: 5));
      expect(await first, isNull);
      final second = editor.read();
      expect(requests.map((r) => r['cmd']), ['text', 'text']);
      for (final (i, id) in [41, 42].indexed) {
        library.handle({
          'type': 'text',
          'ok': true,
          'id': id,
          if (!old) 'n': requests[i]['n'],
        });
      }
      await t.pump();
      expect((await second)?['id'], 42);
    });

    testWidgets('a late failure does not answer the next write$who', (t) async {
      final first = editor.put({'id': 41, 'text': 'first'});
      await t.pump(const Duration(seconds: 13));
      expect(await first, 'lost');
      final second = editor.put({'id': 42, 'text': 'second'});
      library.handle(reply(false, old ? null : requests[0]));
      library.handle(reply(true, old ? null : requests[1]));
      await t.pump();
      expect(await second, isNull);
      expect(requests.map((r) => r['id']), [41, 42]);
    });
  }

  testWidgets('reset ends the pending write and an idle late reply is ignored',
      (t) async {
    final first = editor.put({'id': 41, 'text': 'first'});
    library.reset();
    library.send = requests.add;
    await t.pump();
    expect(await first, 'lost');
    library.handle(reply(false));
    final second = editor.put({'id': 42, 'text': 'second'});
    library.handle(reply(true));
    await t.pump();
    expect(await second, isNull);
  });

  testWidgets('a write without a connection does not disturb the next one',
      (t) async {
    library.send = null;
    expect(await editor.put({'id': 41, 'text': 'first'}), 'lost');
    expect(requests, isEmpty);
    library.send = requests.add;
    final next = editor.put({'id': 42, 'text': 'second'});
    library.handle(reply(true));
    await t.pump();
    expect(await next, isNull);
    expect(requests.single['id'], 42);
  });

  testWidgets(
      'a stale success leaves the editor open for the retry\'s own answer',
      (t) async {
    await t.pumpWidget(MaterialApp(
        home: Builder(
            builder: (context) => TextButton(
                onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => DuoEditor(field: {
                          'id': 7,
                          'app': 'Test',
                          'text': 'one',
                          'sel': [3, 3],
                          'enter': true,
                        }))),
                child: const Text('open')))));
    await t.tap(find.text('open'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    await t.tap(find.bySemanticsLabel('Return'));
    await t.pump();
    await t.pump(const Duration(seconds: 11));
    expect(find.text('Keep Editing'), findsNothing);
    await t.pump(const Duration(seconds: 2));
    await t.pump(const Duration(milliseconds: 500));
    expect(find.text('Keep Editing'), findsOneWidget);
    expect(find.text('The Mac didn\'t answer'), findsOneWidget);
    await t.tap(find.text('Keep Editing'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    await t.enterText(find.byType(EditableText), 'two');
    await t.tap(find.bySemanticsLabel('Return'));
    await t.pump();
    expect(requests.map((r) => r['id']), [7, 7]);
    expect(requests.map((r) => r['text']), ['one', 'two']);
    expect(requests.every((r) => r['enter'] == true), isTrue);
    // A succeeded on the Mac. The same field ID is now closed there.
    library.handle(reply(true, requests[0]));
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    expect(find.byType(DuoEditor), findsOneWidget);
    library.handle(reply(false, requests[1]));
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    expect(find.text('Keep Editing'), findsOneWidget);
    expect(find.text('two'), findsOneWidget);
  });
}
