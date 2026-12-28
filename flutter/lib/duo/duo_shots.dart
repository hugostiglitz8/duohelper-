// DuoDesk: small pictures of the computer's open apps, for the app switcher's
// cards (duo_cards.dart). DuoDisplay takes them when asked (feature "shots").

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_hbb/duo/duo_library.dart';

class DuoShot {
  final Uint8List jpg;
  final double width, height;
  const DuoShot(this.jpg, this.width, this.height);
}

class DuoShots extends ChangeNotifier {
  static final DuoShots instance = DuoShots._();
  DuoShots._();

  /// By app id. Kept while the session lasts, so the cards have something to
  /// show at once.
  final Map<String, DuoShot> all = {};

  void refresh() {
    final lib = DuoLibrary.instance;
    if (lib.features.contains('shots')) lib.send?.call({'cmd': 'shots'});
  }

  /// The desktop without its windows, as [all]'s 'desktop'.
  void refreshDesktop() {
    final lib = DuoLibrary.instance;
    if (lib.features.contains('desktop-shot')) {
      lib.send?.call({'cmd': 'desktop-shot'});
    }
  }

  void clear() => all.clear();

  bool handle(Map<String, dynamic> m) {
    if (m['type'] != 'shot') return false;
    all[m['id'] as String] = DuoShot(base64Decode(m['jpg'] as String),
        (m['w'] as num).toDouble(), (m['h'] as num).toDouble());
    notifyListeners();
    return true;
  }
}
