// DuoDesk: when the second RustDesk connection, to our helper, reports trouble.
//
// RustDesk says so with a message box, which nobody would see there. Some of
// them mean that it waits for an answer (a password, a click), so somebody has to
// hang up. But not every one ends the connection: on 2026-12-28 the phone hung up
// on a Windows PC that had let it in, 13 times out of 13. So wait and see.

import 'dart:async';
import 'dart:convert';

class DuoRefusal {
  /// Longer than a sign-in over a slow line that is still going well.
  static const patience = Duration(seconds: 5);

  /// What RustDesk said last, in its words; null once the helper has answered.
  String? why;
  Timer? _timer;

  /// An event of the connection. [hangUp] is called if the helper doesn't answer
  /// in time ([heard]).
  void event(String json, void Function() hangUp) {
    if (!json.contains('"msgbox"')) return;
    try {
      final m = jsonDecode(json) as Map<String, dynamic>;
      if (m['name'] != 'msgbox') return;
      final said = [m['title'], m['text']].where((s) => '${s ?? ''}' != '');
      why = said.isEmpty ? '${m['type']}' : said.join(': ');
    } catch (_) {
      return;
    }
    _timer ??= Timer(patience, hangUp);
  }

  /// The helper has answered, so whatever it was didn't matter.
  void heard() {
    over();
    why = null;
  }

  /// This try has ended; [why] stays for whoever asks.
  void over() {
    _timer?.cancel();
    _timer = null;
  }
}
