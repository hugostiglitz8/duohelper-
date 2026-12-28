// DuoDesk on a computer: a way to our helper (DuoDisplay on a Mac, DuoHelper on
// Windows and Linux) on the computer that a session shows. A second RustDesk
// connection of the "TCP tunneling" kind, signed in with the session's token: so
// no password prompt, and nothing open on the network. The iPhone has its own,
// in duo_apps.dart, which stays open.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:uuid/uuid.dart';

const _helperPort = 47653;

class DuoTunnel {
  final FFI _ffi;
  UuidValue? _session;
  int? _port;
  StreamSubscription? _events;

  DuoTunnel(this._ffi);

  /// The local port it starts at. That takes a moment to come up.
  Future<int?> open() async {
    final token = bind.sessionGetConnToken(sessionId: _ffi.sessionId);
    if (token == null) return null;
    // Several sessions can be open here, so each has a port of its own.
    final free = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = free.port;
    await free.close();
    final id = const Uuid().v4obj();
    final err = bind.sessionAddSync(
      sessionId: id,
      id: _ffi.id,
      isFileTransfer: false,
      isViewCamera: false,
      isPortForward: true,
      isRdp: false,
      isTerminal: false,
      switchUuid: '',
      forceRelay: false,
      password: '',
      isSharedPassword: false,
      connToken: token,
      loginMethod: '',
    );
    if (err.isNotEmpty) throw err;
    _session = id;
    _port = port;
    // RustDesk keeps a computer's ports and opens them all with the session:
    // take out ours that a crash left behind. Tunnels that run keep theirs.
    for (final p in _saved()) {
      await bind.sessionRemovePortForward(sessionId: id, localPort: p);
    }
    await bind.sessionAddPortForward(
        sessionId: id,
        localPort: port,
        remoteHost: '127.0.0.1',
        remotePort: _helperPort);
    if (_session != id) return null;
    // Its messages (no permission, no helper) are not for the user.
    _events = bind.sessionStart(sessionId: id, id: _ffi.id).listen((_) {});
    return port;
  }

  List<int> _saved() {
    try {
      final peer = jsonDecode(bind.mainGetPeerSync(id: _ffi.id));
      return [
        for (final f in peer['port_forwards'] as List? ?? const [])
          if (f[1] == '127.0.0.1' && f[2] == _helperPort) f[0] as int
      ];
    } catch (e) {
      debugPrint('Duo tunnel: saved ports: $e');
      return const [];
    }
  }

  void close() {
    final id = _session, port = _port;
    _session = null;
    _port = null;
    _events?.cancel();
    _events = null;
    if (id == null) return;
    () async {
      if (port != null) {
        await bind.sessionRemovePortForward(sessionId: id, localPort: port);
      }
      await bind.sessionClose(sessionId: id);
    }();
  }
}
