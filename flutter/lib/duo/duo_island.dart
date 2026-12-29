// DuoDesk on a regular iPhone: the session keeps clear of the Dynamic Island.
//
// The iPhone Duo has its camera and clock in a column on the right, where our
// buttons are. A regular iPhone has them at the top in the middle, right where a
// Mac window has its toolbar. So there the session gets a smaller screen: upright
// all below the island, on its side between the two ends iOS keeps free. The rest
// is black, with our own clock and battery beside the island.
//
// It is done once for everything, underneath the widgets: DuoIslandBinding moves
// the whole app in and the fingers with it, and MediaQuery tells the smaller size.
// To the rest of the code (0, 0) is still the top left of the screen, so nothing
// else has to know. Only what asks the FlutterView itself needs [duoScreen].
//
// Never on the Duo or an iPad, and only while a session is open.

import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_hbb/common.dart' show isIOS;
import 'package:flutter_hbb/duo/duo_pad.dart';
import 'package:flutter_hbb/duo/duo_rail.dart' show duoIsOpenSize;
import 'package:flutter_hbb/duo/duo_touches.dart';

/// A regular iPhone, by its shape: they are 1.77 to 2.17 times as long as wide,
/// the closed Duo is 1.45 (466x678), and it is also that with the island's room
/// taken off.
bool duoRegularPhone(Size screen) =>
    !duoOnPad &&
    !duoIsOpenSize(screen) && screen.longestSide > screen.shortestSide * 1.6;

/// This phone is one.
bool get duoOnRegularPhone {
  final views = WidgetsBinding.instance.platformDispatcher.views;
  return views.isNotEmpty &&
      duoRegularPhone(views.first.physicalSize / views.first.devicePixelRatio);
}

bool get duoIsUpright {
  final views = WidgetsBinding.instance.platformDispatcher.views;
  return views.isEmpty || views.first.physicalSize.aspectRatio < 1;
}

/// On its side: so wide and low that keys go beside something, not below it.
bool duoWidePhone(Size screen) =>
    duoRegularPhone(screen) && screen.width > screen.height;

/// What the session leaves free on a [screen] with iOS's [safe] area.
EdgeInsets duoIslandRoom(Size screen, EdgeInsets safe) {
  if (!duoRegularPhone(screen)) return EdgeInsets.zero;
  return screen.height > screen.width
      ? EdgeInsets.only(top: safe.top)
      // The same on both sides, as in iOS's own apps: the island is at one, and
      // the other's round corners would cut off a window's three buttons.
      : EdgeInsets.only(left: safe.left, right: safe.right);
}

/// A session is open; see [duoIslandSession].
final _on = ValueNotifier<bool>(false);

EdgeInsets _room(FlutterView view) {
  if (!_on.value) return EdgeInsets.zero;
  final d = view.devicePixelRatio;
  return duoIslandRoom(
      view.physicalSize / d, EdgeInsets.fromViewPadding(view.viewPadding, d));
}

/// What is left free now.
EdgeInsets get duoIslandNow {
  final b = WidgetsBinding.instance;
  if (b is! DuoIslandBinding || b.platformDispatcher.views.isEmpty) {
    return EdgeInsets.zero;
  }
  return _room(b.platformDispatcher.views.first);
}

/// The screen as MediaQuery.of(context) has it, for code without a context.
MediaQueryData duoScreen(FlutterView view) => _less(
    MediaQueryData.fromView(view),
    WidgetsBinding.instance is DuoIslandBinding
        ? _room(view)
        : EdgeInsets.zero);

MediaQueryData _less(MediaQueryData d, EdgeInsets room) {
  // On an iPad iOS's bar is only hidden. Its room would still be Flutter's, which
  // takes every touch there on iOS: no swipe down, no click on a Mac's menu bar.
  if (_on.value && duoOnPad) {
    return d.copyWith(
        padding: d.padding.copyWith(top: 0),
        viewPadding: d.viewPadding.copyWith(top: 0));
  }
  if (room == EdgeInsets.zero) return d;
  EdgeInsets rest(EdgeInsets p) =>
      (p - room).clamp(EdgeInsets.zero, const EdgeInsets.all(double.infinity))
          as EdgeInsets;
  return d.copyWith(
      size: room.deflateSize(d.size),
      padding: rest(d.padding),
      viewPadding: rest(d.viewPadding));
}

/// A session with a picture on the phone begins or ends.
void duoIslandSession(bool on) {
  if (on == _on.value) return;
  // Not while the page is being built.
  WidgetsBinding.instance.addPostFrameCallback((_) {
    if (on == _on.value) return;
    _on.value = on;
    final b = WidgetsBinding.instance;
    if (b is DuoIslandBinding) b.moveIn();
  });
  WidgetsBinding.instance.scheduleFrame();
}

