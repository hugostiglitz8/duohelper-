// DuoDesk: one device at a time (the owner, 2026-12-27). The newest device takes
// over; the one before ends its session, says who took over and offers to take
// back.
//
// RustDesk itself lets several in, and they share one mouse. So DuoDisplay on the
// Mac keeps count (OneDevice.swift). Every app has a link to it inside its
// session anyway, and says there who it is:
//
//   app -> DuoDisplay  {"duo":1,..,"device":{"id":"..","name":"iPhone"},"takes":true}
//   DuoDisplay -> app  {"type":"taken","by":"Robins MacBook Pro"}
//
// "takes": someone just started this session. A link that only comes back after a
// network hiccup, or after the phone was in a pocket, doesn't say it, and is told
// "taken" if another device is there by now. HiFi's question and the UI preview
// don't say who they are and so don't count. An older DuoDesk or stock RustDesk
// knows nothing of this and just stays connected.

import 'dart:io';

import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/desktop/widgets/tabbar_widget.dart';
import 'package:flutter_hbb/duo/duo_pad.dart';
import 'package:flutter_hbb/duo/duo_remote.dart';
import 'package:flutter_hbb/main.dart' show kWindowId;
import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/utils/multi_window_manager.dart';
import 'package:get/get.dart';
import 'package:uuid/uuid.dart';

typedef DuoDevice = ({String id, String name});

const _kDevice = 'duo-device';

/// A Mac's or PC's network name, as a person would say it.
String duoDeviceName(String host) {
  final name = host
      .replaceFirst(RegExp(r'\.(local|home|lan)$', caseSensitive: false), '')
      .replaceAll('-', ' ')
      .trim();
  return name.isEmpty ? 'Another computer' : name;
}

/// This device. iOS doesn't tell apps what the owner called the phone.
DuoDevice duoThisDevice() {
  var id = bind.mainGetLocalOption(key: _kDevice);
  if (id.isEmpty) {
    id = const Uuid().v4();
    bind.mainSetLocalOption(key: _kDevice, value: id);
  }
  return (id: id, name: isIOS ? duoDeviceWord : duoDeviceName(Platform.localHostname));
}

/// One session's side of it.
class DuoTurn {
  final DuoDevice device;
  DuoTurn(this.device);

  bool _takes = true;

  /// For the first line to DuoDisplay.
  Map<String, dynamic> get hello => {
        'device': {'id': device.id, 'name': device.name},
        if (_takes) 'takes': true,
      };

  /// DuoDisplay has heard us: from now on we only come back.
  void heard() => _takes = false;
}

// ---------------------------------------------------------------- the phone

/// Our session is over: back to the main screen, and there [DuoTakenPage].
/// [remote]: it was the remote without a picture.
Future<void> duoPhoneTaken(String by, FFI ffi,
    {required String id, bool remote = false}) async {
  final computer = ffi.ffiModel.pi.hostname;
  closeConnection();
  await duoLastSessionClosed();
  final home = globalKey.currentContext;
  if (home == null || !home.mounted) return;
  Navigator.of(home).push(MaterialPageRoute(
      fullscreenDialog: true,
      builder: (page) => DuoTakenPage(
          by: by,
          computer: computer,
          onDone: () => Navigator.of(page).pop(),
          onBack: () {
            Navigator.of(page).pop();
            remote ? duoOpenRemote(home, id) : connect(home, id);
          })));
}

String duoTakenTitle(String by) => '$by took over';

String duoTakenText(String computer) =>
    'Only one device at a time can use ${computer.isEmpty ? 'this computer' : computer}.';

class DuoTakenPage extends StatelessWidget {
  final String by, computer;
  final VoidCallback onBack, onDone;
  const DuoTakenPage(
      {super.key,
      required this.by,
      required this.computer,
      required this.onBack,
      required this.onDone});

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Colors.black,
        body: SafeArea(
          child: LayoutBuilder(builder: (_, box) {
            // A phone on its side: the buttons beside each other.
            final low = box.maxHeight < 420;
            final buttons = [
              _button('Take back', onBack, const Color(0xFF0A84FF)),
              SizedBox(width: 12, height: low ? 0 : 10),
              _button('Done', onDone, const Color(0xFF2C2C2E)),
            ];
            return Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 340),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    const Icon(Icons.devices, size: 52, color: Colors.white70),
                    const SizedBox(height: 18),
                    Text(duoTakenTitle(by),
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                            color: Colors.white,
                            fontSize: 22,
                            fontWeight: FontWeight.w600)),
                    const SizedBox(height: 8),
                    Text(duoTakenText(computer),
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                            color: Colors.white70, fontSize: 16)),
                    const SizedBox(height: 28),
                    if (low)
                      Row(children: [
                        Expanded(child: buttons[0]),
                        buttons[1],
                        Expanded(child: buttons[2])
                      ])
                    else
                      ...buttons,
                  ]),
                ),
              ),
            );
          }),
        ),
      );

  Widget _button(String label, VoidCallback onPressed, Color color) => SizedBox(
        width: double.infinity,
        height: 50,
        child: FilledButton(
            style: FilledButton.styleFrom(
                backgroundColor: color,
                foregroundColor: Colors.white,
                shape: const StadiumBorder()),
            onPressed: onPressed,
            child: Text(label, style: const TextStyle(fontSize: 17))),
      );
}

// ---------------------------------------------------------------- a computer

/// The session in this tab ends, the tab stays and says so.
Future<void> duoComputerTaken(String by, FFI ffi) async {
  final id = ffi.id, computer = ffi.ffiModel.pi.hostname;
  final dialogs = ffi.dialogManager;
  await bind.sessionClose(sessionId: ffi.sessionId);
  dialogs.dismissAll();
  void close() {
    dialogs.dismissAll();
    closeConnection(id: id);
  }

  dialogs.show(
      (setState, _, context) => CustomAlertDialog(
            title: Text(duoTakenTitle(by)),
            content: Text(duoTakenText(computer)),
            actions: [
              dialogButton('Close', onPressed: close, isOutline: true),
              dialogButton('Take back', onPressed: () {
                close();
                _openAgain(id);
              }),
            ],
            onCancel: close,
          ),
      tag: '${ffi.sessionId}-duo-taken');
}

/// As from the main window. That looks for a tab with this computer first, and a
/// window hides itself with its last tab: so both have to be gone.
Future<void> _openAgain(String id) async {
  final tabs = Get.find<DesktopTabController>();
  final window = WindowController.fromWindowId(kWindowId!);
  bool there() => tabs.state.value.tabs.any((t) => t.key == id);
  for (var i = 0; i < 30; i++) {
    await Future.delayed(const Duration(milliseconds: 100));
    if (there()) continue;
    if (tabs.state.value.tabs.isNotEmpty || await window.isHidden()) break;
  }
  await rustDeskWinManager.call(WindowType.Main, kWindowConnect, {
    'id': id,
    'isFileTransfer': false,
    'isViewCamera': false,
    'isTerminal': false,
    'isTcpTunneling': false,
    'isRDP': false,
    'forceRelay': false,
  });
}
