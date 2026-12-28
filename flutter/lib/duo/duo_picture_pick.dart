// DuoDesk: the choice between Normal, HD and HiFi in the iPhone's settings.
//
// On mobile data (the owner, 2026-12-28): HD asks first, because its picture takes
// so much of the connection that the sound pops, and HiFi can't be picked. It
// needs the computer's own network.

import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_hbb/duo/duo_picture.dart';
import 'package:flutter_hbb/duo/duo_rail.dart';

class DuoPicturePick extends StatefulWidget {
  final List<DuoPictureMode> picks;
  final DuoPictureMode? mode;
  final ValueChanged<DuoPictureMode> onPick;
  final Future<bool> Function() mobileData;
  const DuoPicturePick(
      {required this.picks,
      required this.mode,
      required this.onPick,
      this.mobileData = duoMobileData});

  @override
  State<DuoPicturePick> createState() => _DuoPicturePickState();
}

class _DuoPicturePickState extends State<DuoPicturePick> {
  bool _mobile = false;
  Timer? _again;

  @override
  void initState() {
    super.initState();
    _look();
    // Wi-Fi can come and go while this is open.
    _again = Timer.periodic(const Duration(seconds: 2), (_) => _look());
  }

  @override
  void dispose() {
    _again?.cancel();
    super.dispose();
  }

  Future<void> _look() async {
    // Not known: better a choice too many than none.
    final now = await widget.mobileData().catchError((_) => false);
    if (mounted && now != _mobile) setState(() => _mobile = now);
  }

  Future<void> _picked(DuoPictureMode m) async {
    if (m == widget.mode) return widget.onPick(m);
    await _look();
    if (!mounted) return;
    if (_mobile && m == DuoPictureMode.hifi) return;
    if (_mobile && m == DuoPictureMode.hd && await _hdAnyway() != true) return;
    if (mounted) widget.onPick(m);
  }

  Future<bool?> _hdAnyway() => showCupertinoDialog<bool>(
        context: context,
        barrierDismissible: true,
        builder: (c) => CupertinoTheme(
          data: const CupertinoThemeData(brightness: Brightness.dark),
          child: CupertinoAlertDialog(
            title: const Text('Use HD on cellular?'),
            content: const Text('HD uses much more data than Normal. This may '
                'affect the stability of the audio and video stream.'),
            actions: [
              CupertinoDialogAction(
                  isDefaultAction: true,
                  onPressed: () => Navigator.of(c).pop(),
                  child: const Text('Cancel')),
              CupertinoDialogAction(
                  onPressed: () => Navigator.of(c).pop(true),
                  child: const Text('Use HD')),
            ],
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final hifi = widget.picks.indexOf(DuoPictureMode.hifi);
    return DuoSegmented(
      labels: [for (final m in widget.picks) m.label],
      selected: widget.mode == null ? -1 : widget.picks.indexOf(widget.mode!),
      off: _mobile && hifi >= 0 ? hifi : null,
      offNote: '(Wi-Fi only)',
      onChanged: (i) => _picked(widget.picks[i]),
    );
  }
}
