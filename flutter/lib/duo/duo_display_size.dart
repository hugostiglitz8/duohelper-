// DuoDesk: how big things are on the desktop (settings, Display Size), Yosei's
// three choices. The computer gets a screen of the phone's shape with more or
// fewer points on it; DuoScreenFit asks for it. Kept apart for the phone open
// and closed. For one app only, pinch: that is the app's own zoom.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/duo/duo_laptop.dart';
import 'package:flutter_hbb/duo/duo_pad.dart';
import 'package:flutter_hbb/duo/duo_rail.dart';
import 'package:flutter_hbb/duo/duo_screen_fit.dart';
import 'package:flutter_hbb/models/platform_model.dart';

enum DuoDisplaySize {
  larger('Larger Text'),
  normal('Default'),
  more('More Space');

  final String title;
  const DuoDisplaySize(this.title);
}

/// Points along the short side of the screen. Open: iOS's own size, one in
/// between, and one Mac pixel for each of the phone's. Closed: Yosei's.
const duoSizesOpen = [669.0, 836.25, 1003.5];
const duoSizesClosed = [600.0, 700.0, 800.0];

/// On an iPad: points on the computer for one of the iPad's. As it is, it has one
/// Mac pixel for each of the iPad's.
const duoSizesPad = [0.8, 1.0, 1.25];

String _key(bool open) => open ? 'duo-size-open' : 'duo-size-closed';

/// Not chosen yet: next to the side rail everything has always been about
/// as big as Larger Text.
DuoDisplaySize duoDefaultSize({required bool open, required bool full}) =>
    open || full ? DuoDisplaySize.normal : DuoDisplaySize.larger;

DuoDisplaySize get duoDisplaySize {
  final open = duoPhoneOpen;
  final s = bind.mainGetLocalOption(key: _key(open));
  return DuoDisplaySize.values.where((v) => v.name == s).firstOrNull ??
      duoDefaultSize(open: open, full: duoFullScreen);
}

Future<void> setDuoDisplaySize(DuoDisplaySize s) async {
  await bind.mainSetLocalOption(key: _key(duoPhoneOpen), value: s.name);
  duoViewChanged.value++;
  duoRefitDesktop();
}

double _side(DuoDisplaySize s) =>
    (duoPhoneOpen ? duoSizesOpen : duoSizesClosed)[s.index];

/// How many of [area]'s units (phone pixels or points) one point on the
/// computer takes. [phone] is the whole screen: laptop mode's desktop is only
/// a strip, and keeps the size it had.
double duoPointSize(Size area, Size phone, DuoDisplaySize s) {
  if (duoOnPad && duoPhoneOpen) {
    final v = WidgetsBinding.instance.platformDispatcher.views.first;
    final points = v.physicalSize.shortestSide / v.devicePixelRatio;
    return phone.shortestSide / points / duoSizesPad[s.index];
  }
  return (duoLaptop.value != null ? phone : area).shortestSide / _side(s);
}

// ---------------------------------------------------------------- session panel

class DuoDisplaySizePicker extends StatelessWidget {
  final VoidCallback onChanged;
  const DuoDisplaySizePicker({super.key, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final now = duoDisplaySize;
    return Row(children: [
      for (final s in DuoDisplaySize.values)
        Expanded(
          child: Semantics(
            button: true,
            selected: s == now,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                HapticFeedback.selectionClick();
                setDuoDisplaySize(s);
                onChanged();
              },
              child: Column(children: [
                Container(
                  padding: const EdgeInsets.all(3),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                        color: s == now ? Colors.white : Colors.transparent,
                        width: 2.5),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(7),
                    child: CustomPaint(
                        size: const Size(74, 50),
                        painter: _Thumb(const [1.35, 1.1, 0.88][s.index])),
                  ),
                ),
                const SizedBox(height: 6),
                Text(s.title,
                    maxLines: 1,
                    style: TextStyle(
                        color: s == now ? Colors.white : Colors.white60,
                        fontSize: 14,
                        fontWeight:
                            s == now ? FontWeight.w600 : FontWeight.w400)),
              ]),
            ),
          ),
        ),
    ]);
  }
}

/// A little desktop with its windows [k] times as big.
class _Thumb extends CustomPainter {
  final double k;
  const _Thumb(this.k);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
        Offset.zero & size,
        Paint()
          ..shader = const LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0xFF5B86C9), Color(0xFF2B3F73)])
              .createShader(Offset.zero & size));
    void box(
            double x, double y, double w, double h, Color c) =>
        canvas.drawRRect(
            RRect.fromLTRBR(
                x, y, x + w * k, y + h * k, const Radius.circular(2)),
            Paint()..color = c);
    box(6 + 24 * k, 5, 26, 17, Colors.white38);
    box(6 + 32 * k, 5 + 14 * k, 26, 17, Colors.white38);
    box(6, 9, 32, 22, Colors.white);
    for (final (i, c) in const [
      Color(0xFFFF5F57),
      Color(0xFFFEBC2E),
      Color(0xFF28C840)
    ].indexed) {
      canvas.drawCircle(
          Offset(6 + (3 + i * 4) * k, 9 + 3 * k), 1.4 * k, Paint()..color = c);
    }
    final w = 26 * k;
    canvas.drawRRect(
        RRect.fromLTRBR((size.width - w) / 2, size.height - 5 * k - 2,
            (size.width + w) / 2, size.height - 2, const Radius.circular(2)),
        Paint()..color = Colors.white54);
  }

  @override
  bool shouldRepaint(_Thumb old) => old.k != k;
}
