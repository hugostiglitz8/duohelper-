// DuoDesk: keyboard over the desktop, Yosei style.
//
// - The keyboard slides over the remote desktop instead of shrinking it
//   (CanvasModel.getSize ignores the keyboard when duoKeyboardOverlay is on).
// - Above the keyboard, on the right, a small live preview of the whole
//   screen shows which part is visible; drag it up/down to scroll.
// - When the keyboard opens, the desktop scrolls so the pointer (usually the
//   text field you just tapped) is visible.
// - Auto keyboard: after a click, ask the helper on the computer whether it
//   landed in a text field, and open or close the keyboard. Without a helper
//   that can tell, go by whether the pointer has turned into a text I-beam.

import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/duo/duo_actions.dart';
import 'package:flutter_hbb/duo/duo_apps.dart';
import 'package:flutter_hbb/duo/duo_editor.dart';
import 'package:flutter_hbb/duo/duo_keypad.dart';
import 'package:flutter_hbb/duo/duo_pad.dart';
import 'package:flutter_hbb/duo/duo_stretch.dart';
import 'package:flutter_hbb/duo/duo_laptop.dart';
import 'package:flutter_hbb/duo/duo_library.dart';
import 'package:flutter_hbb/duo/duo_questions.dart';
import 'package:flutter_hbb/duo/duo_toolbar.dart';
import 'package:flutter_hbb/duo/duo_preview.dart' show duoUiPreview;
import 'package:flutter/widgets.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/duo/duo_rail.dart';
import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_hbb/models/platform_model.dart';

const kDuoOptionAutoKeyboard = 'duo-auto-keyboard';

/// Keyboard covers the desktop instead of shrinking it.
bool get duoKeyboardOverlay => duoRailEnabled;

bool get duoAutoKeyboard =>
    isIOS && bind.mainGetLocalOption(key: kDuoOptionAutoKeyboard) != 'N';

Future<void> setDuoAutoKeyboard(bool on) =>
    bind.mainSetLocalOption(key: kDuoOptionAutoKeyboard, value: on ? 'Y' : 'N');

/// Set by the remote page.
class DuoKeyboardHooks {
  static VoidCallback? open;
  static VoidCallback? close;
  static bool Function()? isOpen;

  /// The hidden field as it was when the keyboard opened (duo_hidden_field.dart).
  static VoidCallback? startOver;
}

// ---------------------------------------------------------------- auto keyboard

Timer? _afterClickTimer;
int _clicks = 0;
final Map<String, bool> _ibeamCache = {};

/// Called after every left click sent to the host.
void duoAfterClick(FFI? ffi) {
  if (ffi == null || !duoAutoKeyboard) return;
  _afterClickTimer?.cancel();
  final click = ++_clicks;
  if (DuoAppsLink.instance.supports('focus')) {
    // The helper waits for the click to land before it answers.
    DuoAppsLink.instance.askFocus((state) {
      if (click != _clicks || state == 'keep') return; // or tapped again since
      _setKeyboard(state == 'text');
    });
    return;
  }
  // Give the host a moment to send the new pointer shape.
  _afterClickTimer = Timer(const Duration(milliseconds: 350), () {
    final c = ffi.cursorModel.cache;
    if (c == null) return;
    final text = _ibeamCache[c.id] ??= _looksLikeIBeam(c);
    _setKeyboard(text);
  });
}

/// Just before Enter goes to the computer. In a box where that ends the typing
/// (address bar, search, password) the keyboard then closes, and the big toolbar
/// (the owner); the helper knows which kind it is (feature "enter"), never what is
/// in it.
void duoBeforeEnter(FFI ffi) {
  final m = ffi.inputModel;
  if (m.shift || m.ctrl || m.alt || m.command) return;
  final auto = duoAutoKeyboard, bar = DuoToolbar.instance;
  if (!auto && !bar.active) return;
  duoAskOneLine((line) {
    if (!line) return;
    if (auto) _setKeyboard(false);
    bar.close('enter');
  });
}

