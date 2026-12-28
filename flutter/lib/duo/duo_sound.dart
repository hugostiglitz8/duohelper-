// DuoDesk: keeps RustDesk's own sound from a Mac alive.
//
// RustDesk on a Mac records the sound together with one of its screens. DuoDisplay
// swaps the Mac's screen for one that fits, about a second after we connect, and
// again for every new size. The recording then goes silent, and RustDesk doesn't
// notice. Sound off and on again makes it record anew (the owner, 2026-12-26: Mute
// and back "works"), so that is what we do, once the screens have settled.
//
// RustDesk's Mute is the only way to tell the computer, and it is remembered for
// the next session. The app can go away in between, so it is written down first
// that this Mute is ours, and the next session takes it back.
//
// The same after another app was in front on the phone: what the computer sent
// meanwhile still waits here, and would make all sound late. Sound that begins
// anew has nothing waiting.
//
// DuoDisplay can also keep its screen and only change the size ([sizing]). Then
// the recording goes on, and this would be the only thing that stops it.
//
// HiFi has a sound of its own, for the whole Mac. The switch would silence that
// too, so it waits until HiFi is off.

import 'dart:async';

class DuoSoundKeeper {
  final bool Function() muted;
  final Future<void> Function() toggleMute;

  /// Whether a Mute that is found is ours. Kept for the computer, like Mute.
  final Future<bool> Function() isOurs;
  final Future<void> Function(bool ours) setOurs;
  final bool Function() hifiOn;

  /// Screens come and go for a moment when a size changes. There is no sound
  /// until then, so not long; a screen that comes later begins this again.
  static const settle = Duration(milliseconds: 600);

  /// The computer looks every 0.1 seconds whether anybody listens.
  static const quiet = Duration(milliseconds: 400);

  DuoSoundKeeper(
      {required this.muted,
      required this.toggleMute,
      required this.isOurs,
      required this.setOurs,
      required this.hifiOn});

  Timer? _soon, _back;
  bool _stale = false, _busy = false, _stopped = false;

  /// The session begins.
  Future<void> start() async {
    // The screen may have been swapped before we looked.
    screensChanged();
    if (await isOurs() && !_busy && !_stopped) await _unmute();
  }

  /// The computer has told us its screens.
  void screensChanged() {
    if (_asked || (_calm?.isActive ?? false)) return;
    _begin();
  }

  void _begin() {
    _stale = true;
    _wait();
  }

  /// Another app was in front. Also while a size is changing.
  void cameBack() {
    _calm?.cancel();
    _begin();
  }

  // A size was asked for, and the helper says whether the screen stays.
  bool _asked = false;
  Timer? _patience, _calm;

  /// How long the computer may take to tell us about a size that is there.
  static const calm = Duration(seconds: 2);

  /// Null: a size is asked for. Then whether the screen was [kept]; without an
  /// answer it is taken for a new one.
  void sizing(bool? kept) {
    _patience?.cancel();
    _calm?.cancel();
    _asked = kept == null;
    if (_stopped) return;
    if (kept == null) {
      _patience = Timer(const Duration(seconds: 6), () => sizing(false));
    } else if (kept) {
      _calm = Timer(calm, () {});
    } else {
      _begin();
    }
  }

  void hifiChanged() {
    if (_stale && !hifiOn()) _wait();
  }

  void _wait() {
    _soon?.cancel();
    if (!_stopped) _soon = Timer(settle, _anew);
  }

  Future<void> _anew() async {
    if (hifiOn()) return; // hifiChanged comes back to it
    if (_busy) return _wait();
    _stale = false;
    // Muted by hand: unmuting does the same.
    if (muted()) return;
    _busy = true;
    await setOurs(true);
    // By hand meanwhile, so it isn't ours, or the session ends.
    if (muted() || _stopped) {
      await setOurs(false);
      _busy = false;
      return;
    }
    await toggleMute();
    if (_stopped) return _unmute();
    _back = Timer(quiet, _unmute);
  }

  Future<void> _unmute() async {
    _back?.cancel();
    _back = null;
    // Somebody may have been quicker.
    if (muted()) await toggleMute();
    await setOurs(false);
    _busy = false;
  }

  void stop() {
    _stopped = true;
    _patience?.cancel();
    _calm?.cancel();
    _soon?.cancel();
    if (_back != null) _unmute();
  }
}
