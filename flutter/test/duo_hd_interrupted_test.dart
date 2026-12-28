import 'package:flutter/material.dart';
import 'package:flutter_hbb/duo/duo_hd.dart';
import 'package:flutter_hbb/duo/duo_picture.dart';
import 'package:flutter_hbb/generated_bridge.dart' show RustdeskImpl;
import 'package:flutter_hbb/models/input_model.dart';
import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uuid/uuid.dart';

// pick() looks up HiFi by session. Keep that link real and record the requests
// where they would cross into Rust.
class _Session extends Fake implements FFI {
  @override
  final sessionId = const Uuid().v4obj();
  @override
  final connType = ConnType.defaultConn;
  @override
  late final ffiModel = FfiModel(WeakReference<FFI>(this));
  @override
  late final inputModel = InputModel(WeakReference<FFI>(this));
}

class _Binding extends Fake implements RustdeskImpl {
  final sent = <bool>[];

  @override
  dynamic noSuchMethod(Invocation call) {
    switch (call.memberName) {
      case #mainDuoHdAvailable:
        return true;
      case #mainGetUseTextureRender:
        return false;
      case #sessionAlternativeCodecs:
        return Future.value('{}');
      case #sessionDuoHd:
        sent.add(call.namedArguments[#on] as bool);
        return Future<void>.value();
      case #sessionPeerOption:
      case #sessionSetImageQuality:
        return Future<void>.value();
    }
    return super.noSuchMethod(call);
  }
}

void main() {
  Future<void> interrupt(WidgetTester t, DuoHd hd) async {
    hd.start();
    await t.pump();
    hd.eventForTest('on');
    expect(hd.state, DuoHdState.on);
    hd.appChanged(AppLifecycleState.paused);
    expect(hd.state, DuoHdState.off);
    hd.appChanged(AppLifecycleState.resumed);
    await t.pump(const Duration(milliseconds: 350));
    expect(hd.state, DuoHdState.off);
  }

  testWidgets('picking Normal during the return delay keeps HiFi off',
      (t) async {
    final rust = _Binding();
    platformFFI.setBindingForTesting(rust);
    final ffi = _Session();
    ffi.ffiModel.pi.displays.add(Display());
    DuoPictureQuality.start(ffi);
    final picture = DuoPictureQuality.of(ffi)!;
    final hd = DuoHd.of(ffi);
    await interrupt(t, hd);
    expect(rust.sent, [true, false]);
    await picture.pick(DuoPictureMode.normal);
    expect(picture.mode, DuoPictureMode.normal);
    await t.pump(const Duration(seconds: 4));
    DuoPictureQuality.stop(ffi);
    expect(rust.sent.where((on) => on), [true]);
    expect(picture.mode, DuoPictureMode.normal);
    expect(hd.state, DuoHdState.off);
  });

  const original = (display: 0, width: 2560, height: 1600);
  const resized = (display: 0, width: 1920, height: 1080);
  late ValueNotifier<DuoHdShown> screen;
  late ValueNotifier<bool> monitor;
  late List<DuoHdShown?> starts;
  late DuoHd hd;

  setUp(() {
    screen = ValueNotifier(original);
    monitor = ValueNotifier(false);
    starts = [];
    hd = DuoHd(
      send: (on, shown, _) {
        if (on) starts.add(shown);
      },
      shown: () => screen.value,
      session: screen,
      monitor: monitor,
      onMonitor: () => monitor.value,
      setUpWifi: () {},
      sayInView: (_) {},
    );
  });

  testWidgets('stop during the return delay keeps HiFi off', (t) async {
    await interrupt(t, hd);
    hd.stop();
    await t.pump(const Duration(seconds: 4));
    expect(starts, [original]);
    expect(hd.state, DuoHdState.off);
  });

  testWidgets('a monitor plugged in during the return delay blocks the restart',
      (t) async {
    await interrupt(t, hd);
    monitor.value = true;
    await t.pump(const Duration(seconds: 4));
    expect(starts, [original]);
    expect(hd.state, DuoHdState.off);
  });

  // the owner, 2026-12-26: unfolded, HiFi kept the folded phone's shape.
  testWidgets('a fold right after a start or another fold counts', (t) async {
    const folded = (display: 0, width: 1400, height: 2000);
    hd.start();
    hd.eventForTest('on');
    for (final size in [resized, folded, original]) {
      hd.sizeAsked();
      await t.pump(const Duration(seconds: 1));
      screen.value = size;
      await t.pump(const Duration(seconds: 1));
      expect(starts.last, size);
      hd.eventForTest('on');
    }
    expect(starts, [original, resized, folded, original]);
    await t.pump(const Duration(seconds: 11));
    expect(starts, hasLength(4));
  });

  // the owner, 2026-12-27: no message at each fold, but one for a real loss.
  group('what is said', () {
    Finder says(String text) => find.textContaining(text);
    Future<void> fold(WidgetTester t, DuoHdShown to) async {
      hd.sizeAsked();
      screen.value = to;
      await t.pump(const Duration(milliseconds: 600));
      expect(hd.state, DuoHdState.starting);
      hd.eventForTest('starting');
      await t.pump();
    }

    Future<void> begin(WidgetTester t) async {
      await t.pumpWidget(MaterialApp(
          home: Scaffold(body: DuoHdCard(hd: hd, sayStarting: true))));
      hd.start();
      await t.pump();
      expect(says('HiFi is starting'), findsOneWidget);
      hd.eventForTest('on');
      await t.pump();
      expect(says('HiFi is on'), findsOneWidget);
      await t.pump(const Duration(seconds: 4));
    }

    testWidgets('nothing while the phone is folded', (t) async {
      await begin(t);
      for (final size in [resized, original]) {
        await fold(t, size);
        expect(says('HiFi'), findsNothing);
        hd.eventForTest('on');
        await t.pump();
        expect(says('HiFi'), findsNothing);
      }
      // Nor on the way back into the app.
      hd.appChanged(AppLifecycleState.paused);
      await t.pump();
      expect(says('HiFi'), findsNothing);
      hd.appChanged(AppLifecycleState.resumed);
      await t.pump(const Duration(seconds: 1));
      expect(hd.state, DuoHdState.starting);
      expect(says('HiFi'), findsNothing);
      hd.eventForTest('on');
      await t.pump();
      expect(says('HiFi'), findsNothing);
      await t.pump(const Duration(seconds: 11));
    });

    testWidgets('that it takes long', (t) async {
      await begin(t);
      await fold(t, resized);
      await t.pump(const Duration(seconds: 5));
      expect(says('HiFi is starting'), findsOneWidget);
      hd.eventForTest('on');
      await t.pump();
      expect(says('HiFi is on'), findsOneWidget);
      await t.pump(const Duration(seconds: 11));
    });

    testWidgets('a loss, but not the one that a fold makes', (t) async {
      await begin(t);
      hd.sizeAsked();
      hd.eventForTest('failed', 'the connection was lost');
      await t.pump();
      expect(hd.state, DuoHdState.starting);
      expect(says('HiFi'), findsNothing);
      // The computer really is gone.
      hd.eventForTest('failed', 'the connection was lost');
      await t.pump();
      expect(hd.state, DuoHdState.off);
      expect(says('HiFi did not work'), findsOneWidget);

      hd.start();
      hd.eventForTest('on');
      await t.pump(const Duration(seconds: 11));
      hd.eventForTest('failed', 'the connection was lost');
      await t.pump();
      expect(says('the connection was lost'), findsOneWidget);
      await t.pump(const Duration(seconds: 11));
    });
  });

  testWidgets('sizes on the way to the one asked for start nothing', (t) async {
    const half = (display: 0, width: 836, height: 1188);
    const whole = (display: 0, width: 1672, height: 2376);
    hd.start();
    hd.eventForTest('on');
    hd.sizeAsked(() => screen.value == whole);
    for (final size in [resized, half]) {
      screen.value = size;
      await t.pump(const Duration(seconds: 1));
    }
    expect(starts, [original]);
    screen.value = whole;
    await t.pump(const Duration(milliseconds: 600));
    expect(starts, [original, whole]);
    hd.eventForTest('on');

    // It never comes: then what there is.
    hd.sizeAsked(() => false);
    screen.value = resized;
    await t.pump(const Duration(seconds: 3));
    expect(starts, [original, whole, resized]);
    await t.pump(const Duration(seconds: 11));
  });

  testWidgets('a fold while it starts counts once it is on', (t) async {
    hd.start();
    hd.sizeAsked();
    screen.value = resized;
    await t.pump(const Duration(seconds: 20)); // a PIN
    expect(starts, [original]);
    hd.eventForTest('on');
    await t.pump(const Duration(seconds: 1));
    expect(starts, [original, resized]);
    hd.eventForTest('on');
    await t.pump(const Duration(seconds: 11));
    expect(starts, hasLength(2));
  });

  for (final stop in [true, false]) {
    testWidgets(stop ? 'stop cancels a pending resize' : 'resize restarts once',
        (t) async {
      hd.start();
      hd.eventForTest('on');
      await t.pump(const Duration(seconds: 11));
      screen.value = resized;
      await t.pump(const Duration(milliseconds: 499));
      expect(starts, [original]);
      if (stop) hd.stop();
      await t.pump(const Duration(seconds: 4));
      expect(starts, [original, if (!stop) resized]);
      await t.pump(const Duration(seconds: 4));
      if (stop) expect(hd.state, DuoHdState.off);
    });
  }
}
