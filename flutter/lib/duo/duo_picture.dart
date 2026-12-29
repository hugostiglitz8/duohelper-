// DuoDesk: the choice of picture (the owner, 2026-12-26): Normal is RustDesk's own
// default, HD the same stream made sharper and smoother, and HiFi Sunshine's
// stream instead of RustDesk's (duo_hd.dart, where the code still says "hd").
//
// RustDesk asks for 30 pictures a second and very few bits, made for slow
// connections: about 4 Mbit/s for the open phone. While something moves, that
// shows as blocks. HD is made of settings RustDesk has, so the computers keep
// stock RustDesk. Its bits are a limit, not what is always sent, and RustDesk
// goes lower by itself when the connection gets slow.
//
// HD is where a computer starts. On mobile data a session starts with Normal,
// and so does a computer whose video chip RustDesk can't use, until HD is picked
// there: its processor would have to make the bigger picture. HiFi is only for
// the session it is picked in: elsewhere than at home there is no Sunshine.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/widgets/dialog.dart';
import 'package:flutter_hbb/common/widgets/toolbar.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/duo/duo_apps.dart';
import 'package:flutter_hbb/duo/duo_hd.dart';
import 'package:flutter_hbb/duo/duo_hifi_settings.dart';
import 'package:flutter_hbb/duo/duo_sound.dart';
import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_hbb/models/platform_model.dart';

enum DuoPictureMode {
  normal('Normal'),
  hd('HD'),
  hifi('HiFi'),

  /// RustDesk's own dialog, on a computer.
  custom('Custom');

  final String label;
  const DuoPictureMode(this.label);

  /// HiFi only in an app that has it.
  static final picks = [normal, hd, if (DuoHd.available) hifi];
}

/// What RustDesk is told. [custom]: its number for the bits, and pictures a
/// second; null with one of its own choices.
typedef DuoStream = ({String quality, ({int bits, int fps})? custom});

DuoStream? duoStreamFor(DuoPictureMode mode, {required bool chip}) =>
    switch (mode) {
      DuoPictureMode.normal => (
          quality: kRemoteImageQualityBalanced,
          custom: null
        ),
      DuoPictureMode.hd when chip => (
          quality: kRemoteImageQualityCustom,
          custom: (bits: 300, fps: 60)
        ),
      DuoPictureMode.hd => (quality: kRemoteImageQualityBest, custom: null),
      DuoPictureMode.hifi || DuoPictureMode.custom => null,
    };

/// Per computer: the mode's name, never HiFi's. Empty at first. iPhone build 115
/// wrote "300/60" or "plain"; build 116 and DuoDisplay 0.23 wrote "hifi" for what
/// is HD now, and had "low" as well.
const _kMode = 'duo-picture';

/// Per computer: what we told RustDesk last ([duoToldAs]). If RustDesk has
/// something else at the next start, it was picked in RustDesk's own menu.
const _kTold = 'duo-picture-told';

const _kMute = 'disable-audio';

/// Per computer: 'Y' while Mute is duo_sound.dart's doing.
const _kOurMute = 'duo-sound-off';

String duoToldAs(String quality, int bits, int fps) =>
    quality == kRemoteImageQualityCustom ? '$quality/$bits/$fps' : quality;

/// The mode a session starts with. [saved] is what [_kMode] says, the rest what
/// RustDesk had before. A custom choice from then that asks for less than HD
/// was made to get the most out of the old way, so it doesn't count.
DuoPictureMode duoStartMode({
  required String saved,
  required String told,
  required String quality,
  required int bits,
  required int fps,
  required bool chip,
  required bool mobileData,
}) {
  if (told.isNotEmpty && told != duoToldAs(quality, bits, fps)) {
    return DuoPictureMode.custom;
  }
  final most = chip && !mobileData ? DuoPictureMode.hd : DuoPictureMode.normal;
  return switch (saved) {
    'hd' || 'hifi' => mobileData ? DuoPictureMode.normal : DuoPictureMode.hd,
    'normal' || 'low' => DuoPictureMode.normal,
    'custom' => DuoPictureMode.custom,
    _ => switch (quality) {
        kRemoteImageQualityLow => DuoPictureMode.normal,
        kRemoteImageQualityCustom when bits > 300 || fps > 60 =>
          DuoPictureMode.custom,
        kRemoteImageQualityBalanced when saved == '300/60' =>
          DuoPictureMode.normal,
        _ => most,
      }
  };
}