final _escAsked = DuoQuestions();
DateTime _lastEsc = DateTime(0);

/// Just before Escape goes to the computer: the keyboard closes if that ends the
/// typing, as in Spotlight, an address bar or anything still empty (the owner).
void duoBeforeEscape() {
  if (!(duoLaptopOn
      ? duoLaptopTyping.shown
      : DuoKeyboardHooks.isOpen?.call() ?? false)) return;
  // Twice, quickly: always (the owner, 2026-12-24).
  final now = DateTime.now();
  final twice = now.difference(_lastEsc) < const Duration(milliseconds: 500);
  _lastEsc = twice ? DateTime(0) : now;
  final lib = DuoLibrary.instance;
  if (twice) {
    duoLaptopOn ? duoLaptopTyping.switchTo(false) : _setKeyboard(false);
  } else if (DuoSpotlightView.instance.active) {
    _setKeyboard(false);
  } else if (lib.features.contains('escape') && lib.send != null) {
    lib.send!(_escAsked.ask({'cmd': 'escape'}, (m) {
      // Not if it has taken so long that you may be typing somewhere else.
      final late = DateTime.now().difference(now).inSeconds >= 2;
      if (m['done'] == true && !late) _setKeyboard(false);
    }));
  } else {
    duoAskOneLine((line) {
      if (line) _setKeyboard(false);
    });
  }
}

final _caretAsked = DuoQuestions();

/// Where the text pointer is, in parts of the computer's screen (feature
/// "caret"). Null if it can't tell, or takes too long.
void duoAskCaret(void Function(Rect?) answer) {
  final lib = DuoLibrary.instance;
  if (lib.send == null || !lib.features.contains('caret')) return answer(null);
  var open = true;
  void once(Rect? r) {
    if (open) answer(r);
    open = false;
  }

  lib.send!(_caretAsked.ask({'cmd': 'caret'}, (m) {
    final at = m['at'] as List?;
    once(at == null
        ? null
        : Rect.fromLTWH((at[0] as num).toDouble(), (at[1] as num).toDouble(),
            (at[2] as num).toDouble(), (at[3] as num).toDouble()));
  }));
  Timer(const Duration(milliseconds: 600), () => once(null));
}

final _lineAsked = DuoQuestions();

/// Asks the helper whether the text field in use has only one line. False if
/// it can't tell; then [answer] isn't called.
bool duoAskOneLine(void Function(bool line) answer) {
  final lib = DuoLibrary.instance;
  final send = lib.send;
  if (send == null || !lib.features.contains('enter')) return false;
  send(_lineAsked.ask({'cmd': 'enter'}, (m) => answer(m['done'] == true)));
  return true;
}

/// The connection ended: nothing asked over it gets an answer.
void duoKeyboardReset() {
  _escAsked.reset();
  _caretAsked.reset();
  _lineAsked.reset();
  _lastEsc = DateTime(0);
}

/// The helper's answer. True if it was one of ours.
bool duoKeyboardMessage(Map<String, dynamic> m) {
  if (m['type'] == 'spotlight') {
    DuoSpotlightView.instance.found(m);
    return true;
  }
  if (m['type'] == 'escape') {
    _escAsked.answered(m);
    return true;
  }
  if (m['type'] == 'caret') {
    _caretAsked.answered(m);
    return true;
  }
  if (DuoFieldText.instance.handle(m)) return true;
  if (m['type'] != 'enter') return false;
  _lineAsked.answered(m);
  return true;
}

void duoOpenKeyboard() {
  duoKeypad.value = null;
  _setKeyboard(true);
}

