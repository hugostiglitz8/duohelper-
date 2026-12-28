// DuoDesk: a fresh install without a built-in server (duo_defaults.dart) says
// how to reach a computer. RustDesk would take its own public server without a
// word, and that one wants a sign-in first.
//
// A card above the list of computers, until a server is set or it is closed.

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/mobile/widgets/dialog.dart';
import 'package:flutter_hbb/models/platform_model.dart';

const kDuoOptionServerCard = 'duo-server-card';

class DuoServerCard extends StatefulWidget {
  const DuoServerCard({Key? key}) : super(key: key);

  @override
  State<DuoServerCard> createState() => _DuoServerCardState();
}

class _DuoServerCardState extends State<DuoServerCard> {
  bool _show = false;

  @override
  void initState() {
    super.initState();
    _look();
  }

  Future<void> _look() async {
    final server = await bind.mainGetOption(key: 'custom-rendezvous-server');
    final show = server.trim().isEmpty &&
        bind.mainGetLocalOption(key: kDuoOptionServerCard) != 'N';
    if (mounted && show != _show) setState(() => _show = show);
  }

  Future<void> _close() async {
    await bind.mainSetLocalOption(key: kDuoOptionServerCard, value: 'N');
    if (mounted) setState(() => _show = false);
  }

  @override
  Widget build(BuildContext context) => _show
      ? DuoServerCardBody(
          onServer: () =>
              showServerSettings(gFFI.dialogManager, (_) => _look()),
          onClose: _close)
      : const SizedBox.shrink();
}

/// What it says, without the settings behind it.
class DuoServerCardBody extends StatelessWidget {
  final VoidCallback onServer, onClose;

  const DuoServerCardBody(
      {Key? key, required this.onServer, required this.onClose})
      : super(key: key);

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    Widget way(IconData icon, String title, String how) => Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(icon, size: 22),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title,
                        style: text.bodyMedium
                            ?.copyWith(fontWeight: FontWeight.w600)),
                    Text(how, style: text.bodySmall),
                  ]),
            ),
          ]),
        );
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 8),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(
                child: Text('Reach your computer', style: text.titleMedium)),
            IconButton(
                icon: const Icon(Icons.close),
                tooltip: 'Close',
                onPressed: onClose),
          ]),
          way(Icons.wifi, 'On the same Wi-Fi',
              'In RustDesk on the computer, turn on Settings, Security, "Enable direct IP access". Then type its IP address above.'),
          way(Icons.dns_outlined, 'With your own RustDesk server',
              'Type its address and key once. Then every computer is reached by its ID.'),
          way(Icons.public, 'With RustDesk\'s public server',
              'Nothing to set. RustDesk may ask you to sign in first (Settings, Account).'),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
                onPressed: onServer, child: const Text('Enter My Server')),
          ),
        ]),
      ),
    );
  }
}
