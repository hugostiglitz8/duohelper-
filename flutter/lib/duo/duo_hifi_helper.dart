// HiFi without a PIN and an address: our helper on the computer hands the PIN to
// the Sunshine there, and knows where that is. (DuoDisplay on a Mac, Sunshine.swift.)
// Everything goes through RustDesk's tunnel, so whoever can't sign in to the
// computer with RustDesk can't pair this way either.
//
//   us -> helper  {"cmd":"hifi"}
//                 {"cmd":"hifi-pin","pin":"1234","name":"DuoDesk-1a2b3c4d"}
//   helper -> us  {"type":"hifi","ok":true,"at":["192.168.0.20:47989"]}
//                 {"type":"hifi-pin","ok":true}
//   and if it can't: "ok":false, "why":"off" (Sunshine isn't running), ...
//
// Only for a helper that lists the feature "hifi". Without one duo_hd.dart shows
// the PIN, or asks for the address, as before.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/duo/duo_apps.dart';
import 'package:flutter_hbb/duo/duo_tunnel.dart';
import 'package:flutter_hbb/models/model.dart';

/// The helper's answer; null if there is none, or it can't do this.
typedef DuoHifiAsk = Future<Map<String, dynamic>?> Function(
    Map<String, dynamic> command);

/// The helper waits up to 20 s for our request to reach Sunshine, and Sunshine
/// 10 s for the rest of the pairing.
const duoHifiAnswerWithin = Duration(seconds: 45);

DuoHifiAsk duoHifiAsk(FFI ffi) => (command) async {
      try {
        if (isIOS) return await DuoAppsLink.instance.askHifi(command);
        final tunnel = DuoTunnel(ffi);
        try {
          final port = await tunnel.open();
          return port == null ? null : await duoHifiAskAt(port, command);
        } finally {
          tunnel.close();
        }
      } catch (e) {
        debugPrint('Duo HiFi: no answer from the helper: $e');
        return null;
      }
    };

/// One question, on a connection of its own.
Future<Map<String, dynamic>?> duoHifiAskAt(
    int port, Map<String, dynamic> command) async {
  Socket? s;
  for (var i = 0; s == null; i++) {
    try {
      s = await Socket.connect('127.0.0.1', port,
          timeout: const Duration(seconds: 2));
    } catch (_) {
      if (i >= 14) rethrow;
      await Future.delayed(const Duration(milliseconds: 200));
    }
  }
  final socket = s;
  // Writes can fail long after the call; the read side reports the end.
  socket.done.catchError((_) {});
  try {
    // "remote": nothing on the computer is arranged for us.
    socket.write('{"duo":1,"remote":true}\n');
    var asked = false;
    final lines = socket
        .cast<List<int>>()
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .timeout(duoHifiAnswerWithin);
    await for (final line in lines) {
      final m = jsonDecode(line) as Map<String, dynamic>;
      if (m['type'] == 'hello' && !asked) {
        if (!(m['features'] as List).contains('hifi')) return null;
        asked = true;
        socket.write('${jsonEncode(command)}\n');
      } else if (m['type'] == command['cmd']) {
        return m;
      }
    }
    return null;
  } finally {
    socket.destroy();
  }
}