void _setKeyboard(bool open) {
  if (open && duoHasKeys) return;
  // Laptop mode has its own keys.
  if (duoLaptopOn) return duoLaptopTyping.auto(open, busy: duoLaptopKeys.held);
  if (open && duoKeypad.value != null) return; // was asked for
  if (open == (DuoKeyboardHooks.isOpen?.call() ?? false)) return;
  open ? DuoKeyboardHooks.open?.call() : DuoKeyboardHooks.close?.call();
}

/// A text I-beam: hot spot in the middle, and a tall thin shape.
/// (Arrows and hands have the hot spot near the top-left.)
bool _looksLikeIBeam(CursorData c) {
  if (!c.hasPixels || c.width < 4 || c.height < 8) return false;
  final hx = c.hotxOrigin / c.width, hy = c.hotyOrigin / c.height;
  if ((hx - 0.5).abs() > 0.25 || (hy - 0.5).abs() > 0.25) return false;
  final img = c.image;
  int minX = img.width, maxX = -1, minY = img.height, maxY = -1;
  for (var y = 0; y < img.height; y++) {
    for (var x = 0; x < img.width; x++) {
      if (img.getPixel(x, y).a > 100) {
        minX = min(minX, x);
        maxX = max(maxX, x);
        minY = min(minY, y);
        maxY = max(maxY, y);
      }
    }
  }
  if (maxX < 0) return false;
  final w = maxX - minX + 1, h = maxY - minY + 1;
  return h >= 8 && w / h < 0.55;
}

// ---------------------------------------------------------------- spotlight

/// Spotlight just opened: the part above the keyboard should show its window,
/// from the top, and not the place where the pointer happens to be.
/// DuoDisplay says where the window is (feature "spotlight").
class DuoSpotlightView extends ChangeNotifier {
  static final DuoSpotlightView instance = DuoSpotlightView._();
  DuoSpotlightView._();

  /// Where macOS puts it, if nobody can tell.
  static const double _usual = 0.2;

  Timer? _over;
  double? _top;

  /// It is about to open, or just has.
  bool get active => _over?.isActive ?? false;

  /// The top of its window, as a part of the screen's height.
  double? get top => active ? _top : null;

  void expect() {
    _top = null;
    _over?.cancel();
    _over = Timer(const Duration(seconds: 5), () {});
  }

  /// The shortcut was sent.
  void opened(FFI ffi) {
    if (!duoIsMac(ffi)) return;
    expect();
    final lib = DuoLibrary.instance;
    if (lib.features.contains('spotlight')) {
      lib.send?.call({'cmd': 'spotlight'});
    } else {
      _top = _usual;
      notifyListeners();
    }
  }

  void found(Map<String, dynamic> m) {
    if (!active) return;
    _top = m['ok'] == true ? (m['top'] as num).toDouble() : _usual;
    notifyListeners();
  }
}

// ---------------------------------------------------------------- scroll preview

/// How far the desktop goes for each point the finger moves on the preview, at
/// [speed] points per second. Slowly: small steps, to line things up. Quickly:
/// [full], where the frame keeps up with the finger.
double duoScrollGain(double speed, double full) {
  const fine = 2.5, slow = 60.0, fast = 700.0;
  if (full <= fine) return full;
  final t = ((speed - slow) / (fast - slow)).clamp(0.0, 1.0);
  return fine + (full - fine) * t * t;
}

/// True while our soft keyboard is on screen, or a keypad in its place.
bool duoKeyboardUp(BuildContext context) {
  if (duoKeypad.value != null) return true;
  final inset = MediaQueryData.fromView(View.of(context)).viewInsets.bottom;
  return inset > 0 && (DuoKeyboardHooks.isOpen?.call() ?? true);
}

/// Live thumbnail of the whole remote screen with the visible part framed;
/// drag or tap it to scroll. Shown at the bottom of the rail while the
/// keyboard is up. It also scrolls the pointer into view when the keyboard
/// opens, so keep it in the tree while the keyboard is down (it is empty then).
class DuoScrollPreview extends StatefulWidget {
  final FFI ffi;
  final double width;
  final bool glass; // light, for the full-screen view