/// No network but the phone's own: nothing named like Wi-Fi or a cable has an
/// address.
bool duoOnlyMobileData(Iterable<({String name, List<String> addresses})> all) =>
    all.any((i) => i.name.startsWith('pdp_ip')) &&
    !all.any((i) =>
        i.name.startsWith('en') &&
        // 192.0.0.x: iOS's own, for old addresses on a network with new ones only.
        i.addresses.any((a) =>
            !a.startsWith('169.254.') &&
            !a.startsWith('192.0.0.') &&
            !a.toLowerCase().startsWith('fe80:')));

Future<bool> duoMobileData() async {
  if (!isIOS) return false;
  // Mobile networks may have IPv6 only.
  final all = await NetworkInterface.list();
  return duoOnlyMobileData(all.map((i) =>
      (name: i.name, addresses: [for (final a in i.addresses) a.address])));
}

class DuoPictureQuality {
  static final _all = Expando<DuoPictureQuality>();

  /// Null for a session without a picture of the screen, like a camera's.
  static DuoPictureQuality? of(FFI ffi) => _all[ffi];

  static void start(FFI ffi) {
    if (ffi.connType != ConnType.defaultConn) return;
    _all[ffi] ??= DuoPictureQuality._(ffi).._start();
  }

  static void stop(FFI ffi) {
    final p = _all[ffi];
    if (p != null) {
      ffi.ffiModel.removeListener(p._changed);
      p._stopSound();
    }
    _all[ffi] = null;
  }

  final FFI _ffi;
  DuoPictureQuality._(this._ffi);

  /// What RustDesk's stream has; null until the computer has said what it can.
  final _mode = ValueNotifier<DuoPictureMode?>(null);

  DuoHd? get _hifi => DuoHd.available ? DuoHd.of(_ffi) : null;

  /// What this session shows now, or is about to.
  DuoPictureMode? get mode => (_hifi?.state ?? DuoHdState.off) == DuoHdState.off
      ? _mode.value
      : DuoPictureMode.hifi;
  late final Listenable changes = Listenable.merge([_mode, _hifi]);

  void _start() {
    _ffi.ffiModel.addListener(_changed);
    _changed();
  }

  void _changed() {
    if (!_ffi.ffiModel.pi.isSet.value) return;
    _ffi.ffiModel.removeListener(_changed);
    if (_ffi.ffiModel.pi.platform == kPeerPlatformMacOS) _keepSound();
    _begin().catchError((e) => debugPrint('Duo picture: $e'));
  }

  DuoSoundKeeper? _sound;
  StreamSubscription? _screens;
  AppLifecycleListener? _app;

  void _keepSound() {
    final id = _ffi.sessionId;
    final sound = _sound = DuoSoundKeeper(
        muted: () =>
            bind.sessionGetToggleOptionSync(sessionId: id, arg: _kMute),
        toggleMute: () =>
            bind.sessionToggleOption(sessionId: id, value: _kMute),
        isOurs: () async =>
            await bind.sessionGetPeerOption(sessionId: id, name: _kOurMute) ==
            'Y',
        setOurs: (ours) => bind.sessionPeerOption(
            sessionId: id, name: _kOurMute, value: ours ? 'Y' : ''),
        hifiOn: () => mode == DuoPictureMode.hifi);
    _screens = _ffi.ffiModel.pi.displays.listen((_) => sound.screensChanged());
    if (isIOS) _app = AppLifecycleListener(onRestart: sound.cameBack);
    DuoAppsLink.instance.onSizing = sound.sizing;
    _hifi?.addListener(sound.hifiChanged);
    sound.start().catchError((e) => debugPrint('Duo sound: $e'));
  }

  void _stopSound() {
    final sound = _sound;
    if (sound == null) return;
    _screens?.cancel();
    _app?.dispose();
    _hifi?.removeListener(sound.hifiChanged);
    if (DuoAppsLink.instance.onSizing == sound.sizing) {
      DuoAppsLink.instance.onSizing = null;
    }
    sound.stop();
  }

