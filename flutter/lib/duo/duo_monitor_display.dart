// DuoDesk: how the computer looks on the monitor (the owner, 2026-12-28), like a
// Mac's own Displays settings: from Larger Text to More Space, a certain
// resolution below that, and what else is about the picture. All of it is kept
// for monitors with the same number of pixels; iOS doesn't tell them apart.

import 'package:flutter/material.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/duo/duo_actions.dart';
import 'package:flutter_hbb/duo/duo_apps.dart';
import 'package:flutter_hbb/duo/duo_monitor.dart';
import 'package:flutter_hbb/duo/duo_pad.dart';
import 'package:flutter_hbb/duo/duo_picture.dart';
import 'package:flutter_hbb/duo/duo_picture_pick.dart';
import 'package:flutter_hbb/models/model.dart';

const _blue = Color(0xFF0A84FF);
const _title = TextStyle(color: Colors.white, fontSize: 17);
const _small = TextStyle(color: Colors.white54, fontSize: 15);

/// A group, as in iOS's settings.
class _Card extends StatelessWidget {
  final Widget child;
  const _Card({required this.child});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(14, 6, 14, 6),
        child: Material(
          color: const Color(0xFF2C2C2E),
          borderRadius: BorderRadius.circular(16),
          clipBehavior: Clip.antiAlias,
          child: child,
        ),
      );
}

/// A corner of a window with text as big as it would be.
class _TextSample extends StatelessWidget {
  final double k;
  final bool on;
  final String size;
  final VoidCallback onTap;
  const _TextSample(
      {required this.k,
      required this.on,
      required this.size,
      required this.onTap});

  @override
  Widget build(BuildContext context) => Semantics(
        label: size,
        button: true,
        selected: on,
        excludeSemantics: true,
        onTap: onTap,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: AspectRatio(
            aspectRatio: 1,
            child: Container(
              decoration: BoxDecoration(
                  color: const Color(0xFF1C1C1E),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                      color: on ? _blue : Colors.white24, width: on ? 3 : 1)),
              clipBehavior: Clip.antiAlias,
              child: OverflowBox(
                alignment: Alignment.topLeft,
                maxWidth: double.infinity,
                maxHeight: double.infinity,
                child: Padding(
                  padding: EdgeInsets.all(9 * k),
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(children: [
                          for (final c in const [
                            Color(0xFFFF5F57),
                            Color(0xFFFEBC2E),
                            Color(0xFF28C840)
                          ])
                            Container(
                                width: 13 * k,
                                height: 13 * k,
                                margin: EdgeInsets.only(right: 7 * k),
                                decoration: BoxDecoration(
                                    color: c, shape: BoxShape.circle)),
                        ]),
                        SizedBox(height: 7 * k),
                        Text(
                            'Text and windows\non your monitor\nare this big '
                            'here,\nand this much\nfits beside it.',
                            textScaler: TextScaler.noScaling,
                            style: TextStyle(
                                color: Colors.white,
                                height: 1.2,
                                fontSize: 17 * k)),
                      ]),
                ),
              ),
            ),
          ),
        ),
      );
}

class DuoMonitorDisplay extends StatefulWidget {
  final FFI ffi;
  const DuoMonitorDisplay({super.key, required this.ffi});

  @override
  State<DuoMonitorDisplay> createState() => _DuoMonitorDisplayState();
}

class _DuoMonitorDisplayState extends State<DuoMonitorDisplay> {
  bool _all = false; // the list is open

