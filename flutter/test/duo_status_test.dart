import 'package:flutter_hbb/duo/duo_status.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('buttons stay put until the status area reaches them', () {
    expect(duoBelowStatus(169, 0, 678), 169); // not known
    expect(duoBelowStatus(169, 157, 678), 169); // the usual icon
    expect(duoBelowStatus(169, 210, 678), 216); // Now Playing
    expect(duoBelowStatus(169, 245, 466), 251); // the same, phone on its side
    expect(duoBelowStatus(169, 600, 678), 169); // nonsense
  });
}
