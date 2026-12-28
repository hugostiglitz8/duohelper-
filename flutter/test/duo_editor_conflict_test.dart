import 'package:flutter/material.dart';
import 'package:flutter_hbb/duo/duo_actions.dart';
import 'package:flutter_hbb/duo/duo_editor.dart';
import 'package:flutter_hbb/duo/duo_editor_text.dart';
import 'package:flutter_hbb/duo/duo_library.dart';
import 'package:flutter_test/flutter_test.dart';

/// Text that changed on the Mac while the editor was open is only replaced
/// when you say so.
void main() {
  final sent = <Map<String, dynamic>>[];
  String? Function(Map<String, dynamic>) mac = (_) => null;

  setUp(() {
    sent.clear();
    DuoFieldText.instance.samplePut = (m) {
      sent.add(m);
      return mac(m);
    };
  });
  tearDown(() => DuoFieldText.instance
    ..samplePut = null
    ..sample = null);

  Future<void> open(WidgetTester t, {bool enter = false}) async {
    await t.pumpWidget(MaterialApp(
        home: Builder(
            builder: (c) => TextButton(
                onPressed: () => Navigator.of(c).push(MaterialPageRoute(
                    builder: (_) => DuoEditor(field: {
                          'id': 7,
                          'app': 'Notes',
                          'text': 'one',
                          'sel': [3, 3],
                          if (enter) 'enter': true,
                        }))),
                child: const Text('open')))));
    await t.tap(find.text('open'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
  }

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 5; i++) {
      await t.pump(const Duration(milliseconds: 300));
    }
  }

  Future<void> back(WidgetTester t) async {
    await t.tap(find.bySemanticsLabel('Back to the Mac'));
    await settle(t);
  }

  testWidgets('newer text: asks, keeps the page, replaces only on request',
      (t) async {
    mac = (m) => m['over'] == true ? null : 'changed';
    await open(t);
    await t.enterText(find.byType(EditableText), 'one two');
    await back(t);
    expect(sent.single.containsKey('over'), false);
    expect(find.text('Replace the Mac\'s Text'), findsOneWidget);

    await t.tap(find.text('Keep Editing'));
    await settle(t);
    expect(find.byType(DuoEditor), findsOneWidget);
    expect(sent.length, 1);

    // Leaving again asks again.
    await back(t);
    expect(sent.last.containsKey('over'), false);
    await t.tap(find.text('Replace the Mac\'s Text'));
    await settle(t);
    expect(sent.length, 3);
    expect(sent.last['over'], true);
    expect(sent.last['text'], 'one two');
    expect(find.byType(DuoEditor), findsNothing);
  });

  testWidgets('replacing after the blue return still presses Enter', (t) async {
    mac = (m) => m['over'] == true ? null : 'changed';
    await open(t, enter: true);
    await t.tap(find.bySemanticsLabel('Return'));
    await settle(t);
    await t.tap(find.text('Replace the Mac\'s Text'));
    await settle(t);
    expect(sent.last['over'], true);
    expect(sent.last['enter'], true);
  });

  testWidgets('a cursor that went elsewhere: offers to put it there',
      (t) async {
    mac = (m) => m['over'] == true ? null : 'place';
    await open(t);
    await t.enterText(find.byType(EditableText), 'x');
    await back(t);
    await t.tap(find.text('Put It at the Cursor'));
    await settle(t);
    expect(sent.last['over'], true);
  });

  testWidgets('a field that is gone can\'t be replaced', (t) async {
    mac = (_) => 'moved';
    await open(t);
    await t.enterText(find.byType(EditableText), 'x');
    await back(t);
    expect(find.text('Replace the Mac\'s Text'), findsNothing);
    expect(find.text('Put It at the Cursor'), findsNothing);
    expect(find.text('Copy It and Go Back'), findsOneWidget);
  });

  testWidgets('a text that may not be all there stays open', (t) async {
    mac = (_) => 'unsure';
    await open(t, enter: true);
    await t.enterText(find.byType(EditableText), 'one two');
    await t.tap(find.bySemanticsLabel('Return'));
    await settle(t);
    expect(find.text('The text may not be all there'), findsOneWidget);
    expect(find.text('Press Return'), findsNothing);
    await t.tap(find.text('Keep Editing'));
    await settle(t);
    expect(find.byType(DuoEditor), findsOneWidget);
    expect(find.text('one two'), findsOneWidget);
    expect(sent.length, 1);
  });

  testWidgets('a Return that wasn\'t pressed is pressed on request', (t) async {
    mac = (m) => m['over'] == true ? null : 'enter';
    await open(t, enter: true);
    await t.tap(find.bySemanticsLabel('Return'));
    await settle(t);
    expect(sent.single.containsKey('over'), false);
    await t.tap(find.text('Press Return'));
    await settle(t);
    expect(sent.last['over'], true);
    expect(sent.last['enter'], true);
    expect(find.byType(DuoEditor), findsNothing);
  });

  group('two tabs', () {
    var field = <String, dynamic>{};
    String onPage(WidgetTester t) =>
        t.widget<EditableText>(find.byType(EditableText)).controller.text;

    setUp(() {
      field = {
        'ok': true,
        'id': 8,
        'app': 'Notes',
        'text': 'newer',
        'sel': [5, 5],
      };
      DuoFieldText.instance.sample = () => field;
      mac = (m) => m['id'] == field['id'] ? null : 'changed';
    });

    Future<void> conflict(WidgetTester t) async {
      await open(t);
      await t.enterText(find.byType(EditableText), 'mine');
      await back(t);
      expect(find.text('The text changed on the Mac'), findsOneWidget);
      await t.tap(find.text('Show Both Texts'));
      await settle(t);
    }

    testWidgets('the Mac\'s text and yours, each keeps its changes', (t) async {
      await conflict(t);
      expect(onPage(t), 'newer');
      await t.enterText(find.byType(EditableText), 'newer, both');
      await t.tap(find.text('From iPhone'));
      await settle(t);
      expect(onPage(t), 'mine');
      expect(find.bySemanticsLabel('Back to the Mac'), findsNothing);
      await t.tap(find.text('On the Mac'));
      await settle(t);
      expect(onPage(t), 'newer, both');
      await back(t);
      expect(sent.last['id'], 8);
      expect(sent.last['text'], 'newer, both');
      expect(sent.last.containsKey('over'), false);
      expect(find.byType(DuoEditor), findsNothing);
    });

    testWidgets('back is off in your tab', (t) async {
      await conflict(t);
      await t.tap(find.text('From iPhone'));
      await settle(t);
      // Not the tap itself: its message needs the whole app around it.
      expect(
          find.ancestor(
              of: find.byWidgetPredicate(
                  (w) => w is DuoRailCircle && w.label == 'Back to the Mac'),
              matching: find
                  .byWidgetPredicate((w) => w is AbsorbPointer && w.absorbing)),
          findsOneWidget);
    });

    testWidgets('Use This Text asks before it replaces the Mac\'s', (t) async {
      await conflict(t);
      await t.tap(find.text('From iPhone'));
      await settle(t);
      await t.tap(find.text('Use This Text'));
      await settle(t);
      expect(find.text('Replace the Mac\'s text?'), findsOneWidget);
      await t.tap(find.text('Cancel'));
      await settle(t);
      await t.tap(find.text('On the Mac'));
      await settle(t);
      expect(onPage(t), 'newer');
    });

    testWidgets('Replace puts yours in the field and closes', (t) async {
      await conflict(t);
      await t.tap(find.text('From iPhone'));
      await settle(t);
      await t.tap(find.text('Use This Text'));
      await settle(t);
      await t.tap(find.text('Replace'));
      await settle(t);
      expect(sent.last['id'], 8);
      expect(sent.last['text'], 'mine');
      expect(sent.last.containsKey('enter'), false);
      expect(find.byType(DuoEditor), findsNothing);
    });

    testWidgets('Replace that the Mac can\'t take: the editor stays',
        (t) async {
      await conflict(t);
      await t.tap(find.text('From iPhone'));
      await settle(t);
      mac = (_) => 'lost';
      await t.tap(find.text('Use This Text'));
      await settle(t);
      await t.tap(find.text('Replace'));
      await settle(t);
      expect(find.text('The Mac didn\'t answer'), findsOneWidget);
      await t.tap(find.text('Keep Editing'));
      await settle(t);
      expect(onPage(t), 'mine');
      expect(find.text('Use This Text'), findsNothing); // the Mac's tab
      await t.tap(find.bySemanticsLabel('Undo'));
      await settle(t);
      expect(onPage(t), 'newer');
    });

    testWidgets('changed once more: nothing written is lost', (t) async {
      await conflict(t);
      await t.enterText(find.byType(EditableText), 'both');
      field = {...field, 'id': 9, 'text': 'newest'};
      await back(t);
      await t.tap(find.text('Show Both Texts'));
      await settle(t);
      expect(onPage(t), 'newest');
      await t.tap(find.text('From iPhone 1'));
      await settle(t);
      expect(onPage(t), 'mine');
      await t.tap(find.text('From iPhone 2'));
      await settle(t);
      expect(onPage(t), 'both');
    });

    testWidgets('nothing written: only the new text, no tabs', (t) async {
      await open(t, enter: true);
      await t.tap(find.bySemanticsLabel('Return'));
      await settle(t);
      await t.tap(find.text('Show the Text'));
      await settle(t);
      expect(onPage(t), 'newer');
      expect(find.text('From iPhone'), findsNothing);
    });

    testWidgets('can\'t be read again: the first reading is kept', (t) async {
      final asked = <Map<String, dynamic>>[];
      DuoFieldText.instance.sample = null;
      DuoLibrary.instance.send = (m) {
        asked.add(m);
        Future.microtask(() => DuoFieldText.instance.handle({
              'type': 'text',
              'ok': false,
              'why': 'long',
              if (m['n'] != null) 'n': m['n'],
            }));
      };
      addTearDown(() => DuoLibrary.instance.send = null);
      mac = (m) => m['over'] == true ? null : 'changed';
      await open(t);
      await t.enterText(find.byType(EditableText), 'mine');
      await back(t);
      final text = asked.where((m) => m['cmd'] == 'text').single;
      expect(text['again'], 7);
      await t.tap(find.text('Replace the Mac\'s Text'));
      await settle(t);
      expect(sent.last['id'], 7);
      expect(sent.last['over'], true);
      expect(find.byType(DuoEditor), findsNothing);
    });

    testWidgets('another field by now: asks as before', (t) async {
      field['app'] = 'Mail';
      await open(t);
      await t.enterText(find.byType(EditableText), 'mine');
      await back(t);
      expect(find.text('Copy It and Go Back'), findsOneWidget);
    });
  });

  test('taking over the other text keeps its look, and undo goes back', () {
    DuoTextController c(String s, bool bold) => DuoTextController(s, runs: [
          {'n': s.length, 'f': 'Helvetica', 'z': 12, if (bold) 'b': true}
        ]);
    final a = c('newer', false), b = c('mine', true);
    a.takeFrom(b);
    expect(a.text, 'mine');
    expect(a.runs, b.runs);
    a.undo();
    expect(a.text, 'newer');
    expect(a.runs.single.containsKey('b'), false);
  });
}