  Widget _sizes() {
    final m = DuoMonitor.instance, helper = DuoAppsLink.instance;
    final platform = widget.ffi.ffiModel.pi.platform;
    // Without the helper only a Mac's RustDesk passes a size on.
    if (!helper.supports('fit') && platform != kPeerPlatformMacOS) {
      return const _Card(
          child: Padding(
              padding: EdgeInsets.all(16),
              child: Text(
                  'The size can only be changed with DuoDesk\'s helper on the '
                  'computer.',
                  style: _small)));
    }
    final plain = helper.supports('monitor');
    final best = duoMonitorTarget(platform, m.size!, canPlain: plain);
    final now = m.wanted(platform, canPlain: plain);
    final steps = duoMonitorSteps(platform, m.size!, canPlain: plain);
    final list = duoMonitorChoices(platform, m.size!, canPlain: plain);
    // Set on the computer itself, say.
    for (final o in [...steps, now]) {
      if (!list.any((p) => duoSameMonitorSize(o, p))) list.add(o);
    }
    list.sort((a, b) => a.size.height != b.size.height
        ? b.size.height - a.size.height
        : (b.sharp ? 1 : 0) - (a.sharp ? 1 : 0));
    void pick(DuoMonitorSize o) =>
        m.choose(duoSameMonitorSize(o, best) ? null : o);
    String name(DuoMonitorSize o) => '${o.size.width} × ${o.size.height}';
    // Two of the same size: what is different.
    String? kind(DuoMonitorSize o) =>
        list.any((p) => p.sharp != o.sharp && duoSameSize(p.size, o.size))
            ? (o.sharp ? 'Sharp' : 'Less sharp, but faster')
            : null;
    return Column(mainAxisSize: MainAxisSize.min, children: [
      _Card(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 14, 12, 12),
          child: Column(children: [
            Row(children: [
              for (final (i, o) in steps.indexed) ...[
                if (i > 0) const SizedBox(width: 8),
                Expanded(
                    child: ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 110),
                        child: _TextSample(
                            k: steps.first.size.height / o.size.height,
                            on: duoSameMonitorSize(o, now),
                            size: name(o),
                            onTap: () => pick(o)))),
              ],
            ]),
            const SizedBox(height: 8),
            const Row(children: [
              Text('Larger Text', style: _small),
              Expanded(
                  child: Divider(
                      color: Colors.white24, indent: 10, endIndent: 10)),
              Text('More Space', style: _small),
            ]),
          ]),
        ),
      ),
      _Card(
        child: Column(children: [
          ListTile(
            title: const Text('Resolution', style: _title),
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              Text(name(now),
                  style: const TextStyle(color: Colors.white70, fontSize: 17)),
              const SizedBox(width: 4),
              Icon(_all ? Icons.expand_less : Icons.expand_more,
                  color: Colors.white54),
            ]),
            onTap: () => setState(() => _all = !_all),
          ),
          if (_all)
            for (final o in list)
              ListTile(
                dense: true,
                title: Text(
                    '${name(o)}'
                    '${duoSameMonitorSize(o, best) ? ' (recommended)' : ''}',
                    style: _title),
                subtitle:
                    kind(o) == null ? null : Text(kind(o)!, style: _small),
                trailing: duoSameMonitorSize(o, now)
                    ? const Icon(Icons.check, color: _blue)
                    : null,
                onTap: () => pick(o),
              ),
        ]),
      ),
    ]);
  }

  Widget _hdr() {
    final on = DuoMonitor.instance.hdr;
    return _Card(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        ListTile(
          title: const Text('High Dynamic Range (HDR)', style: _title),
          trailing: on == null
              ? null
              : Text(on ? 'On' : 'Off',
                  style: const TextStyle(color: Colors.white70, fontSize: 17)),
          subtitle: Text(
              '${on == false ? '' : 'It can make a computer\'s colors look wrong. '}'
              'Only the $duoDeviceWord\'s Settings app can switch it: open '
              'Display & Brightness, tap your monitor, then SDR or HDR.',
              style: _small),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
          child: TextButton(
              style: TextButton.styleFrom(
                  foregroundColor: _blue, minimumSize: const Size(0, 44)),
              onPressed: DuoMonitor.instance.openSettings,
              child:
                  const Text('Open Settings', style: TextStyle(fontSize: 17))),
        ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: DuoMonitor.instance,
        builder: (_, __) {
          final m = DuoMonitor.instance;
          final picture = DuoPictureQuality.of(widget.ffi);
          final z = m.size;
          if (z == null) {
            return const Padding(
                padding: EdgeInsets.all(20),
                child: Text('No monitor is plugged in.', style: _small));
          }
          return Column(mainAxisSize: MainAxisSize.min, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                    'A ${z.width.round()} × ${z.height.round()} monitor. '
                    'DuoDesk remembers its settings.',
                    style: _small),
              ),
            ),
            _sizes(),
            _hdr(),
            if (picture != null)
              _Card(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
                  child: ListenableBuilder(
                    listenable: picture.changes,
                    builder: (_, __) => Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('Picture', style: _title),
                          const SizedBox(height: 10),
                          DuoPicturePick(
                            // HiFi has things to ask, like its PIN: not from here.
                            picks: [
                              for (final p in DuoPictureMode.picks)
                                if (p != DuoPictureMode.hifi ||
                                    picture.mode == p)
                                  p
                            ],
                            mode: picture.mode,
                            onPick: m.choosePicture,
                          ),
                        ]),
                  ),
                ),
              ),
            if (duoIsMac(widget.ffi) && m.keyboard)
              const Padding(
                padding: EdgeInsets.fromLTRB(20, 10, 20, 0),
                child: Text(
                    'iOS keeps ⌘Tab and ⌘Space for itself. Press ⌥Tab and '
                    '⌥Space instead, and the Mac gets ⌘Tab and ⌘Space.',
                    style: _small),
              ),
          ]);
        },
      );
}
