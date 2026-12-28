// DuoDesk: HiFi's settings, for devices and networks of all kinds. Automatic is the
// default and enough for most: it begins with the best picture that this device
// can show and steps down if the device or the network can't keep up. What is
// picked here stays as it is, and Automatic adjusts the rest. The work is in
// src/duo_hd/auto.rs, which reads these options when HiFi begins.
//
// They count for this device and every computer it connects to.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/duo/duo_hd.dart';
import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_hbb/models/platform_model.dart';

enum DuoHifiSetting {
  rate(
      'duo-hifi-rate',
      'Frame rate',
      'Pictures a second. 120 needs a fast device',
      [('60', '60'), ('120', '120')]),
  size(
      'duo-hifi-size',
      'Resolution',
      'Lower is less sharp, and easier on a slow device',
      [('100', 'Full'), ('75', '75%'), ('50', '50%')]),
  quality('duo-hifi-quality', 'Quality', 'Higher uses more of your network',
      [('low', 'Low'), ('medium', 'Medium'), ('high', 'High')]),

  /// Only for finding out why a picture doesn't work.
  format('duo-hifi-format', 'Video format', 'Only if the picture has problems',
      [('h264', 'H.264'), ('h265', 'H.265')]);

  final String option, title, hint;

  /// What is kept, and what is on the screen. Automatic comes before them.
  final List<(String, String)> _picks;
  const DuoHifiSetting(this.option, this.title, this.hint, this._picks);

  List<(String, String)> get picks => [('', 'Automatic'), ..._picks];
}

/// "3024 x 1890, 120 pictures a second, up to 95 Mbit/s", and why not more.
String duoHifiNow(DuoHdPlan p) {
  final now = 'Now: ${p.width} x ${p.height}, ${p.fps} pictures a second, '
      'up to ${(p.kbps / 1000).round()} Mbit/s.';
  return switch (p.why) {
    DuoHdWhy.best => now,
    DuoHdWhy.slow => '$now Automatic went lower because this device '
        "couldn't keep up.",
    DuoHdWhy.lossy => '$now Automatic went lower because the network was '
        'losing pictures.',
  };
}

Future<void> duoHifiSettings(FFI ffi) => ffi.dialogManager.show(
    (setState, close, context) => CustomAlertDialog(
          title: const Text('HiFi Settings'),
          content: DuoHifiSettings(
              hd: DuoHd.of(ffi),
              get: (key) => bind.mainGetLocalOption(key: key),
              set: (key, value) =>
                  bind.mainSetLocalOption(key: key, value: value)),
          actions: [dialogButton('Close', onPressed: close)],
          onCancel: close,
        ),
    clickMaskDismiss: true,
    backDismiss: true);

class DuoHifiSettings extends StatefulWidget {
  final DuoHd hd;
  final String Function(String key) get;
  final Future<void> Function(String key, String value) set;
  const DuoHifiSettings(
      {super.key, required this.hd, required this.get, required this.set});

  @override
  State<DuoHifiSettings> createState() => _DuoHifiSettingsState();
}

class _DuoHifiSettingsState extends State<DuoHifiSettings> {
  late final _picked = {
    for (final s in DuoHifiSetting.values) s: widget.get(s.option)
  };
  Timer? _soon;

  /// HiFi has to begin again for it, so not for each of several taps.
  static const _wait = Duration(milliseconds: 900);

  Future<void> _pick(DuoHifiSetting s, String value) async {
    if (_picked[s] == value) return;
    setState(() => _picked[s] = value);
    await widget.set(s.option, value);
    _soon?.cancel();
    _soon = Timer(_wait, widget.hd.again);
  }

  Widget _setting(DuoHifiSetting s) => Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(s.title, style: const TextStyle(fontWeight: FontWeight.w600)),
        Text(s.hint, style: const TextStyle(fontSize: 12)),
        const SizedBox(height: 6),
        Wrap(spacing: 6, runSpacing: 6, children: [
          for (final (value, label) in s.picks)
            ChoiceChip(
                key: ValueKey('${s.option} $value'),
                label: Text(label),
                labelStyle: _shown(s) == value
                    ? const TextStyle(color: Colors.white)
                    : null,
                selectedColor: MyTheme.accent,
                labelPadding: const EdgeInsets.symmetric(horizontal: 3),
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                showCheckmark: false,
                selected: _shown(s) == value,
                onSelected: (_) => _pick(s, value)),
        ]),
      ]));

  /// Something that no version of ours knows counts as Automatic there too.
  String _shown(DuoHifiSetting s) {
    final value = _picked[s] ?? '';
    return s.picks.any((p) => p.$1 == value) ? value : '';
  }

  @override
  Widget build(BuildContext context) => ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 420),
      child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Automatic gives the best picture that this device and '
                'your network can keep up with.'),
            ListenableBuilder(
                listenable: widget.hd,
                builder: (_, __) {
                  final plan = widget.hd.plan;
                  return Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(
                          plan == null
                              ? 'These count when HiFi is on.'
                              : duoHifiNow(plan),
                          style: const TextStyle(fontSize: 12)));
                }),
            for (final s in DuoHifiSetting.values) _setting(s),
          ]));
}
