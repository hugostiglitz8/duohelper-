import 'package:flutter_hbb/duo/duo_sound.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late bool muted, hifi, ours;
  late List<bool> told;
  late DuoSoundKeeper sound;

  DuoSoundKeeper keeper() => DuoSoundKeeper(
      muted: () => muted,
      toggleMute: () async => told.add(muted = !muted),
      isOurs: () async => ours,
      setOurs: (o) async => ours = o,
      hifiOn: () => hifi);

  setUp(() {
    muted = hifi = ours = false;
    told = [];
    sound = keeper();
  });

  const settled = Duration(milliseconds: 700);
  const quiet = Duration(milliseconds: 500);

  testWidgets('off and on once the screens have settled', (t) async {
    sound.screensChanged();
    await t.pump(const Duration(milliseconds: 400));
    sound.screensChanged();
    await t.pump(const Duration(milliseconds: 400));
    expect(told, isEmpty);
    await t.pump(const Duration(milliseconds: 300));
    expect(told, [true]);
    await t.pump(quiet);
    expect(told, [true, false]);
    await t.pump(const Duration(seconds: 30));
    expect(told.length, 2);
  });

  testWidgets('a screen that was kept: the sound goes on', (t) async {
    sound.sizing(null);
    sound.screensChanged();
    await t.pump(const Duration(seconds: 1));
    sound.sizing(true);
    sound.screensChanged();
    await t.pump(const Duration(seconds: 1));
    sound.screensChanged();
    await t.pump(const Duration(seconds: 5));
    expect(told, isEmpty);
    // Later ones count again.
    sound.screensChanged();
    await t.pump(settled);
    await t.pump(quiet);
    expect(told, [true, false]);
  });

  testWidgets('a new screen after all, or no answer', (t) async {
    sound.sizing(null);
    sound.screensChanged();
    await t.pump(settled);
    expect(told, isEmpty);
    sound.sizing(false);
    await t.pump(settled);
    await t.pump(quiet);
    expect(told, [true, false]);
    sound.sizing(null);
    await t.pump(const Duration(seconds: 7));
    await t.pump(quiet);
    expect(told, [true, false, true, false]);
  });

  testWidgets('back from another app just as the size changes', (t) async {
    sound.cameBack();
    sound.sizing(null);
    await t.pump(const Duration(milliseconds: 300));
    sound.sizing(true);
    await t.pump(settled);
    await t.pump(quiet);
    expect(told, [true, false]);
    sound.stop();
  });

  testWidgets('a screen that comes late begins it again', (t) async {
    sound.screensChanged();
    await t.pump(settled);
    sound.screensChanged();
    await t.pump(quiet);
    await t.pump(settled);
    await t.pump(quiet);
    expect(told, [true, false, true, false]);
    expect(ours, false);
  });

  testWidgets('anew after another app, but not a Mute by hand', (t) async {
    sound.cameBack();
    await t.pump(settled);
    await t.pump(quiet);
    expect(told, [true, false]);
    muted = true;
    sound.cameBack();
    await t.pump(settled);
    await t.pump(quiet);
    expect(told.length, 2);
  });

  testWidgets('muted by hand stays muted', (t) async {
    muted = true;
    sound.screensChanged();
    await t.pump(settled);
    await t.pump(quiet);
    expect(told, isEmpty);
    expect(muted, true);
  });

  testWidgets('waits for the end of HiFi', (t) async {
    hifi = true;
    sound.screensChanged();
    await t.pump(settled);
    sound.hifiChanged();
    await t.pump(settled);
    expect(told, isEmpty);
    hifi = false;
    sound.hifiChanged();
    await t.pump(settled);
    await t.pump(quiet);
    expect(told, [true, false]);
    // Nothing new since.
    sound.hifiChanged();
    await t.pump(settled);
    expect(told.length, 2);
  });

  testWidgets('never leaves the computer muted', (t) async {
    sound.screensChanged();
    await t.pump(settled);
    expect(muted, true);
    sound.stop();
    await t.pump(settled);
    expect(told, [true, false]);
    expect((muted, ours), (false, false));
  });

  testWidgets('the next session takes back a Mute of ours', (t) async {
    sound.screensChanged();
    await t.pump(settled);
    expect((muted, ours), (true, true));
    // The app is gone; its last word never got there.
    sound = keeper()..start();
    await t.pump();
    expect((muted, ours), (false, false));
    expect(told, [true, false]);
    await t.pump(settled);
    await t.pump(quiet);
    expect(told, [true, false, true, false]);
  });

  testWidgets('a Mute by hand is not taken back', (t) async {
    muted = true;
    sound.start();
    await t.pump(settled);
    await t.pump(quiet);
    expect(told, isEmpty);
  });

  testWidgets('nothing begins once it has stopped', (t) async {
    sound.screensChanged();
    sound.stop();
    sound.screensChanged();
    await t.pump(settled);
    expect(told, isEmpty);
  });

  testWidgets('a hand on Mute in between wins', (t) async {
    sound.screensChanged();
    await t.pump(settled);
    muted = false;
    await t.pump(quiet);
    expect(told, [true]);
    expect(muted, false);
  });
}
