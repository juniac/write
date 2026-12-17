import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
  private var extraKeyMonitor: Any?

  /// Under the unit tests the app is only a host: it opens no window and
  /// claims no recovery draft.
  private var isHostingTests: Bool {
    ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
  }

  func applicationDidFinishLaunching(_ notification: Notification) {
    guard !isHostingTests else { return }
    WindowManager.shared.openStartupWindows()
    if let file = CommandLineOptions.file(in: CommandLine.arguments) {
      WindowManager.shared.openFile(file)
    }
    extraKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
      self?.runExtraKey(event) == true ? nil : event
    }
    AppUpdater.shared.start()
    hideEmptyMenus()
    NotificationCenter.default.addObserver(forName: NSMenu.didAddItemNotification, object: nil, queue: .main) {
      [weak self] _ in
      MainActor.assumeIsolated { self?.hideEmptyMenus() }
    }
  }

  /// Files opened from Finder or `open` arrive here, not as arguments.
  func application(_ application: NSApplication, open urls: [URL]) {
    urls.forEach(WindowManager.shared.openFile)
  }

  /// The Dock icon was clicked.
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
    WindowManager.shared.reopen()
    return true
  }

  /// Every window with unsaved changes is asked before the app quits, one
  /// at a time from the front. A window that stays open has a question to
  /// answer, and the quit waits for it.
  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    WindowManager.shared.closeAllWindows() ? .terminateNow : .terminateCancel
  }

  /// A Mac app keeps running with every window closed, until it is quit.
  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

  func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }

  /// SwiftUI keeps a Format and a Help menu in the menu bar even with
  /// nothing in them. They are hidden rather than removed, as SwiftUI puts
  /// back a menu it finds missing.
  private func hideEmptyMenus() {
    for item in NSApp.mainMenu?.items ?? [] where item.submenu?.items.isEmpty == true && !item.isHidden {
      item.isHidden = true
    }
  }

  /// Keys that run a command besides the one its menu item shows. Cmd++ is
  /// the only way to Bigger on a layout that puts + on its own key, and
  /// Shift+Cmd+= is how the others type it. Each stands down once its
  /// command's key changed or a command took the key.
  private func runExtraKey(_ event: NSEvent) -> Bool {
    let windows = WindowManager.shared
    let store = ShortcutStore.shared
    guard let active = windows.active, NSApp.keyWindow === active.window, active.commandsEnabled,
      let shortcut = Shortcut(event: event), store.command(for: shortcut) == nil
    else { return false }
    func keepsDefault(_ command: Command) -> Bool { store.shortcut(for: command) == command.defaultShortcut }

    if shortcut == Shortcut("=", [.command, .shift]) || shortcut == Shortcut("+", .command), keepsDefault(.bigger) {
      EditorSettings.shared.increaseTextSize()
      return true
    }
    if shortcut == Shortcut("y", .command), keepsDefault(.redo) {
      NSApp.sendAction(Selector(("redo:")), to: nil, from: nil)
      return true
    }
    if shortcut == Shortcut("g", .command), active.findBar.isOpen {
      active.findBar.step(1)
      return true
    }
    return false
  }
}
