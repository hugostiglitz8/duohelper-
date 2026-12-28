// DuoDesk: the computers in terminal mode (the owner, 2026-12-28: one terminal for all
// of them, with an easy way to switch). The same computers as on RustDesk's main
// screen: the recent ones and the address book.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/formatter/id_formatter.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/models/peer_model.dart';
import 'package:flutter_hbb/models/platform_model.dart';

/// Phones are in RustDesk's list too, but have no terminal.
List<Peer> duoTerminalComputers() {
  final all = <String, Peer>{};
  for (final p in [
    ...gFFI.recentPeersModel.peers,
    ...gFFI.abModel.allPeers()
  ]) {
    if (p.id.isEmpty || p.platform == kPeerPlatformAndroid) continue;
    final known = all[p.id];
    // The address book may know a name that the recent ones don't.
    if (known == null || known.alias.isEmpty && p.alias.isNotEmpty) {
      all[p.id] = p;
    }
  }
  return all.values.toList();
}

String duoComputerName(Peer p) => p.alias.isNotEmpty
    ? p.alias
    : p.hostname.isNotEmpty
        ? p.hostname
        : formatID(p.id);

/// One that is connected.
typedef DuoOpenComputer = ({String id, String name, int terminals});

class DuoComputerList extends StatefulWidget {
  final List<DuoOpenComputer> open;
  final String shown;
  final void Function(String id, String name) onPick;
  final void Function(String id) onClose;
  const DuoComputerList(
      {super.key,
      required this.open,
      required this.shown,
      required this.onPick,
      required this.onClose});

  @override
  State<DuoComputerList> createState() => _DuoComputerListState();
}

class _DuoComputerListState extends State<DuoComputerList> {
  static const _event = 'callback_query_onlines';
  static const _name = 'duo-terminal-computers';
  Timer? _again;
  final _online = <String, bool>{};

  @override
  void initState() {
    super.initState();
    gFFI.recentPeersModel.addListener(_changed);
    gFFI.abModel.addPeerUpdateListener(_name, _changed);
    platformFFI.registerEventHandler(_event, _name, (evt) async {
      if (!mounted) return;
      setState(() {
        for (final (key, on) in [('onlines', true), ('offlines', false)]) {
          for (final id in '${evt[key] ?? ''}'.split(',')) {
            if (id.isNotEmpty) _online[id] = on;
          }
        }
      });
    });
    if (gFFI.recentPeersModel.peers.isEmpty) bind.mainLoadRecentPeers();
    _ask();
    _again = Timer.periodic(const Duration(seconds: 15), (_) => _ask());
  }

  @override
  void dispose() {
    _again?.cancel();
    gFFI.recentPeersModel.removeListener(_changed);
    gFFI.abModel.removePeerUpdateListener(_name);
    platformFFI.unregisterEventHandler(_event, _name);
    super.dispose();
  }

  void _ask() {
    final ids = [for (final p in duoTerminalComputers()) p.id];
    if (ids.isNotEmpty) bind.queryOnlines(ids: ids);
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final known = duoTerminalComputers();
    final open = {for (final o in widget.open) o.id: o};
    return Material(
      color: Colors.transparent,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 8, 16, 6),
            child: Text('Computers',
                style: TextStyle(
                    color: Colors.white,
                    fontSize: 18,
                    fontWeight: FontWeight.w600)),
          ),
          for (final o in widget.open)
            if (!known.any((p) => p.id == o.id)) _row(o.id, o.name, o),
          for (final p in known) _row(p.id, duoComputerName(p), open[p.id]),
        ],
      ),
    );
  }

  Widget _row(String id, String name, DuoOpenComputer? open) {
    final here = id == widget.shown;
    final online = open != null || _online[id] == true;
    final about = open != null
        ? open.terminals == 1
            ? '1 terminal'
            : '${open.terminals} terminals'
        : switch (_online[id]) {
            true => 'Online',
            false => 'Offline',
            null => ''
          };
    // A row keeps clear of the camera by itself, the list already does.
    final tile = ListTile(
      dense: true,
      selected: here,
      selectedTileColor: Colors.white12,
      contentPadding: const EdgeInsets.only(left: 16, right: 4),
      minLeadingWidth: 12,
      leading: Icon(Icons.circle,
          size: 10, color: online ? const Color(0xFF30D158) : Colors.white24),
      title: Text(name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(color: Colors.white, fontSize: 16)),
      subtitle: about.isEmpty
          ? null
          : Text(about,
              style: const TextStyle(color: Colors.white54, fontSize: 12)),
      trailing: open == null
          ? null
          : IconButton(
              tooltip: 'Disconnect, its terminals go on',
              icon: const Icon(Icons.close, color: Colors.white54, size: 18),
              onPressed: () => widget.onClose(id)),
      onTap: () => widget.onPick(id, name),
    );
    return MediaQuery.removePadding(
        context: context, removeLeft: true, removeRight: true, child: tile);
  }
}
