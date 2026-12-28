// DuoDesk: iOS's status icon on the right edge (clock, battery, signal).
//
// - Side rail: always shown, above our buttons. Full screen: never.
// - It grows for Now Playing, location and so on. DuoStatusProbe
//   (AppDelegate.swift) tells us how far down it reaches and the buttons move
//   out of its way.

import 'dart:math';
import 'dart:ui' show Offset, Rect, Size;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show PointerEvent;
import 'package:flutter/services.dart';
import 'package:flutter_hbb/duo/duo_island.dart';
import 'package:flutter_hbb/duo/duo_keypad.dart';
import 'package:flutter_hbb/duo/duo_laptop.dart';
import 'package:flutter_hbb/duo/duo_monitor.dart';
import 'package:flutter_hbb/duo/duo_pad.dart';
import 'package:flutter_hbb/duo/duo_rail.dart';
import 'package:flutter_hbb/duo/duo_window.dart' show duoTellTurn;

/// Show or hide the status icon for the current view. [otherwise] is for
/// when our rail is off: what RustDesk itself would do.
void duoApplyStatusIcon({required bool otherwise}) {
  // Side rail: not while the keyboard is up, the buttons need the room (the owner).
  // Then [otherwise] is true.
  // A regular iPhone: not over a session, duo_island.dart draws a clock there.
  // With iOS's own the first swipe down beside the notch went to Notification
  // Center or Control Center, though we ask for it (the owner's 12 Pro Max, build
  // 120). On the Duo, where it is hidden, asking works.
  final show = duoRailEnabled && duoOnRegularPhone
      ? duoIsUpright && DuoMonitor.instance.active
      : duoRailEnabled
          ? !duoFullScreen && !otherwise && duoKeypad.value == null
          : otherwise;
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.manual,
      overlays: show ? SystemUiOverlay.values : []);
}

/// iOS takes a tap along the top edge as "scroll to the top". Flutter then makes
/// up a second tap, exactly in the top left corner, for its lists. In a session
/// that corner is the Mac's: over a full window a tap anywhere on its toolbar
/// also was one on its traffic lights, and brought up the big toolbar (the owner,
/// build 120). [duoStatusTaps] stops them on iOS, this is for any that still come.
bool duoStatusTap(PointerEvent e) => e.position == Offset.zero;

/// Whether iOS may do that. Not while there is a session.
void duoStatusTaps(bool on) => const MethodChannel('duo/edge')
    .invokeMethod('scrollsToTop', on)
    .catchError((_) {});

/// How far down the status area reaches, in points. 0 = not known.
final duoStatusBottom = ValueNotifier<double>(0);

/// Where the room for our buttons ends: above the camera when the closed phone
/// lies on its side. 0 = the bottom of the screen.
final duoStatusEnd = ValueNotifier<double>(0);

/// What iOS says lies over the screen: the camera, the Dynamic Island.
List<Rect> _covers = const [];

/// Folded, iOS names the camera and the corner around it (399,29 37x37 and
/// 382,0 84x82 in the simulator): only the camera itself is in the way.
List<Rect> duoOnlyCameras(List<Rect> covers) => [
      for (final c in covers)
        if (!covers.any((o) => o != c && c.expandToInclude(o) == c)) c
    ];

/// The same on a [screen] of this size. Unfolded there is none: that camera is
/// behind the display and only counts while it is in use (Apple's guidelines). If iOS says nothing, the camera of the
/// closed phone held upright, whose place we know (the owner's Figma drawing).
List<Rect> duoCameras(Size screen) {
  if (duoOnPad || duoRegularPhone(screen)) return const []; // duo_island.dart
  if (_covers.isNotEmpty) return duoOnlyCameras(_covers);
  if (!duoRailEnabled ||
      duoIsOpenSize(screen) ||
      screen.width > screen.height) {
    return const [];
  }
  return [Rect.fromCircle(center: Offset(screen.width - 48, 48), radius: 18.5)];
}

/// For tests.
@visibleForTesting
set duoCamerasForTest(List<Rect> v) => _covers = v;

/// How the phone is held, in quarter turns clockwise from upright. Null: iOS
/// hasn't said.
int? duoTurn;

/// The raw numbers, for Copy Values in the Gestures sheet.
String duoStatusInfo = 'not reported';

const _channel = MethodChannel('duo/status');
bool _listening = false;

void duoWatchStatus() {
  if (_listening) return;
  _listening = true;
  _channel.setMethodCallHandler((c) async {
    if (c.method == 'changed') _update(c.arguments);
  });
  _channel.invokeMethod('get').then(_update, onError: (_) {});
}

void _update(dynamic m) {
  if (m is! Map || m.isEmpty) return;
  duoStatusInfo = '${m['info']}';
  final turn = m['turn'] as int?;
  if (turn != null && turn != duoTurn) {
    duoTurn = turn;
    duoTellTurn();
  }
  final f = (m['fold'] as List?)?.cast<num>();
  duoFoldChanged(f == null || f.length != 4
      ? null
      : Rect.fromLTWH(
          f[0].toDouble(), f[1].toDouble(), f[2].toDouble(), f[3].toDouble()));
  final c = (m['covers'] as List? ?? const []).cast<num>();
  _covers = [
    for (var i = 0; i + 3 < c.length; i += 4)
      if (c[i + 2] > 0 && c[i + 3] > 0)
        Rect.fromLTWH(c[i].toDouble(), c[i + 1].toDouble(), c[i + 2].toDouble(),
            c[i + 3].toDouble())
  ];
  if (duoOnRegularPhone) {
    // Its column on the right is only what iOS keeps free on the side.
    duoStatusEnd.value = duoStatusBottom.value = 0;
    return;
  }
  duoStatusEnd.value = (m['end'] as num? ?? 0).toDouble();
  duoStatusBottom.value =
      max((m['bar'] as num).toDouble(), (m['covered'] as num).toDouble());
}

/// Top and bottom of the buttons' column, [height] tall. With the camera at the
/// bottom they use everything between the status icon and the camera.
(double, double) duoRailSpan(
    double usual, double statusBottom, double end, double height) {
  final top = duoBelowStatus(usual, statusBottom, height);
  if (end <= 0 || end > height - 50 || end < 200) return (top, height);
  return (min(top, statusBottom + 6), end);
}

/// Where the buttons start: at [usual], or lower if the status area reaches
/// further than that. With Now Playing and location it is about 245 on the
/// cover screen. A value near the bottom of the screen can't be right.
double duoBelowStatus(double usual, double statusBottom, double height) =>
    statusBottom > height * 0.8 ? usual : max(usual, statusBottom + 6);
