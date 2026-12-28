// DuoDesk: the choices in the settings as little pictures, like Display Size
// (the owner: "Side Rail vs Full Screen and other toggles").

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

enum DuoPicture {
  sideRail,
  fullScreen,
  dockByButton,
  swipeDock,
  pillOff,
  pillUnfolded,
  pillAlways,
  laptopOff,
  laptopOn,
  barShown,
  barHidden,
  toolbarOff,
  toolbarOn,
  bannerShown,
  bannerHidden,
  dockShown,
  dockHidden,
  fitsPhone,
  asIs,
  keyboardOpens,
  keyboardManual,
  trackpad,
  direct,
  oneApp,
  desktop,
  oneFinger,
  twoFingers,
  scrollOff,
  scrollOn,
}

class DuoPictureChoice extends StatelessWidget {
  final List<(DuoPicture, String)> choices;
  final int selected;
  final ValueChanged<int> onChanged;
  const DuoPictureChoice(
      {super.key,
      required this.choices,
      required this.selected,
      required this.onChanged});

  @override
  Widget build(BuildContext context) => Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final (i, (picture, label)) in choices.indexed)
            Expanded(
              child: Semantics(
                button: true,
                selected: i == selected,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    HapticFeedback.selectionClick();
                    onChanged(i);
                  },
                  child: Column(children: [
                    Container(
                      padding: const EdgeInsets.all(3),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(13),
                        border: Border.all(
                            color: i == selected
                                ? Colors.white
                                : Colors.transparent,
                            width: 2.5),
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: CustomPaint(
                            size: const Size(80, 58),
                            painter: _Picture(picture)),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            color:
                                i == selected ? Colors.white : Colors.white60,
                            fontSize: 14,
                            fontWeight: i == selected
                                ? FontWeight.w600
                                : FontWeight.w400)),
                  ]),
                ),
              ),
            ),
        ],
      );
}

/// The phone's screen, 80 x 58.
class _Picture extends CustomPainter {
  final DuoPicture what;
  const _Picture(this.what);

  static const _lights = [
    Color(0xFFFF5F57),
    Color(0xFFFEBC2E),
    Color(0xFF28C840)
  ];
  static const _accent = Color(0xFF0A84FF);
  static const _dark = Color(0xFF1C1C1E);

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    void box(double x, double y, double w, double h, Color c, [double r = 2]) =>
        canvas.drawRRect(
            RRect.fromLTRBR(x, y, x + w, y + h, Radius.circular(r)),
            Paint()..color = c);
    void dot(double x, double y, double r, Color c) =>
        canvas.drawCircle(Offset(x, y), r, Paint()..color = c);

