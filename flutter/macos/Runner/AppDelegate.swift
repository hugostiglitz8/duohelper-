import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
    var launched = false;

    /// DuoDesk: the menu's settings item, which RustDesk leaves without a use.
    /// flutter/lib/duo/duo_mac_menu.dart opens them.
    static var duoMenu: FlutterMethodChannel?
    @IBAction func duoOpenSettings(_ sender: Any?) {
        AppDelegate.duoMenu?.invokeMethod("settings", arguments: nil)
    }

  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
      dummy_method_to_enforce_bundling()
    // https://github.com/leanflutter/window_manager/issues/214
    return false
  }
    
    override func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool {
        if (launched) {
            handle_applicationShouldOpenUntitledFile();
        }
        return true
    }
    
    override func applicationDidFinishLaunching(_ aNotification: Notification) {
        launched = true;
        NSApplication.shared.activate(ignoringOtherApps: true);
    }
}
