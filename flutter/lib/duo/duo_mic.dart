// DuoDesk: the phone's microphone for every app on the Mac, not only for typing:
// dictation apps, calls. The button in the side rail and the one in the
// remote turn it on and off.
//
// iOS records (DuoMic in AppDelegate.swift), and the sound goes to DuoDisplay
// over the link that is there anyway. DuoDisplay hands it to "DuoDesk
// Microphone", an input the Mac's apps can use (Microphone.swift).

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/duo/duo_pad.dart';

/// As iOS marks a microphone in use.
const Color kDuoMicOn = Color(0xFFFF9500);

class DuoMic extends ChangeNotifier {
  static final DuoMic instance = DuoMic._();
  DuoMic._() {
    _ios.setMethodCallHandler(_heard);
  }

  static const _ios = MethodChannel('duo/mic');

  /// This long without the computer, and it goes off.
  static const _patience = Duration(seconds: 15);

  bool get on => _on;
  bool _on = false, _starting = false;
  Object? _link; // the connection it belongs to
  bool Function() _can = () => false;
  void Function(Map<String, dynamic>) _send = (_) {};
  Timer? _alone;

  Future<void> toggle(Object link,
      {required bool Function() can,
      required void Function(Map<String, dynamic>) send}) async {
    HapticFeedback.selectionClick();
    if (_on) return _off();
    if (_starting) return;
    if (!can()) {
      return showToast("DuoDesk Microphone isn't installed on this computer");
    }
    _starting = true;
    _link = link;
    _can = can;
    _send = send;
    String? answer;
    try {
      answer = await _ios.invokeMethod<String>('start');
    } catch (e) {
      debugPrint('Duo mic: $e');
    }
    _starting = false;
    if (answer != 'on') {
      _link = null;
      return showToast(answer == 'denied'
          ? 'Allow the microphone for DuoDesk in the $duoDeviceWord\'s Settings'
          : "The microphone can't be used right now");
    }
    // Disconnected while iOS was asking.
    if (_link != link) {
      _ios.invokeMethod('stop');
      return;
    }
    _on = true;
    _send({'cmd': 'mic', 'on': true});
    notifyListeners();
  }

  void _off() {
    if (!_on) return;
    if (_can()) _send({'cmd': 'mic', 'on': false});
    _ios.invokeMethod('stop');
    _ended();
  }

  void _ended() {
    _on = false;
    _link = null;
    _alone?.cancel();
    _alone = null;
    notifyListeners();
  }

  /// [link] said hello, perhaps after a hiccup: the computer has forgotten us.
  void connected(Object link) {
    if (_on && _link == link && _can()) _send({'cmd': 'mic', 'on': true});
  }

  /// [link] is closed for good.
  void leave(Object link) {
    if (_link != link) return;
    _on ? _off() : _link = null;
  }

  Future<void> _heard(MethodCall call) async {
    if (!_on) return;
    switch (call.method) {
      case 'pcm':
        if (_can()) {
          _alone?.cancel();
          _alone = null;
          _send({'cmd': 'mic', 'pcm': base64Encode(call.arguments as Uint8List)});
        } else {
          _alone ??= Timer(_patience, _off);
        }
      case 'stopped':
        if (_can()) _send({'cmd': 'mic', 'on': false});
        _ended();
        if (call.arguments != 'background') showToast('Microphone off');
    }
  }
}