  /// Height of the desktop you can still see above the keyboard (and bar).
  final double visibleHeight;
  const DuoScrollPreview(
      {super.key,
      required this.ffi,
      required this.width,
      required this.visibleHeight,
      this.glass = false});

  @override
  State<DuoScrollPreview> createState() => _DuoScrollPreviewState();
}

class _DuoScrollPreviewState extends State<DuoScrollPreview> {
  bool _wasUp = false;
  Timer? _reveal;
  DuoSpotlightView get _spotlight => DuoSpotlightView.instance;

  // The finger on the preview.
  double _speed = 0;
  Duration? _last;

  FFI get ffi => widget.ffi;
  CanvasModel get canvas => ffi.canvasModel;
  double get _thumbW => widget.width - 8;
  double get _visibleH => widget.visibleHeight;

  @override
  void initState() {
    super.initState();
    _spotlight.addListener(_spotlightMoved);
    ffi.cursorModel.addListener(_follow);
  }

  /// From one keypad to another, or to the keyboard.
  @override
  void didUpdateWidget(DuoScrollPreview old) {
    super.didUpdateWidget(old);
    if (_wasUp && (old.visibleHeight - widget.visibleHeight).abs() > 30) {
      _revealSoon();
    }
  }

  /// The trackpad keypad lies over the desktop: the pointer must not go under it.
  void _follow() {
    if (!_wasUp || duoKeypad.value != DuoKeypad.trackpad) return;
    final y = canvas.y + _adjust + ffi.cursorModel.y * canvas.scale;
    final low = _visibleH - 24, high = _adjust + 24;
    if (y > low) {
      _setY(canvas.y - (y - low));
    } else if (y < high) {
      _setY(canvas.y + (high - y));
    }
  }

  @override
  void dispose() {
    _spotlight.removeListener(_spotlightMoved);
    ffi.cursorModel.removeListener(_follow);
    _reveal?.cancel();
    super.dispose();
  }

  void _spotlightMoved() {
    // Else the timer does it once the keyboard is there.
    if (_wasUp && !(_reveal?.isActive ?? false)) _revealSpotlight();
  }

  /// Spotlight's window right below the menu pill.
  void _revealSpotlight() {
    final top = _spotlight.top;
    if (top != null) _setY(58 - top * _imageH - _adjust);
  }

  void _dragged(DragUpdateDetails d, double full) {
    final at = d.sourceTimeStamp, last = _last;
    _last = at;
    if (at != null && last != null && at > last) {
      final now = d.delta.dy.abs() * 1e6 / (at - last).inMicroseconds;
      _speed += (now - _speed) * 0.4;
    }
    _setY(canvas.y - d.delta.dy * duoScrollGain(_speed, full));
  }

  double get _imageH => canvas.getDisplayHeight() * canvas.scale;
  double get _adjust => canvas.getAdjustY();

  /// Allowed range of canvas.y while the keyboard is up.
  (double, double) get _range {
    final maxY = 0.0;
    final minY = min(0.0, _visibleH - _imageH - _adjust);
    return (minY, maxY);
  }

  void _setY(double y) {
    final (lo, hi) = _range;
    canvas.update(canvas.x, y.clamp(lo, hi), canvas.scale);
  }

  void _revealSoon() {
    _reveal?.cancel();
    // After RustDesk's own re-centering (100 ms) and the keyboard animation.
    _reveal = Timer(const Duration(milliseconds: 450), () {
      if (!mounted || !_wasUp) return;
      if (_spotlight.active) return _revealSpotlight();
      if (duoKeypad.value == DuoKeypad.trackpad) return _revealPointer();
      // Where the text goes: that can be far from where the finger was.
      duoAskCaret((at) {
        if (!mounted || !_wasUp || _spotlight.active) return;
        at == null || at.center.dy <= 0 || at.center.dy >= 1
            ? _revealPointer()
            : _show(at.center.dy * _imageH);
      });
    });
  }

