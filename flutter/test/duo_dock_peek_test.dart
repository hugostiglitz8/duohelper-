import 'package:flutter/widgets.dart';
import 'package:flutter_hbb/duo/duo_dock_peek.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  DuoDockRow row(double view, int n) {
    final cell = DuoDockRow.cellFor(51, view, n, 0);
    return DuoDockRow()
      ..view = view
      ..widths = List.filled(n, cell)
      ..icon = List.filled(n, true);
  }

  test('everything fits: as it was', () {
    expect(DuoDockRow.cellFor(51, 400, 7, 0), 51);
    expect(row(400, 7).end, 0);
  });

  test('more than fits: at rest an app always peeks out', () {
    for (var view = 250.0; view < 700; view += 7) {
      for (final n in [15, 16, 23]) {
        final r = row(view, n);
        expect(r.widths.first, inInclusiveRange(44, 59));
        expect((r.peeks(0), r.peeks(r.end)), (true, true));
        for (var at = 0.0; at < r.end; at += 5) {
          final x = r.rest(at);
          expect(r.peeks(x), true, reason: '$view $n $at');
          expect((x - at).abs(), lessThan(32));
        }
      }
    }
  });

  testWidgets('a slow and a quick swipe both stop there', (t) async {
    final r = row(300, 15);
    final c = ScrollController();
    await t.pumpWidget(Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
            child: SizedBox(
                width: 300,
                height: 60,
                child: SingleChildScrollView(
                    controller: c,
                    scrollDirection: Axis.horizontal,
                    physics: DuoDockPhysics(r),
                    padding:
                        const EdgeInsets.symmetric(horizontal: DuoDockRow.pad),
                    child: Row(children: [
                      for (final w in r.widths) SizedBox(width: w, height: 60)
                    ]))))));
    expect(c.position.maxScrollExtent, closeTo(r.end, 0.01));
    final at = find.byType(SingleChildScrollView);
    for (final d in [-60.0, -47.0, 33.0]) {
      await t.timedDrag(at, Offset(d, 0), const Duration(seconds: 1));
      await t.pumpAndSettle();
      expect(r.peeks(c.offset), true);
    }
    for (final (d, v) in [(-90.0, 700.0), (60.0, 500.0), (-90.0, 6000.0)]) {
      await t.fling(at, Offset(d, 0), v);
      await t.pumpAndSettle();
      expect(r.peeks(c.offset), true);
    }
    expect(c.offset, closeTo(r.end, 0.5));
  });
}