/// Before WidgetsFlutterBinding.ensureInitialized(), in main.dart.
void duoIslandReady() {
  if (isIOS) _DuoBinding();
}

class _DuoBinding extends WidgetsFlutterBinding with DuoIslandBinding {}

mixin DuoIslandBinding on WidgetsBinding {
  void moveIn() => handleMetricsChanged();

  @override
  ViewConfiguration createViewConfigurationFor(RenderView renderView) {
    final usual = super.createViewConfigurationFor(renderView);
    final room = _room(renderView.flutterView);
    return room == EdgeInsets.zero ? usual : _IslandView(usual, room);
  }

  @override
  Widget wrapWithDefaultView(Widget rootWidget) =>
      super.wrapWithDefaultView(_IslandScreen(child: rootWidget));

  // Fingers that landed beside the session and are still there.
  final _outside = <int, PointerDownEvent>{};

  // Those that swiped in from there, and how far they are moved to do so.
  final _pulled = <int, Offset>{};

  @override
  void handlePointerEvent(PointerEvent event) {
    DuoTouches.instance.saw(event); // only looks
    final views = platformDispatcher.views;
    final room = views.isEmpty ? EdgeInsets.zero : _room(views.first);
    if (room == EdgeInsets.zero) {
      _outside.clear();
      _pulled.clear();
      return super.handlePointerEvent(event);
    }
    final v = views.first;
    final here =
        Offset.zero & room.deflateSize(v.physicalSize / v.devicePixelRatio);
    Offset inside(Offset p) => Offset(
        p.dx.clamp(0, here.width - 0.5), p.dy.clamp(0, here.height - 0.5));
    final at = event.position - room.topLeft;
    final id = event.pointer;
    if (event is PointerDownEvent) {
      _outside.remove(id);
      _pulled.remove(id);
      if (!here.contains(at)) {
        // A tap there is for nobody. A swipe from there counts from the session's
        // edge, all of it: down from the island is a swipe from the top, also a
        // short one that ends beside the island (the owner's 12 Pro Max).
        _outside[id] = event;
        return;
      }
    }
    if (_outside[id] case final down?) {
      final from = down.position - room.topLeft, edge = inside(from);
      final by = at - from, out = edge - from;
      // Towards the session, further than a tap that slips.
      final far = (out.dx.sign * by.dx + out.dy.sign * by.dy) /
          (out.dx != 0 && out.dy != 0 ? 2 : 1);
      if (event is PointerUpEvent || event is PointerCancelEvent) {
        _outside.remove(id);
        return;
      }
      if (event is! PointerMoveEvent || far < 16) return;
      _outside.remove(id);
      _pulled[id] = out;
      super.handlePointerEvent(down.copyWith(position: edge));
    }
    final by = _pulled[id] ?? Offset.zero;
    if (event is PointerUpEvent || event is PointerCancelEvent) {
      _pulled.remove(id);
    }
    super.handlePointerEvent(event.copyWith(position: at + by));
  }
}

/// The app's place on the screen, moved in by [room].
class _IslandView extends ViewConfiguration {
  final EdgeInsets room;
  _IslandView(ViewConfiguration usual, this.room)
      : super(
            physicalConstraints: usual.physicalConstraints,
            logicalConstraints: usual.logicalConstraints.deflate(room),
            devicePixelRatio: usual.devicePixelRatio);

  @override
  Matrix4 toMatrix() => super.toMatrix()..translate(room.left, room.top);

  @override
  bool shouldUpdateMatrix(ViewConfiguration oldConfiguration) =>
      super.shouldUpdateMatrix(oldConfiguration) ||
      (oldConfiguration as _IslandView).room != room;

  // The scene still covers the whole screen.
  @override
  Size toPhysicalSize(Size logicalSize) =>
      super.toPhysicalSize(room.inflateSize(logicalSize));

  @override
  bool operator ==(Object other) =>
      super == other && other is _IslandView && other.room == room;

  @override
  int get hashCode => Object.hash(super.hashCode, room);
}

class _IslandScreen extends StatefulWidget {
  final Widget child;
  const _IslandScreen({required this.child});

  @override
  State<_IslandScreen> createState() => _IslandScreenState();
}

