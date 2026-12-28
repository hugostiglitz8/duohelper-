// The computer's screen gets as high as Safari's Privacy Report, but not for a
// usual window (the owner, build 120: it went back and forth between two Safari
// windows). And nothing of the Mac's own screen shows when the phone connects
// again. The Rust side is a stand-in that answers nothing.

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/duo/duo_apps.dart';
import 'package:flutter_hbb/duo/duo_frame.dart';
import 'package:flutter_hbb/duo/duo_library.dart';
import 'package:flutter_hbb/duo/duo_screen_fit.dart';
import 'package:flutter_hbb/duo/duo_stretch.dart';
import 'package:flutter_hbb/duo/duo_windows.dart';
import 'package:flutter_hbb/generated_bridge.dart' hide Display;
import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_test/flutter_test.dart';

/// The sizes the phone asked for.
final _asked = <Size>[];

class _NoRust implements RustdeskImpl {
  @override
  dynamic noSuchMethod(Invocation i) {
    final name = '${i.memberName}';
    if (name.contains('sessionChangeResolution')) {
      _asked.add(Size((i.namedArguments[#width] as int).toDouble(),
          (i.namedArguments[#height] as int).toDouble()));
      return Future<void>.value();
    }
    if (name.contains('HdAvailable')) return false;
    // Muted: no sound to look after.
    if (name.contains('ToggleOptionSync')) return true;
    if (name.contains('translate')) return '${i.namedArguments[#name]}';
    if (name.contains('"is')) return false;
    if (name.contains('sessionGetViewStyle')) return Future<String?>.value();
    if (name.contains('SetLocalOption')) return Future<void>.value();
    return name.contains('Sync') || name.contains('et') ? '' : null;
  }
}

void main() {
  test('the keyboard closes after unfolding: not the folded scale', () {
    final o = DuoOldScale()..fitted(.3329);
    expect(o.isBack(.3329), false);
    o.fitted(.4); // unfolded, with the keyboard up
    expect(o.isBack(.3329), true);
    o.fitted(.4);
    // A pinch, and back to where it fits.
    expect([.45, .6, .4].map(o.isBack), everyElement(false));
    // Folded again: now that one is right, and the open one's is old.
    o.fitted(.3329);
    expect(o.isBack(.5), false);
    expect(o.isBack(.3329), false);
    expect(o.isBack(.4), true);
  });

  setUpAll(() async {
    platformFFI.setBindingForTesting(_NoRust());
    isTest = true;
    await initGlobalFFI();
  });

  test('a window that can fill the screen has to stay too high', () {
    final h = DuoTooHigh();
    const z = Size(700, 1100);
    expect(h.look(1, z, fits: false, open: false), true);
    expect(h.look(1, z, fits: false, open: true), true);
    expect(h.look(2, z, fits: true, open: true), false);
    for (var i = 1; i < DuoTooHigh.looks; i++) {
      expect(h.look(2, z, fits: true, open: false), null);
    }
    expect(h.look(2, z, fits: true, open: false), true);
    // It changes size: DuoDisplay is at it.
    expect(h.look(2, const Size(700, 1050), fits: true, open: false), null);
  });

  group('the whole of it', () {
    final pi = gFFIpi;
    late DuoScreenFit fit;
    var w = 0, h = 0;

    void screen(int width, int height) {
      w = width;
      h = height;
      pi().displays
        ..clear()
        ..add(Display()
          ..width = w
          ..height = h);
      gFFI.ffiModel.notifyListeners();
    }

    /// DuoDisplay does what the phone asks for.
    Future<void> settle(WidgetTester t, int seconds) async {
      for (var i = 0; i < seconds * 4; i++) {
        await t.pump(const Duration(milliseconds: 250));
        if (_asked.isEmpty) continue;
        final z = _asked.last;
        if (z != Size(w * 1.0, h * 1.0))
          screen(z.width.round(), z.height.round());
      }
    }

    void window(int n, double width, double height, List<String> can,
        {double top = 0}) {
      DuoWindows.instance.handle({
        'type': 'front-windows',
        'app': 's',
        'front': n,
        'free': true,
        'windows': []
      });
      DuoFrame.instance.handle({
        'type': 'front-frame',
        'n': n,
        'at': [0, top / h, width / w, height / h],
        'size': [width.round(), height.round()],
        'clear': [],
        'can': can,
      });
    }

    Future<void> begin(WidgetTester t, Size phone) async {
      duoAutoFitForTest = true;
      t.view
        ..devicePixelRatio = 1
        ..physicalSize = phone;
      pi().platform = kPeerPlatformMacOS;
      pi().currentDisplay = 0;
      DuoAppsLink.instance
        ..apps = const [DuoApp('s', 'Safari')]
        ..front = 's';
      fit = DuoScreenFit(gFFI)..start();
      pi().isSet.value = true;
      _asked.clear();
      screen(1920, 1080);
      await settle(t, 9);
      expect(_asked.length, 1);
      expect(DuoStretch.instance.base, null);
    }

    Future<void> end(WidgetTester t) async {
      fit.stop();
      duoAutoFitForTest = false;
      DuoAppsLink.instance
        ..apps = []
        ..front = '';
      DuoWindows.instance.reset();
      DuoLibrary.instance.features = {};
      pi().isSet.value = false;
      pi().displays.clear();
      pi().platform = '';
      t.view.reset();
      await t.pump(const Duration(seconds: 9));
    }

    const own = ['close'], usual = ['close', 'min', 'full', 'resize'];

    testWidgets('folded: Privacy Report, then two Safari windows', (t) async {
      await begin(t, const Size(466, 678));
      final wide = w * 1.0, high = h * 1.0;
      window(1, wide - 80, high + 150, own);
      await settle(t, 3);
      expect(_asked.length, 2);
      final stretched = h * 1.0;
      expect(stretched, greaterThan(high + 150));
      // Closed: a usual window is in front, still as high as that screen.
      window(2, wide, stretched, usual);
      await settle(t, 3);
      expect((_asked.length, h), (3, high));
      window(3, wide, stretched, usual); // the other one, in turn
      await settle(t, 3);
      window(2, wide, stretched, usual);
      await settle(t, 3);
      window(2, wide, high - 10, usual); // DuoDisplay has fitted it
      await settle(t, 9);
      expect(_asked.length, 3); // no going back and forth
      // One that can't be that small stays too high: then it is worth it.
      window(4, wide, high + 90, usual);
      await settle(t, 3);
      expect(_asked.length, 3);
      await settle(t, 4);
      expect(_asked.length, 4);
      expect(h, greaterThan(high + 90));
      await end(t);
    });

    testWidgets('connected again: covered until our screen is back', (t) async {
      final first = gFFI.ffiModel.waitForFirstImage;
      await begin(t, const Size(466, 678));
      final ours = Size(w * 1.0, h * 1.0);
      first.value = false;
      expect(duoResizing.value, false);
      // A minute away: the Mac has its own screen.
      screen(1920, 1080);
      first.value = true;
      expect(duoResizing.value, true);
      await t.pump(const Duration(milliseconds: 150));
      expect((_asked.length, _asked.last), (2, ours));
      first.value = false; // the picture is the Mac's own screen
      await t.pump(const Duration(milliseconds: 500));
      expect(duoResizing.value, true);
      await settle(t, 3);
      expect(duoResizing.value, false);
      // A short break: the screen is still ours, nothing to wait for.
      first.value = true;
      await settle(t, 1);
      expect((duoResizing.value, _asked.length), (false, 2));
      await end(t);
    });

    testWidgets('turned by accident: the computer never hears of it',
        (t) async {
      const up = Size(466, 678);
      Future<void> wait(int ms) => t.pump(Duration(milliseconds: ms));
      for (final phone in [up, const Size(669, 951)]) {
        await begin(t, phone);
        // Back within the moment, a few times over.
        for (var i = 0; i < 3; i++) {
          t.view.physicalSize = phone.flipped;
          await wait(1300);
          expect((duoResizing.value, _asked.length), (false, 1));
          t.view.physicalSize = phone;
          await wait(300);
        }
        await settle(t, 4);
        expect((duoResizing.value, _asked.length), (false, 1));

        // It stays turned. What happens meanwhile doesn't make it earlier.
        t.view.physicalSize = phone.flipped;
        await wait(700);
        gFFI.ffiModel.notifyListeners();
        fit.refit();
        t.view.viewInsets = const FakeViewPadding(bottom: 200);
        await wait(700);
        expect((duoResizing.value, _asked.length), (false, 1));
        await wait(200);
        expect((duoResizing.value, _asked.length), (true, 2));
        expect(_asked.last.width, greaterThan(_asked.last.height));
        // Turned back while the computer is at it: no waiting twice.
        screen(_asked.last.width.round(), _asked.last.height.round());
        expect(duoResizing.value, true);
        t.view.physicalSize = phone;
        await wait(500);
        expect(_asked.length, 3);
        await settle(t, 9);
        expect(duoResizing.value, false);
        await end(t);
      }
    });

    testWidgets('the phone has waited itself: not twice', (t) async {
      const phone = Size(466, 678);
      await begin(t, phone);
      await t.binding.defaultBinaryMessenger.handlePlatformMessage(
          'duo/turn',
          const StandardMethodCodec()
              .encodeMethodCall(const MethodCall('turning')),
          (_) {});
      t.view.physicalSize = phone.flipped;
      await t.pump(const Duration(milliseconds: 10));
      expect(duoResizing.value, true);
      await t.pump(const Duration(milliseconds: 450));
      expect(_asked.length, 2);
      await settle(t, 2);
      expect(duoResizing.value, false);
      // Only that turn.
      t.view.physicalSize = phone;
      await t.pump(const Duration(milliseconds: 500));
      expect((duoResizing.value, _asked.length), (false, 2));
      await end(t);
    });

    testWidgets('folding is as quick as before, also just after a turn',
        (t) async {
      const closed = Size(466, 678), open = Size(951, 669);
      await begin(t, closed);
      t.view.physicalSize = open;
      await t.pump(const Duration(milliseconds: 10));
      expect(duoResizing.value, true);
      await t.pump(const Duration(milliseconds: 450));
      expect(_asked.length, 2);
      await settle(t, 9);
      t.view.physicalSize = open.flipped;
      await t.pump(const Duration(milliseconds: 500));
      expect(_asked.length, 2);
      t.view.physicalSize = closed;
      await t.pump(const Duration(milliseconds: 450));
      expect((duoResizing.value, _asked.length), (true, 3));
      await settle(t, 9);
      expect(_asked.length, 3);
      await end(t);
    });

    testWidgets('two windows side by side: unfolded again, covered until both',
        (t) async {
      const open = Size(951, 669), closed = Size(466, 678);
      final f = DuoFrame.instance;
      Future<int> unfold({required int pairAfter}) async {
        window(1, 300, 600, const []);
        f.pair = true;
        t.view.physicalSize = closed;
        await settle(t, 3);
        expect(duoResizing.value, false); // folded nothing waits
        window(1, 300, 600, const []); // the second one isn't there yet
        t.view.physicalSize = open;
        await settle(t, 1);
        expect(duoResizing.value, true);
        var n = 0;
        while (duoResizing.value && n < 80) {
          if (n++ == pairAfter) f.pair = true;
          await t.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 50)));
          await t.pump(const Duration(milliseconds: 50));
        }
        return n;
      }

      await begin(t, open);
      expect(await unfold(pairAfter: 24), inInclusiveRange(24, 36));
      // It never comes: not for long.
      expect(await unfold(pairAfter: 1000), lessThan(75));
      await end(t);
    });

    testWidgets('unfolded: a usual window is never too high', (t) async {
      await begin(t, const Size(951, 669));
      for (final n in [1, 2, 1, 2]) {
        window(n, 600, h + 6, usual, top: 28); // pulled down with a finger
        await settle(t, 6);
        expect(_asked.length, 1);
      }
      window(3, 600, h + 150, own);
      await settle(t, 3);
      expect(_asked.length, 2);
      await end(t);
    });
  });
}

PeerInfo gFFIpi() => gFFI.ffiModel.pi;
