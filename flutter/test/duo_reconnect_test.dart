import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_hbb/duo/duo_reconnect.dart';
import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uuid/uuid.dart';

class _Session implements FFI {
  @override
  var closed = false;
  @override
  UuidValue sessionId = const Uuid().v4obj();
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

void main() {
  testWidgets('connects again only in front', (t) async {
    DuoReconnect.forTest = true;
    addTearDown(() => DuoReconnect.forTest = false);
    final later = DuoReconnect.instance;
    void app(List<AppLifecycleState> all) =>
        all.forEach(t.binding.handleAppLifecycleStateChanged);
    const away = [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused
    ];
    final back = [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed
    ];
    var s = _Session(), n = 0;
    bool ask() => later.waits(s, () => n++);

    app([AppLifecycleState.resumed]);
    expect(ask(), false);
    app([AppLifecycleState.inactive]); // the notifications
    expect(ask(), false);
    app([AppLifecycleState.resumed]);
    app(away);
    expect(ask(), true);
    expect(ask(), true);
    expect(n, 0);
    app(back);
    expect(n, 1); // once, and at once
    app(away);
    app(back);
    expect(n, 1);
    // Ended meanwhile, or another session by now.
    app(away);
    expect(ask(), true);
    s.closed = true;
    app(back);
    expect(n, 1);
    s = _Session();
    app(away);
    expect(ask(), true);
    s.sessionId = const Uuid().v4obj();
    app(back);
    expect(n, 1);
    // Terminals on two computers: both.
    app(away);
    expect(ask(), true);
    s = _Session();
    expect(ask(), true);
    app(back);
    expect(n, 3);
  });

  // Our line in RustDesk's file: an update could lose it without an error.
  test('RustDesk asks us first', () {
    final model = File('lib/models/model.dart').readAsStringSync();
    expect(
        model,
        matches(RegExp(r'void reconnect\([^)]*\)\s*\{\s*'
            r'if \(DuoReconnect\.instance\.waits\(')));
  });
}