class _IslandScreenState extends State<_IslandScreen>
    with WidgetsBindingObserver {
  Timer? _minute;
  String _clock = '';
  (int, bool)? _battery; // percent, charging

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _on.addListener(_session);
    _session();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _on.removeListener(_session);
    _minute?.cancel();
    super.dispose();
  }

  /// Timers stand still while iOS has the app asleep.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _session();
  }

  void _session() {
    _minute?.cancel();
    if (_on.value && duoOnRegularPhone) _look();
  }

  Future<void> _look() async {
    final now = DateTime.now();
    final h = WidgetsBinding.instance.platformDispatcher.alwaysUse24HourFormat
        ? now.hour
        : (now.hour + 11) % 12 + 1;
    setState(() => _clock = '$h:${now.minute.toString().padLeft(2, '0')}');
    _minute = Timer(
        Duration(milliseconds: 60050 - now.second * 1000 - now.millisecond),
        _look);
    try {
      final b = await const MethodChannel('duo/edge')
          .invokeListMethod<int>('battery');
      if (!mounted || b == null || b.length != 2) return;
      setState(() => _battery = b[0] < 0 ? null : (b[0], b[1] == 1));
    } catch (_) {
      // Without the battery then.
    }
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
        valueListenable: _on,
        child: DuoTouchCircles(child: widget.child),
        builder: (context, _, child) {
          final d = MediaQuery.of(context), room = _room(View.of(context));
          // The same widgets either way, so that the app doesn't start over.
          return MediaQuery(
            data: _less(d, room),
            child: _Beside(
                room: room, clock: _clock, battery: _battery, child: child),
          );
        },
      );
}

/// Black beside the session. Upright, with our own clock and battery on it: iOS's
/// are hidden, or a swipe down there would open Notification Center or Control
/// Center at once (duo_status.dart).
class _Beside extends SingleChildRenderObjectWidget {
  final EdgeInsets room;
  final String clock;
  final (int, bool)? battery;
  const _Beside(
      {required this.room, required this.clock, this.battery, super.child});

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderBeside(room, clock, battery);

  @override
  void updateRenderObject(BuildContext context, _RenderBeside renderObject) =>
      renderObject
        ..room = room
        ..says(clock, battery);
}

class _RenderBeside extends RenderProxyBox {
  _RenderBeside(this._room, this._clock, this._battery);

  String _clock;
  (int, bool)? _battery;
  void says(String clock, (int, bool)? battery) {
    if (clock == _clock && battery == _battery) return;
    _clock = clock;
    _battery = battery;
    markNeedsPaint();
  }

  EdgeInsets _room;
  set room(EdgeInsets v) {
    if (v == _room) return;
    _room = v;
    markNeedsCompositingBitsUpdate();
    markNeedsPaint();
  }

  @override
  bool get alwaysNeedsCompositing => _room != EdgeInsets.zero;

  @override
  void paint(PaintingContext context, Offset offset) {
    if (_room == EdgeInsets.zero) return super.paint(context, offset);
    context.canvas.drawRect(_room.inflateRect(offset & size),
        Paint()..color = const Color(0xFF000000));
    // An iPhone without a notch has no room there.
    if (_room.top >= 40) _beside(context.canvas, offset);
    // Without a size: iOS's bar is outside of ours.
    context.pushLayer(
        AnnotatedRegionLayer<SystemUiOverlayStyle>(SystemUiOverlayStyle.light),
        super.paint,
        offset);
  }

  /// In the middle of what is left and right of the notch or island.
  void _beside(Canvas canvas, Offset offset) {
    const white = Color(0xFFFFFFFF);
    void text(String t, Offset middle, double size) {
      final p = TextPainter(
          text: TextSpan(
              text: t,
              style: TextStyle(
                  color: white, fontSize: size, fontWeight: FontWeight.w600)),
          textDirection: TextDirection.ltr)
        ..layout();
      p.paint(canvas, middle - Offset(p.width / 2, p.height / 2));
      p.dispose();
    }

    final y = -_room.top * 0.47;
    text(_clock, offset + Offset(size.width * 0.13, y), 16);
    final b = _battery;
    if (b == null) return;
    final (percent, charging) = b;
    final at = offset + Offset(size.width * 0.87, y);
    text('$percent%', at - const Offset(15, 0), 13);
    final shell = Rect.fromCenter(
        center: at + const Offset(17, 0), width: 24, height: 12);
    canvas.drawRRect(
        RRect.fromRectAndRadius(shell, const Radius.circular(3.5)),
        Paint()
          ..style = PaintingStyle.stroke
          ..color = const Color(0x80FFFFFF));
    final full = shell.deflate(2);
    canvas.drawRRect(
        RRect.fromRectAndRadius(
            Rect.fromLTWH(
                full.left, full.top, full.width * percent / 100, full.height),
            const Radius.circular(2)),
        Paint()
          ..color = charging
              ? const Color(0xFF30D158)
              : percent <= 20
                  ? const Color(0xFFFF453A)
                  : white);
  }
}
