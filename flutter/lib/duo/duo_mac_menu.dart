// DuoDesk for Mac: "Settings…" in the menu bar opens the app's settings.
// The other end is in flutter/macos/Runner/AppDelegate.swift.

import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/desktop/pages/desktop_setting_page.dart';

const _channel = MethodChannel('duodesk/menu');

/// From the main window, which is where the settings are.
void listenToMacMenu() {
  if (!isMacOS) return;
  _channel.setMethodCallHandler((call) async {
    if (call.method != 'settings' || DesktopSettingPage.tabKeys.isEmpty) return;
    await windowOnTop(null);
    DesktopSettingPage.switch2page(DesktopSettingPage.tabKeys.first);
  });
}
