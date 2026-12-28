// DuoDesk: holds the top of the picture still for a moment, so the Mac's own
// menu bar isn't seen dropping down while DuoDisplay reads or presses its icons
// (duo_icon_bar.dart). The rest of the picture stays live.

import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_hbb/duo/duo_menus.dart';
import 'package:flutter_hbb/models/model.dart';

/// Where the whole remote picture is on the phone.
Rect? duoPictureRect(FFI ffi) {
  final image = ffi.imageModel.image;
  if (image == null) return null;
  final c = ffi.canvasModel;
  return Offset(c.x, c.y + c.getAdjustY()) &
      Size(image.width * c.scale, image.height * c.scale);
}

class DuoFreeze extends ChangeNotifier {
  static final DuoFreeze instance = DuoFreeze._();
  DuoFreeze._();

  /// Pixels: the menu bar and a window's title bar under it, at 2x.
  static const double _height = 128;

  FFI? _ffi;
  ui.Image? _image;
  Timer? _end;

  /// Ends by itself after [most], or [release]d before that.
  void hold(FFI ffi, {Duration most = const Duration(seconds: 4)}) {
    if (DuoMenus.instance.barHidden.value != true) return; // it is there anyway
    if (_image == null) {
      try {
        _image = ffi.imageModel.image?.clone();
      } catch (_) {} // no picture yet
      if (_image == null) return;
      _ffi = ffi;
      notifyListeners();
    }
    release(most);
  }

  void release([Duration after = const Duration(milliseconds: 900)]) {
    if (_image == null) return;
    _end?.cancel();
    _end = Timer(after, drop);
  }

  void drop() {
    _end?.cancel();
    final old = _image;
    if (old == null) return;
    _image = null;
    notifyListeners();
    WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
  }
}

/// Goes right over the desktop, under our own buttons.
class DuoFreezeLayer extends StatelessWidget {
  const DuoFreezeLayer({super.key});

  @override
  Widget build(BuildContext context) => IgnorePointer(
        child: AnimatedBuilder(
          animation: DuoFreeze.instance,
          builder: (_, __) {
            final f = DuoFreeze.instance;
            final image = f._image, ffi = f._ffi;
            if (image == null || ffi == null) return const SizedBox.shrink();
            return ClipRect(
                child: CustomPaint(
                    size: Size.infinite, painter: _FreezePainter(image, ffi)));
          },
        ),
      );
}

class _FreezePainter extends CustomPainter {
  final ui.Image image;
  final FFI ffi;
  _FreezePainter(this.image, this.ffi) : super(repaint: ffi.canvasModel);

  @override
  void paint(Canvas canvas, Size size) {
    final now = ffi.imageModel.image, at = duoPictureRect(ffi);
    // Turned or folded meanwhile.
    if (now == null || at == null) return;
    if (now.width != image.width || now.height != image.height) return;
    final h = DuoFreeze._height.clamp(0, image.height).toDouble();
    canvas.drawImageRect(
        image,
        Rect.fromLTWH(0, 0, image.width.toDouble(), h),
        Rect.fromLTWH(at.left, at.top, at.width, at.height * h / image.height),
        Paint()..filterQuality = FilterQuality.medium);
  }

  @override
  bool shouldRepaint(_FreezePainter old) => old.image != image;
}
