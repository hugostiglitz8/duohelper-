// DuoDesk: a sheet from below with its name and an X that stays in sight
// however long it is. One nearly as high as the phone left hardly anything
// beside it to tap, and couldn't be closed (the owner, 2026-12-28).

import 'package:flutter/material.dart';

class DuoSheet extends StatelessWidget {
  final String title;
  final Widget child;
  const DuoSheet({super.key, required this.title, required this.child});

  @override
  Widget build(BuildContext context) => ConstrainedBox(
        constraints:
            BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.9),
        child: SafeArea(
          top: false,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 14, 6),
              child: Row(children: [
                Expanded(
                  child: Text(title,
                      style: const TextStyle(
                          color: Colors.white,
                          fontSize: 22,
                          fontWeight: FontWeight.w600)),
                ),
                IconButton(
                  tooltip: 'Close',
                  style: IconButton.styleFrom(
                      backgroundColor: Colors.white12,
                      fixedSize: const Size(44, 44)),
                  icon: const Icon(Icons.close, color: Colors.white, size: 24),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ]),
            ),
            Flexible(
              child: SingleChildScrollView(
                  padding: const EdgeInsets.only(bottom: 16), child: child),
            ),
          ]),
        ),
      );
}

Future<void> showDuoSheet(BuildContext context, String title, Widget child) =>
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF1C1C1E),
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
      builder: (_) => DuoSheet(title: title, child: child),
    );