  void _revealPointer() => _show(ffi.cursorModel.y * canvas.scale);

  /// Scrolls, if need be, so that this height of the picture is in the visible
  /// part.
  void _show(double y) {
    final onScreen = canvas.y + _adjust + y;
    if (onScreen > _adjust + 30 && onScreen < _visibleH - 40) return;
    _setY(canvas.y - (onScreen - _visibleH * 0.55));
  }

  @override
  Widget build(BuildContext context) {
    final up = duoKeyboardUp(context);
    DuoStretch.instance.above = up ? _visibleH : null;
    if (up != _wasUp) {
      _wasUp = up;
      _reveal?.cancel();
      if (up) _revealSoon();
    }
    if (!up) return const SizedBox.shrink();
    return AnimatedBuilder(
      animation: Listenable.merge([canvas, ffi.imageModel]),
      builder: (_, __) => _thumb(),
    );
  }

  Widget _glassWrap(Widget w) => duoNativeGlass
      ? DuoGlassShape(
          dark: !widget.glass,
          radius: 14,
          tint: widget.glass ? null : const Color(0xCC2C2C2E),
          child: w)
      : w;

  Widget _thumb() {
    // Fixed size from the owner's Figma ("Scroll Preview" 43.5 x 59.6, inner
    // screen 4 in from each side); the whole desktop is squeezed into it.
    final outerH = widget.width * 59.6 / 43.5;
    final thumbH = outerH - 8;
    final sample = duoUiPreview || _imageH <= 0;
    final imageH = sample ? thumbH : _imageH;
    final k = thumbH / imageH; // thumb px per canvas px
    // Visible window, in image coordinates (canvas px from the image top).
    // The UI preview has no desktop: show Figma's sample window instead.
    final top =
        sample ? 0.0 : (_adjust - (canvas.y + _adjust)).clamp(0.0, imageH);
    final bottom = sample
        ? thumbH * 28.35 / 51.7
        : (_visibleH - (canvas.y + _adjust)).clamp(0.0, imageH);
    final image = sample ? null : ffi.imageModel.image;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onVerticalDragStart: (_) {
        _speed = 0;
        _last = null;
      },
      onVerticalDragUpdate: (d) => _dragged(d, 1 / k),
      onTapUp: (d) {
        // Tap a spot on the preview: centre the view there.
        final target = d.localPosition.dy / k;
        _setY(-(target - _visibleH / 2) - _adjust);
      },
      child: _glassWrap(Container(
        width: _thumbW + 8,
        height: outerH,
        padding: const EdgeInsets.all(4),
        // Figma "Scroll Preview": 43.5 wide, radius 14, 4 padding.
        decoration: duoNativeGlass
            ? null
            : BoxDecoration(
                color: widget.glass ? kDuoRailGlass : kDuoRailDark,
                borderRadius: BorderRadius.circular(14),
              ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: Stack(children: [
            Positioned.fill(
              child: image == null
                  ? Container(color: Colors.black)
                  : Opacity(
                      opacity: 0.55,
                      child: RawImage(image: image, fit: BoxFit.fill),
                    ),
            ),
            // The part you can see, brighter, with a white frame.
            Positioned(
              left: 0,
              right: 0,
              top: top * k,
              height: max(10.0, (bottom - top) * k),
              child: Container(
                decoration: BoxDecoration(
                  border: Border.all(color: Colors.white, width: 2),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: image == null
                    ? null
                    : ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: OverflowBox(
                          alignment: Alignment.topCenter,
                          maxHeight: thumbH,
                          minHeight: thumbH,
                          child: Transform.translate(
                            offset: Offset(0, -top * k),
                            child: RawImage(
                                image: image,
                                width: _thumbW,
                                height: thumbH,
                                fit: BoxFit.fill),
                          ),
                        ),
                      ),
              ),
            ),
          ]),
        ),
      )),
    );
  }
}
