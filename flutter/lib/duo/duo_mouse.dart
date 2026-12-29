// DuoDesk: how fast a mouse paired with the phone moves the computer's pointer.
//
// iOS only says how far the mouse itself went. A Mac makes more of that the
// faster it goes, and by its own Tracking Speed; what comes from us it takes as
// it is, so without the same here the pointer was sluggish (the owner, 2026-12-28).
// DuoDisplay says what that Mac is set to (AppSwitcher.mouse) and we go by it,
// until something else is picked on the phone.
//
// Apple doesn't publish its curve. Ours has its shape: careful when slow, up to
// some three times as far when fast.

import 'package:flutter/material.dart';
import 'package:flutter_hbb/duo/duo_gestures.dart';
import 'package:flutter_hbb/duo/duo_pad.dart';
import 'package:flutter_hbb/models/platform_model.dart';

class DuoMouse extends ChangeNotifier {
  static final DuoMouse instance = DuoMouse._();
  DuoMouse._();

  /// The steps of macOS's own slider.
  static const steps = [0.0, .125, .5, .6875, .875, 1.0, 1.5, 2.0, 2.5, 3.0];

  static String _get(String k) => bind.mainGetLocalOption(key: 'duo-mouse-$k');
  static bool? _yesNo(String s) => s.isEmpty ? null : s == 'Y';

  /// Picked on the phone; null: as on the computer.
  double? _speed = double.tryParse(_get('speed'));
  bool? _accelerates = _yesNo(_get('acceleration'));
  bool? _natural = _yesNo(_get('natural'));
  double _scrolling = double.tryParse(_get('scrolling')) ?? 1;

  // The computer's own, of the last one that said.
  double? _itsSpeed;
  bool? _itsLinear, _itsNatural;

  /// In the helper's hello; null from an older one, and from Windows and Linux.
  void heard(Object? m) {
    final a = m is Map ? m : const {};
    _itsSpeed = (a['speed'] as num?)?.toDouble();
    _itsLinear = a['linear'] as bool?;
    _itsNatural = a['natural'] as bool?;
    notifyListeners();
  }

  /// The computer has said how its own mouse is set.
  bool get knows => _itsSpeed != null;
  bool get isOwn =>
      _speed != null ||
      _accelerates != null ||
      _natural != null ||
      _scrolling != 1;

  double get speed => _speed ?? _itsSpeed ?? 1;
  bool get accelerates => _accelerates ?? !(_itsLinear ?? false);
  bool get natural => _natural ?? _itsNatural ?? DuoGestureSettings.natural;
  double get scrolling => _scrolling;

  void _set(String k, String v) {
    bind.mainSetLocalOption(key: 'duo-mouse-$k', value: v);
    notifyListeners();
  }

  set speed(double v) => _set('speed', '${_speed = v}');
  set accelerates(bool v) =>
      _set('acceleration', (_accelerates = v) ? 'Y' : 'N');
  set natural(bool v) => _set('natural', (_natural = v) ? 'Y' : 'N');
  set scrolling(double v) =>
      _set('scrolling', (_scrolling = v).toStringAsFixed(2));

  /// Back to the computer's.
  void reset() {
    _speed = _accelerates = _natural = null;
    _scrolling = 1;
    for (final k in const ['speed', 'acceleration', 'natural', 'scrolling']) {
      _set(k, '');
    }
  }

  double _pace = 0;

  /// How many points the pointer goes for [by], which took the mouse [ms].
  Offset points(Offset by, double ms) {
    // One report alone jumps about too much.
    _pace = (_pace + by.distance / ms.clamp(1, 100)) / 2;
    return by * duoMouseGain(_pace, speed, accelerates);
  }
}

/// Points for one count of the mouse. [pace]: counts in a millisecond; a mouse
/// has about 1000 to an inch, so 1 is an inch a second. [speed]: macOS's.
double duoMouseGain(double pace, double speed, bool accelerates) {
  final s = speed < 1 ? .4 + .6 * speed : 1 + (speed - 1) * .6;
  if (!accelerates) return 1.3 * s;
  return s * (.6 + 2.8 * pace / (pace + 6));
}

class DuoMouseSettings extends StatelessWidget {
  /// Below: what is needed for a mouse to work at all.
  final Widget? more;
  const DuoMouseSettings({super.key, this.more});

  static Widget _slider(String title, double at, int last, String value,
          ValueChanged<int> onChanged) =>
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title,
              style: const TextStyle(color: Colors.white, fontSize: 17)),
          Slider(
              value: at,
              max: last.toDouble(),
              divisions: last,
              label: value,
              semanticFormatterCallback: (_) => value,
              activeColor: const Color(0xFF0A84FF),
              inactiveColor: Colors.white24,
              onChanged: (v) => onChanged(v.round())),
          const Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('Slow',
                    style: TextStyle(color: Colors.white54, fontSize: 15)),
                Text('Fast',
                    style: TextStyle(color: Colors.white54, fontSize: 15)),
              ]),
        ]),
      );

  static Widget _switch(String title, bool on, ValueChanged<bool> set) =>
      SwitchListTile(
        contentPadding: const EdgeInsets.fromLTRB(20, 4, 16, 0),
        activeColor: Colors.white,
        activeTrackColor: const Color(0xFF30D158),
        title: Text(title,
            style: const TextStyle(color: Colors.white, fontSize: 17)),
        value: on,
        onChanged: set,
      );

  /// The slider's step nearest to [speed]; `defaults` can set any.
  static int stepOf(double speed) {
    var best = 0;
    for (final (i, s) in DuoMouse.steps.indexed) {
      if ((s - speed).abs() < (DuoMouse.steps[best] - speed).abs()) best = i;
    }
    return best;
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: DuoMouse.instance,
        builder: (_, __) {
          final m = DuoMouse.instance;
          final scroll = (m.scrolling * 4).round().clamp(1, 12) - 1;
          return Column(mainAxisSize: MainAxisSize.min, children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                    m.isOwn
                        ? 'Your own settings, for a mouse paired with this '
                            '$duoDeviceWord.'
                        : m.knows
                            ? 'Set like the mouse in the Mac\'s own settings.'
                            : 'For a mouse paired with this $duoDeviceWord.',
                    style:
                        const TextStyle(color: Colors.white54, fontSize: 15)),
              ),
            ),
            _slider(
                'Tracking speed',
                stepOf(m.speed).toDouble(),
                DuoMouse.steps.length - 1,
                '${stepOf(m.speed) + 1}',
                (i) => m.speed = DuoMouse.steps[i]),
            _slider('Scrolling speed', scroll.toDouble(), 11, '${scroll + 1}',
                (i) => m.scrolling = (i + 1) / 4),
            _switch('Pointer acceleration', m.accelerates,
                (v) => m.accelerates = v),
            _switch('Natural scrolling', m.natural, (v) => m.natural = v),
            if (m.isOwn)
              Align(
                alignment: Alignment.centerLeft,
                child: Padding(
                  padding: const EdgeInsets.only(left: 12),
                  child: TextButton(
                    style: TextButton.styleFrom(
                        foregroundColor: const Color(0xFF0A84FF),
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        minimumSize: const Size(0, 44)),
                    onPressed: m.reset,
                    child: Text(
                        m.knows ? 'Use the Mac\'s settings' : 'Start over',
                        style: const TextStyle(fontSize: 17)),
                  ),
                ),
              ),
            if (more != null) more!,
          ]);
        },
      );
}