    void desktop(Rect r) => canvas.drawRect(
        r,
        Paint()
          ..shader = const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0xFF5B86C9), Color(0xFF2B3F73)]).createShader(r));

    // A window: white, gray toolbar, a few lines of text.
    void window(Rect r, {bool lights = true, double corner = 0}) {
      canvas.save();
      canvas.clipRRect(RRect.fromRectAndRadius(r, Radius.circular(corner)));
      canvas.drawRect(r, Paint()..color = Colors.white);
      canvas.drawRect(Rect.fromLTWH(r.left, r.top, r.width, 9),
          Paint()..color = const Color(0xFFD9DBE0));
      if (lights) {
        for (final (i, c) in _lights.indexed) {
          dot(r.left + 5 + i * 4.5, r.top + 4.5, 1.5, c);
        }
      }
      for (var i = 0; i < 3; i++) {
        box(
            r.left + 6,
            r.top + 15 + i * 6.0,
            (r.width - 12) * (i == 2 ? .6 : 1),
            2.4,
            const Color(0xFFC5C9D1),
            1.2);
      }
      canvas.restore();
    }

    void full({double top = 0}) => window(Rect.fromLTWH(0, top, w, h - top));
    void rail({bool menu = false}) {
      canvas.drawRect(
          Rect.fromLTWH(w - 15, 0, 15, h), Paint()..color = Colors.black);
      for (var i = 0; i < 3; i++) {
        box(w - 12, 10 + i * 13.0, 9, 9,
            menu && i == 0 ? _accent : const Color(0xFF55565C), 4.5);
      }
    }

    void dock(double y, {Color ground = const Color(0xB3303644)}) {
      box(17, y, 46, 10, ground, 4);
      for (final (i, c) in const [
        Color(0xFF34C759),
        Color(0xFFFF9F0A),
        Color(0xFFBF5AF2),
        Color(0xFF64D2FF)
      ].indexed) {
        box(20.5 + i * 10.2, y + 1.7, 6.6, 6.6, c, 1.8);
      }
    }

    void keys(double y) {
      canvas.drawRect(Rect.fromLTWH(0, y, w, h - y),
          Paint()..color = const Color(0xFF3A3A3F));
      for (var row = 0; row < 3; row++) {
        final n = row == 2 ? 3 : 8;
        final wide = (w - 6 - (n - 1) * 2) / n;
        for (var i = 0; i < n; i++) {
          box(3 + i * (wide + 2), y + 3 + row * 7.0, wide, 5,
              const Color(0xFF8E8E93), 1.4);
        }
      }
    }

    void pointer(double x, double y) {
      final p = Path()
        ..moveTo(x, y)
        ..lineTo(x, y + 13)
        ..lineTo(x + 3.2, y + 10)
        ..lineTo(x + 5.6, y + 15)
        ..lineTo(x + 7.6, y + 14)
        ..lineTo(x + 5.4, y + 9.2)
        ..lineTo(x + 9.4, y + 9)
        ..close();
      canvas.drawPath(p, Paint()..color = Colors.black);
      canvas.drawPath(
          p,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1
            ..color = Colors.white);
    }

    void pill() {
      box(3, 14, 9, 32, _dark.withOpacity(.85), 4.5);
      for (var i = 0; i < 4; i++) {
        dot(7.5, 19.5 + i * 7, 2, Colors.white);
      }
    }

    void bar() {
      canvas.drawRect(
          Rect.fromLTWH(0, 0, w, 7), Paint()..color = const Color(0xFFEDEFF3));
      dot(5, 3.5, 1.6, _dark);
      for (var i = 0; i < 4; i++) {
        box(10 + i * 8.0, 2.4, 5.5, 2.2, const Color(0xFF6E6E73), 1.1);
      }
    }

    switch (what) {
      case DuoPicture.sideRail:
        window(Rect.fromLTWH(0, 0, w - 15, h));
        rail();
      case DuoPicture.fullScreen:
        full();
        for (var i = 0; i < 2; i++) {
          box(w - 11, 14 + i * 12.0, 8, 8, _dark.withOpacity(.55), 4);
        }
      case DuoPicture.dockByButton:
        full();
        // The Dock button: a screen with a dock.
        box(w - 17, h - 17, 13, 13, _accent, 6.5);
        box(w - 13.5, h - 9.5, 6, 2.2, Colors.white, 1);
      case DuoPicture.swipeDock:
        full();
        dock(h - 13);
      case DuoPicture.pillOff:
        full();
      case DuoPicture.pillUnfolded:
        // The open phone with its fold.
        full();
        canvas.drawRect(Rect.fromLTWH(w / 2 - .5, 0, 1, h),
            Paint()..color = const Color(0x40000000));
        pill();
      case DuoPicture.pillAlways:
        full();
        pill();
      case DuoPicture.laptopOff:
        full();
      case DuoPicture.laptopOn:
        window(Rect.fromLTWH(0, 0, w, 30));
        canvas.drawRect(
            Rect.fromLTWH(0, 30, w, h - 30), Paint()..color = _dark);
        for (var row = 0; row < 2; row++) {
          for (var i = 0; i < 9; i++) {
            box(3 + i * 8.4, 33 + row * 5.0, 6.6, 3.6, const Color(0xFF6E6E73),
                1);
          }
        }
        box(24, 44, 32, 11, const Color(0xFF55565C), 2.5);
      case DuoPicture.barShown:
        full(top: 7);
        bar();
      case DuoPicture.barHidden:
        full();
      case DuoPicture.toolbarOff:
      case DuoPicture.toolbarOn:
        full();
        // The Mac's small ones; ours is the same bar, grown.
        if (what == DuoPicture.toolbarOn) {
          box(0, 0, w, 17, _dark, 0);
          for (var i = 0; i < 4; i++) {
            box(6 + i * 16.0, 4, 9, 9, Colors.white70, 2.5);
          }
        } else {
          for (var i = 0; i < 6; i++) {
            box(24 + i * 6.0, 3, 3.4, 3.4, _dark.withOpacity(.55), 1);
          }
        }
      case DuoPicture.bannerShown:
      case DuoPicture.bannerHidden:
        full();
        if (what == DuoPicture.bannerShown) {
          box(w - 38, 4, 34, 13, const Color(0xE6303036), 4);
          box(w - 35, 7, 7, 7, const Color(0xFF34C759), 2);
          box(w - 25, 7.5, 17, 2.2, Colors.white, 1.1);
          box(w - 25, 11.5, 12, 2.2, Colors.white54, 1.1);
        }
      case DuoPicture.dockShown:
      case DuoPicture.dockHidden:
        desktop(Offset.zero & size);
        window(Rect.fromLTWH(8, 6, 50, what == DuoPicture.dockShown ? 34 : 42),
            corner: 3);
        if (what == DuoPicture.dockShown) {
          dock(h - 12, ground: Colors.white38);
        }
      case DuoPicture.fitsPhone:
        desktop(Offset.zero & size);
        window(Rect.fromLTWH(6, 6, 54, 42), corner: 3);
      case DuoPicture.asIs:
        canvas.drawRect(Offset.zero & size, Paint()..color = Colors.black);
        desktop(Rect.fromLTWH(0, 13, w, 32));
        window(Rect.fromLTWH(5, 16, 34, 24), corner: 2);
      case DuoPicture.keyboardOpens:
        full();
        box(6, 14, 1.6, 9, _accent, .8);
        keys(33);
      case DuoPicture.keyboardManual:
        full();
        box(6, 14, 1.6, 9, _accent, .8);
        box(w - 23, h - 16, 19, 12, _dark, 3);
        for (var row = 0; row < 2; row++) {
          for (var i = 0; i < 4; i++) {
            box(w - 20.5 + i * 3.7, h - 13.4 + row * 3.6, 2.4, 2.2,
                Colors.white, .5);
          }
        }
      case DuoPicture.trackpad:
        full();
        pointer(33, 22);
        dot(62, 43, 8, const Color(0x330A84FF));
        dot(62, 43, 4.5, const Color(0x990A84FF));
      case DuoPicture.direct:
        full();
        dot(38, 32, 10, const Color(0x330A84FF));
        dot(38, 32, 5.5, const Color(0xCC0A84FF));
      case DuoPicture.scrollOff:
      case DuoPicture.scrollOn:
        full();
        pointer(30, 24);
        if (what == DuoPicture.scrollOn) {
          box(w - 17, 22, 13, 13, _accent, 6.5);
          final arrows = Paint()
            ..color = Colors.white
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.4;
          canvas.drawPath(
              Path()
                ..moveTo(w - 13, 27)
                ..lineTo(w - 10.5, 24.8)
                ..lineTo(w - 8, 27)
                ..moveTo(w - 13, 30)
                ..lineTo(w - 10.5, 32.2)
                ..lineTo(w - 8, 30),
              arrows);
        }
      case DuoPicture.oneApp:
        // A regular iPhone, upright.
        canvas.drawRect(Offset.zero & size, Paint()..color = _dark);
        window(Rect.fromLTWH(26, 3, 28, h - 6), corner: 3);
      case DuoPicture.desktop:
        desktop(Offset.zero & size);
        window(Rect.fromLTWH(5, 11, 36, 26), corner: 2);
        window(Rect.fromLTWH(32, 22, 40, 28), corner: 2);
        bar();
      case DuoPicture.oneFinger:
      case DuoPicture.twoFingers:
        // The phone's part of the desktop, and the fingers that move it.
        desktop(Offset.zero & size);
        window(Rect.fromLTWH(5, 6, 44, 32), corner: 2);
        window(Rect.fromLTWH(38, 24, 36, 28), corner: 2);
        final x =
            what == DuoPicture.oneFinger ? const [40.0] : const [33.0, 47.0];
        for (final x in x) {
          dot(x, 30, 8, const Color(0x330A84FF));
          dot(x, 30, 5, const Color(0xE60A84FF));
        }
    }
  }

  @override
  bool shouldRepaint(_Picture old) => old.what != what;
}
