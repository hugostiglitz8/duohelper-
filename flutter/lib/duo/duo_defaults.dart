// DuoDesk: the RustDesk server that a fresh install starts with, if the build
// has one (duo/server.sh). the owner's own builds do, those for others don't: there
// duo_server.dart asks.
//
// Only fills empty settings, so anything changed later in the app's
// Settings > ID/Relay Server screen is kept.

import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/duo/duo_pad.dart';

const kDuoServer = String.fromEnvironment('DUO_SERVER');
const kDuoServerKey = String.fromEnvironment('DUO_SERVER_KEY'); // the public one

Future<void> applyDuoServerDefaults() async {
  await duoPadAsk();
  if (kDuoServer.isEmpty) return;
  final current = await bind.mainGetOption(key: 'custom-rendezvous-server');
  if (current.trim().isNotEmpty) return;
  await bind.mainSetOption(key: 'custom-rendezvous-server', value: kDuoServer);
  await bind.mainSetOption(key: 'relay-server', value: kDuoServer);
  await bind.mainSetOption(key: 'key', value: kDuoServerKey);
}
