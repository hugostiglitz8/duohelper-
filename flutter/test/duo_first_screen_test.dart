// The first screen on the Duo: its clock covers RustDesk's own arrow beside
// "Remote ID", so ours stands left of it.

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/duo/duo_remote.dart';
import 'package:flutter_hbb/generated_bridge.dart' hide Display;
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_test/flutter_test.dart';

class _NoRust implements RustdeskImpl {
  @override
  dynamic noSuchMethod(Invocation i) => '${i.memberName}'.contains('translate')
      ? '${i.namedArguments[#name]}'
      : '';
}

void main() {
  setUpAll(() {
    platformFFI.setBindingForTesting(_NoRust());
  });

  Future<Finder> row(WidgetTester t, Size size, double right) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(
            size: size, viewPadding: EdgeInsets.only(right: right)),
        child: Material(
          // As in connection_page.dart: the row ends 12 points from the edge.
          child: Padding(
            padding: const EdgeInsets.only(left: 12, right: 12),
            child: Row(children: [
              const Expanded(child: SizedBox(height: 60)),
              DuoRemoteConnectButton(id: () => ''),
              const SizedBox(width: 60, height: 60),
            ]),
          ),
        ),
      ),
    ));
    expect(t.takeException(), isNull);
    return find.byIcon(Icons.arrow_forward);
  }

  testWidgets('folded Duo: an arrow left of the clock', (t) async {
    final arrow = await row(t, const Size(466, 678), 84);
    expect(arrow, findsOneWidget);
    // The clock's glass begins at 391 (simulator).
    expect(t.getRect(arrow).right, lessThanOrEqualTo(391));
    // The rest is for the ID, see there.
    expect(t.getSize(find.byType(DuoRemoteConnectButton)).width,
        lessThanOrEqualTo(76));
  });

  testWidgets('no second arrow where nothing covers the first', (t) async {
    expect(await row(t, const Size(466, 678), 0), findsNothing);
    // A regular iPhone on its side: iOS keeps the island's end free, no clock.
    expect(await row(t, const Size(844, 390), 47), findsNothing);
    // Folded on its side, the camera at the bottom right.
    expect(await row(t, const Size(678, 466), 84), findsNothing);
    // Unfolded on its side: RustDesk's page ends well before the clock.
    expect(await row(t, const Size(951, 669), 84), findsNothing);
  });
}
