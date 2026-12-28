import 'package:flutter_hbb/duo/duo_apps.dart';
import 'package:flutter_hbb/duo/duo_dock.dart';
import 'package:flutter_hbb/duo/duo_library.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test("the dock keeps the Mac's order, other open apps come after it", () {
    final dock = DuoPhoneDock.instance;
    DuoAppsLink.instance.apps = const [
      DuoApp('claude', 'Claude'),
      DuoApp('extra', 'Extra'),
      DuoApp('finder', 'Finder'),
    ];
    dock.pinned = const [
      DuoLibraryApp('finder', 'Finder'),
      DuoLibraryApp('safari', 'Safari'),
      DuoLibraryApp('claude', 'Claude'),
    ];
    expect([for (final i in dock.items) i.id],
        ['finder', 'safari', 'claude', 'extra']);
    expect([for (final i in dock.items) i.open != null],
        [true, false, true, true]);
  });
}
