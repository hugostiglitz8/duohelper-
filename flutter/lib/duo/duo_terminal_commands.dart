// DuoDesk: the terminal's list of commands. Some useful ones for the computer's
// system, and the ones the user saved. Picking one types it; it runs only when the
// user presses Return.

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/models/platform_model.dart';

const kDuoOptionCommands = 'duo-terminal-commands';

class DuoCommand {
  final String title, text;
  const DuoCommand(this.title, this.text);
}

/// Only ones that look and change nothing, except where the title says so.
List<DuoCommand> duoReadyCommands(String platform) => switch (platform) {
      kPeerPlatformWindows => const [
          DuoCommand('Free disk space', 'Get-PSDrive -PSProvider FileSystem'),
          DuoCommand('Graphics card', 'nvidia-smi'),
          DuoCommand('Busiest programs',
              'Get-Process | Sort-Object CPU -Descending | Select-Object -First 10'),
          DuoCommand('Network address', 'ipconfig'),
          DuoCommand('Files here', 'dir'),
        ],
      kPeerPlatformLinux => const [
          DuoCommand('Free disk space', 'df -h'),
          DuoCommand('Graphics card', 'nvidia-smi'),
          DuoCommand('Busiest programs (q to leave)', 'top'),
          DuoCommand('Memory', 'free -h'),
          DuoCommand('Services that failed', 'systemctl --failed'),
          DuoCommand('Files here', 'ls -la'),
        ],
      _ => const [
          DuoCommand('Free disk space', 'df -h /'),
          DuoCommand('Busiest programs (q to leave)', 'top -o cpu'),
          DuoCommand('How long it has been on', 'uptime'),
          DuoCommand('Keep the Mac awake for an hour', 'caffeinate -t 3600'),
          DuoCommand('Files here', 'ls -la'),
        ],
    };

List<DuoCommand> duoReadCommands(String saved) {
  try {
    return [
      for (final e in jsonDecode(saved) as List)
        DuoCommand(e['title'] as String, e['text'] as String)
    ];
  } catch (_) {
    return [];
  }
}

String duoWriteCommands(List<DuoCommand> all) => jsonEncode([
      for (final c in all) {'title': c.title, 'text': c.text}
    ]);

class DuoCommandList extends StatefulWidget {
  final String platform;
  final ValueChanged<String> onPick;
  const DuoCommandList(
      {super.key, required this.platform, required this.onPick});

  @override
  State<DuoCommandList> createState() => _DuoCommandListState();
}

class _DuoCommandListState extends State<DuoCommandList> {
  late final List<DuoCommand> _own =
      duoReadCommands(bind.mainGetLocalOption(key: kDuoOptionCommands));

  void _save() => bind.mainSetLocalOption(
      key: kDuoOptionCommands, value: duoWriteCommands(_own));

  Future<void> _add() async {
    final made = await showDialog<DuoCommand>(
        context: context, builder: (_) => const _NewCommand());
    if (made == null || !mounted) return;
    setState(() => _own.add(made));
    _save();
  }

  Widget _tile(DuoCommand c, {VoidCallback? remove}) => ListTile(
        dense: true,
        contentPadding: const EdgeInsets.only(left: 16, right: 4),
        title: Text(c.title,
            style: const TextStyle(color: Colors.white, fontSize: 15)),
        subtitle: c.title == c.text
            ? null
            : Text(c.text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white54, fontSize: 12)),
        trailing: remove == null
            ? null
            : IconButton(
                tooltip: 'Remove',
                icon: const Icon(Icons.remove_circle_outline,
                    color: Colors.white38, size: 20),
                onPressed: remove),
        onTap: () => widget.onPick(c.text),
      );

  @override
  Widget build(BuildContext context) => Material(
        color: Colors.transparent,
        child: ListView(padding: EdgeInsets.zero, shrinkWrap: true, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 4, 0),
            child: Row(children: [
              const Expanded(
                child: Text('Commands',
                    style: TextStyle(
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.w600)),
              ),
              IconButton(
                  tooltip: 'Add a command',
                  icon: const Icon(Icons.add, color: Colors.white),
                  onPressed: _add),
            ]),
          ),
          for (final c in _own)
            _tile(c, remove: () {
              setState(() => _own.remove(c));
              _save();
            }),
          for (final c in duoReadyCommands(widget.platform)) _tile(c),
        ]),
      );
}

class _NewCommand extends StatefulWidget {
  const _NewCommand();

  @override
  State<_NewCommand> createState() => _NewCommandState();
}

class _NewCommandState extends State<_NewCommand> {
  final _title = TextEditingController(), _text = TextEditingController();

  @override
  void dispose() {
    _title.dispose();
    _text.dispose();
    super.dispose();
  }

  void _done() {
    final text = _text.text.trim(), title = _title.text.trim();
    if (text.isEmpty) return;
    Navigator.pop(context, DuoCommand(title.isEmpty ? text : title, text));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('New command'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(
              controller: _text,
              autofocus: true,
              autocorrect: false,
              enableSuggestions: false,
              smartQuotesType: SmartQuotesType.disabled,
              smartDashesType: SmartDashesType.disabled,
              decoration: const InputDecoration(labelText: 'Command')),
          TextField(
              controller: _title,
              decoration: const InputDecoration(labelText: 'Name (optional)')),
        ]),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel')),
          TextButton(onPressed: _done, child: const Text('Save')),
        ],
      );
}
