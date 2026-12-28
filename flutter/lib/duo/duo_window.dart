// DuoDesk: the front window and the Dock on the other computer.
//
// What the window button (duo_lights.dart) does. Full screen: the window in
// front fills the desktop, like dragging it to the top of the screen on a Mac.
// It is not macOS's green-button full screen. Again puts it back. The helper
// does it (feature "fill"); Windows and Linux without one get their own
// shortcut, Win+Up. Minimize: into the dock (duo_minimized.dart).
// The dock button, held: all windows go and the desktop shows, with our dock;
// hold again and they come back.
//
// Dock or taskbar (session panel): hide or show it, with the helper's feature
// "dock".

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/duo/duo_actions.dart';
import 'package:flutter_hbb/duo/duo_apps.dart';
import 'package:flutter_hbb/duo/duo_desktop.dart';
import 'package:flutter_hbb/duo/duo_dock.dart';
import 'package:flutter_hbb/duo/duo_gestures.dart' show duoNoZoom;
import 'package:flutter_hbb/duo/duo_library.dart';
import 'package:flutter_hbb/duo/duo_lights.dart' show DuoMove;
import 'package:flutter_hbb/duo/duo_status.dart' show duoTurn;
import 'package:flutter_hbb/duo/duo_minimized.dart';
import 'package:flutter_hbb/duo/duo_rail.dart';
import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_hbb/models/platform_model.dart';

/// Whether the Dock hides itself. Null until the helper has told us.
final duoDockHidden = ValueNotifier<bool?>(null);

void duoFillWindow(FFI ffi) {
  HapticFeedback.lightImpact();
  final lib = DuoLibrary.instance;
  if (lib.features.contains('fill')) {
    lib.send?.call({'cmd': 'fill'});
  } else if (duoIsMac(ffi)) {
    showToast('Resizing windows needs the newest DuoDisplay on that Mac, '
        'with its Accessibility permission');
  } else {
    duoSend(ffi, 'VK_UP', cmd: true);
  }
}

/// [only]: from the desktop itself it doesn't bring the windows back.
void duoShowDesktop(FFI ffi, {bool only = false}) {
  HapticFeedback.mediumImpact();
  final lib = DuoLibrary.instance;
  if (lib.features.contains('desktop')) {
    lib.send?.call({'cmd': 'desktop', if (only) 'show': true});
  } else if (duoIsMac(ffi)) {
    duoSend(ffi, 'VK_F11');
  } else {
    duoSend(ffi, 'VK_D', cmd: true);
  }
}

void duoMinimizeWindow(FFI ffi) {
  HapticFeedback.lightImpact();
  if (DuoMinimized.instance.available) {
    DuoMinimized.instance.minimizeFront(ffi);
  } else if (duoIsMac(ffi)) {
    duoSend(ffi, 'VK_M', cmd: true);
  } else {
    duoSend(ffi, 'VK_DOWN', cmd: true);
  }
}

void duoCloseWindow(FFI ffi) {
  HapticFeedback.lightImpact();
  final lib = DuoLibrary.instance;
  if (lib.features.contains('move')) {
    lib.send?.call({'cmd': 'close'});
  } else if (duoIsMac(ffi)) {
    duoSend(ffi, 'VK_W', cmd: true);
  } else {
    duoSend(ffi, 'VK_F4', alt: true);
  }
}

/// Unfolded, the Mac works more like a Mac: several windows, each with its own
/// size (the owner, 2026-12-24; Unfolded.swift). Not from the UI preview.
void duoTellPosture() {
  final lib = DuoLibrary.instance;
  if (!lib.features.contains('unfolded') || DuoAppsLink.instance.isPreview) {
    return;
  }
  duoTellTurn();
  final snap = !duoPhoneOpen && DuoMove.instance.snapped.value;
  lib.send?.call({
    'cmd': 'posture',
    'open': duoPhoneOpen || snap || DuoDesktop.on,
    if (snap) 'snap': true,
  });
}

/// Which way the phone was turned: the snapped windows stay where they were in
/// the hand (the owner, 2026-12-25). On its way before the new size is.
void duoTellTurn() {
  final lib = DuoLibrary.instance, turn = duoTurn;
  if (turn == null ||
      !lib.features.contains('turn') ||
      DuoAppsLink.instance.isPreview) {
    return;
  }
  lib.send?.call({'cmd': 'turn', 'to': turn});
}

const kDuoOptionBanners = 'duo-banners'; // 'show' = leave notifications alone

/// The Mac's notifications, top right: off the screen unless chosen otherwise.
bool get duoCanHideBanners => DuoLibrary.instance.features.contains('banners');
bool get duoBannersHidden =>
    bind.mainGetLocalOption(key: kDuoOptionBanners) != 'show';

Future<void> setDuoBannersHidden(bool hide) async {
  DuoLibrary.instance.send?.call({'cmd': 'banners', 'hidden': hide});
  await bind.mainSetLocalOption(
      key: kDuoOptionBanners, value: hide ? '' : 'show');
}

/// The helper said what it can do. Not from the UI preview: that talks to the
/// Mac it runs on.
void duoBannersConnected() {
  if (!duoCanHideBanners || DuoAppsLink.instance.isPreview) return;
  DuoLibrary.instance.send
      ?.call({'cmd': 'banners', 'hidden': duoBannersHidden});
}

bool get duoDockAvailable => DuoLibrary.instance.features.contains('dock');

const kDuoOptionMacDock = 'duo-mac-dock'; // 'show' = leave the Mac's Dock alone

/// The helper hides the Dock only while a phone is there, and puts it back.
bool get _dockWhile => DuoLibrary.instance.features.contains('dock-while');

/// The helper said what it can do. the owner: the Dock was in the way on a Mac that
/// hadn't been set up by hand, like the menu bar would be.
void duoDockConnected() {
  if (!duoDockAvailable) return;
  // Not from the UI preview: that talks to the Mac it runs on.
  final hide = _dockWhile &&
      !DuoAppsLink.instance.isPreview &&
      bind.mainGetLocalOption(key: kDuoOptionMacDock) != 'show';
  duoDock(hide: hide ? true : null);
}

/// Chosen in the settings.
Future<void> setDuoDockHidden(bool hide) async {
  duoDock(hide: hide);
  await bind.mainSetLocalOption(
      key: kDuoOptionMacDock, value: hide ? '' : 'show');
}

/// Ask for the current state, or set it.
void duoDock({bool? hide}) {
  if (hide != null) duoDockHidden.value = hide;
  DuoLibrary.instance.send?.call({
    'cmd': 'dock',
    if (hide != null) 'hidden': hide,
    if (hide != null && _dockWhile) 'while': true,
    // Pushed against the bottom edge the pointer brings up ours (the owner).
    if (hide != null && _dockWhile) 'push': !DuoPhoneDock.instance.on,
  });
}

/// Answers from the helper. True if it was one of ours.
bool duoWindowMessage(Map<String, dynamic> m) {
  switch (m['type']) {
    case 'fill':
      if (m['ok'] != true) showToast("That window can't be resized");
      return true;
    case 'desktop':
      m['shown'] == true
          ? DuoPhoneDock.instance.onDesktop()
          : DuoPhoneDock.instance.leftDesktop();
      return true;
    case 'banners':
      return true;
    case 'zoom':
      if (m['ok'] != true) duoNoZoom?.call(m['in'] == true);
      return true;
    case 'dock':
      duoDockHidden.value = m['hidden'] as bool;
      return true;
  }
  return false;
}