  Future<void> _begin() async {
    final id = _ffi.sessionId;
    final bits = await bind.sessionGetCustomImageQuality(sessionId: id);
    final fps = await bind.sessionGetOption(sessionId: id, arg: 'custom-fps');
    final start = duoStartMode(
      saved: await bind.sessionGetPeerOption(sessionId: id, name: _kMode),
      told: await bind.sessionGetPeerOption(sessionId: id, name: _kTold),
      quality: await bind.sessionGetImageQuality(sessionId: id) ?? '',
      bits: bits == null || bits.isEmpty ? 0 : bits[0],
      fps: int.tryParse(fps ?? '') ?? 0,
      chip: await _chip(),
      mobileData: await duoMobileData(),
    );
    if (_mode.value == null) await _apply(start); // or picked meanwhile
  }

  /// RustDesk makes these two only with a video chip.
  Future<bool> _chip() async {
    final can = jsonDecode(
        await bind.sessionAlternativeCodecs(sessionId: _ffi.sessionId));
    return can['h264'] == true || can['h265'] == true;
  }

  /// Somebody chose it: kept for this computer, but for HiFi.
  Future<void> pick(DuoPictureMode m) async {
    final hifi = _hifi, isOn = mode == DuoPictureMode.hifi;
    if (m == DuoPictureMode.hifi) {
      if (!isOn) hifi?.start();
      return;
    }
    isOn ? hifi?.stop() : hifi?.stayOff();
    await bind.sessionPeerOption(
        sessionId: _ffi.sessionId, name: _kMode, value: m.name);
    await _apply(m);
  }

  /// Without keeping it for this computer: a monitor has its own.
  Future<void> forNow(DuoPictureMode m) => _apply(m);

  Future<void> _apply(DuoPictureMode m) async {
    _mode.value = m;
    final id = _ffi.sessionId;
    final stream = duoStreamFor(m, chip: await _chip());
    if (stream == null) return;
    final custom = stream.custom;
    if (custom == null) {
      await bind.sessionSetImageQuality(sessionId: id, value: stream.quality);
    } else {
      await bind.sessionSetCustomImageQuality(
          sessionId: id, value: custom.bits);
      await bind.sessionSetCustomFps(sessionId: id, fps: custom.fps);
    }
    await bind.sessionPeerOption(
        sessionId: id,
        name: _kTold,
        value: duoToldAs(stream.quality, custom?.bits ?? 0, custom?.fps ?? 0));
  }

  /// "Image Quality" in a computer's session menu, in place of RustDesk's four.
  List<TRadioMenu<String>> menu(String id) => [
        for (final m in [
          ...DuoPictureMode.picks.reversed,
          DuoPictureMode.custom
        ])
          TRadioMenu<String>(
            child:
                Text(m == DuoPictureMode.custom ? translate(m.label) : m.label),
            value: m.name,
            groupValue: mode?.name ?? '',
            onChanged: (_) async {
              // The iPhone gets here by "More RustDesk Tools". Its settings gray
              // HiFi out and ask before HD (duo_picture_pick.dart).
              if (await duoMobileData().catchError((_) => false)) {
                if (m == DuoPictureMode.hifi && mode != m) {
                  showToast('HiFi needs Wi-Fi');
                  return;
                }
                if (m == DuoPictureMode.hd && mode != m) {
                  showToast('HD uses much more data than Normal. This may '
                      'affect the stability of the audio and video stream');
                }
              }
              await pick(m);
              if (m == DuoPictureMode.custom) {
                customImageQualityDialog(_ffi.sessionId, id, _ffi);
              }
            },
            actionId: switch (m) {
              DuoPictureMode.hd => kShortcutActionImageQualityBest,
              DuoPictureMode.normal => kShortcutActionImageQualityBalanced,
              _ => null,
            },
          ),
        if (DuoHd.available)
          TRadioMenu<String>(
              child: const Text('HiFi Settings...'),
              value: 'hifi-settings',
              groupValue: '',
              onChanged: (_) => duoHifiSettings(_ffi)),
      ];
}
