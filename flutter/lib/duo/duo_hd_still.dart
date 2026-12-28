// DuoDesk: RustDesk's picture stands still while the screen shows HiFi's texture,
// but the big toolbar, the app cards, the way from app to app, the preview beside
// the keyboard and others draw parts of it (ImageModel.image) and go by its size.
// So copies of HiFi's picture take its place meanwhile: often while one of our
// controls shows it live, else just enough for one that is about to.

import 'dart:async';
import 'dart:ffi';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_hbb/duo/duo_keypad.dart';
import 'package:flutter_hbb/duo/duo_screen_fit.dart';
import 'package:flutter_hbb/duo/duo_swap.dart';
import 'package:flutter_hbb/duo/duo_toolbar.dart';
import 'package:flutter_hbb/utils/image.dart' as img;

/// Whether one of our controls shows the picture as it changes.
bool duoShowsPicture() =>
    DuoToolbar.instance.active ||
    DuoSwap.instance.active ||
    duoResizing.value ||
    duoKeypad.value != null ||
    WidgetsBinding.instance.platformDispatcher.views
        .any((v) => v.viewInsets.bottom > 0);

/// HiFi's picture now, in the size of the computer's screen: DuoHdTexture.swift.
/// Null if there is none, or while another one is on its way: they all come
/// in the same piece of memory.
Future<ui.Image?> duoHdStill(int width, int height) async {
  if (_busy) return null;
  _busy = true;
  try {
    return await _still(width, height);
  } finally {
    _busy = false;
  }
}

bool _busy = false;

Future<ui.Image?> _still(int width, int height) async {
  final at = await const MethodChannel('duo/hd')
      .invokeMethod<int>('still', [width, height]);
  if (at == null || at == 0) return null;
  final Uint8List pixels =
      Pointer<Uint8>.fromAddress(at).asTypedList(width * height * 4);
  return img.decodeImageFromPixels(
      pixels, width, height, ui.PixelFormat.bgra8888);
}

class DuoHdStills {
  final Future<ui.Image?> Function() take;

  /// Whoever gets it disposes it.
  final Future<void> Function(ui.Image) give;
  final bool Function() live;
  DuoHdStills(
      {required this.take, required this.give, this.live = duoShowsPicture});

  static const often = Duration(milliseconds: 80);
  static const seldom = Duration(milliseconds: 250);

  int _run = 0;

  void start() => _go(++_run);
  void stop() => _run++;

  Future<void> _go(int run) async {
    while (run == _run) {
      try {
        final image = await take();
        // RustDesk may have its own again.
        if (image != null) run == _run ? await give(image) : image.dispose();
      } catch (e) {
        debugPrint('Duo HiFi still: $e');
      }
      if (run != _run) return;
      await Future.delayed(live() ? often : seldom);
    }
  }
}
