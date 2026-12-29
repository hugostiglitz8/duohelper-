import 'package:fake_async/fake_async.dart';
import 'package:flutter_hbb/duo/duo_refusal.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const box =
      '{"name":"msgbox","type":"error","title":"Connection Error","text":"Reset by the peer"}';

  test('hangs up only if the helper stays silent', () {
    fakeAsync((time) {
      final r = DuoRefusal();
      var ups = 0;
      r.event('{"name":"peer_info","text":"msgbox"}', () => ups++);
      expect(r.why, null);
      r.event(box, () => ups++);
      time.elapse(const Duration(seconds: 4));
      expect(ups, 0);
      time.elapse(const Duration(seconds: 2));
      expect(ups, 1);
      expect(r.why, 'Connection Error: Reset by the peer');
    });
  });

  test('an answer makes it not matter', () {
    fakeAsync((time) {
      final r = DuoRefusal();
      var ups = 0;
      r.event(box, () => ups++);
      r.heard();
      time.elapse(const Duration(minutes: 1));
      expect(ups, 0);
      expect(r.why, null);
    });
  });

  test('the end of a try keeps the reason', () {
    fakeAsync((time) {
      final r = DuoRefusal();
      var ups = 0;
      r.event('{"name":"msgbox","type":"input-password","title":"","text":""}',
          () => ups++);
      r.over();
      time.elapse(const Duration(minutes: 1));
      expect(ups, 0);
      expect(r.why, 'input-password');
    });
  });
}
