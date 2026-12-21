import SwiftUI

@main
enum Launcher {
  static func main() {
    // Answered before the application exists, so they need no display.
    let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    if let output = CommandLineOptions.output(for: CommandLine.arguments, version: version) {
      print(output, terminator: "")
      return
    }
    // AppKit adds an Enter Full Screen item of its own to a menu called
    // View, which would sit beside the one Write's View menu already has.
    UserDefaults.standard.set(false, forKey: "NSFullScreenMenuItemEverywhere")
    // The first use of `shared` settles the application's class.
    _ = WriteApplication.shared
    WriteApp.main()
  }
}

/// The application, only so the About panel can carry one more line: the
/// About menu item asks the application itself, before any delegate.
final class WriteApplication: NSApplication {
  /// The standard About panel with "mac-native" on a line of its own
  /// between the name and the version.
  override func orderFrontStandardAboutPanel(_ sender: Any?) {
    let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "Write"
    orderFrontStandardAboutPanel(options: [.applicationName: name + "\nmac-native", .version: ""])
  }
}

/// The app's scenes: document windows are AppKit windows the window manager
/// opens, so the only scenes are Settings, which also carries the menu bar,
/// and the licenses.
struct WriteApp: App {
  @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

  var body: some Scene {
    Settings {
      SettingsView()
    }
    // Opened only on request, like the licenses below.
    .defaultLaunchBehavior(.suppressed)
    .restorationBehavior(.disabled)
    .commands { AppCommands() }
    // Opened only on request: not at launch, not from the last session, and
    // without the Window menu item SwiftUI would add.
    Window(L10n.licenses, id: LicensesView.windowID) { LicensesView() }
      .defaultSize(width: 520, height: 480)
      .defaultLaunchBehavior(.suppressed)
      .restorationBehavior(.disabled)
      .commandsRemoved()
  }
}
