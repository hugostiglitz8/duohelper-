import 'package:flutter_hbb/duo/duo_keyboard.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('slow on the scroll preview is fine, quick keeps up', () {
    expect(duoScrollGain(20, 13), 2.5);
    expect(duoScrollGain(2000, 13), 13);
    expect(duoScrollGain(300, 13), inExclusiveRange(2.5, 7));
    expect(duoScrollGain(20, 2), 2); // hardly anything to scroll
  });
}
