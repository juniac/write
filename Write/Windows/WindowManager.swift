import AppKit
import Observation

/// Runs every Write window in this one process. Each window has a document
/// of its own, with its file watcher, auto-save, and recovery slot, while
/// the text size and font are one preference all windows share.
@Observable
final class WindowManager {
  static let shared = WindowManager()

  /// How far each new window steps down and to the right of the front one,
  /// as macOS cascades document windows.
  private static let cascadeStep: CGFloat = 22
  private static let frameKey = "window.frame"
  private static let zoomedKey = "window.zoomed"

  /// The windows still open, the most recently active first.
  private(set) var controllers: [DocumentWindowController] = []
  /// The window whose unsaved changes a quit is waiting on.
  @ObservationIgnored private weak var quitWaitingOn: DocumentWindowController?

  var active: DocumentWindowController? { controllers.first }
  var commandsEnabled: Bool { active?.commandsEnabled ?? true }

  @discardableResult
  func newWindow() -> DocumentWindowController {
    let controller = DocumentWindowController(manager: self)
    // The first window opens where the last one closed; the rest step out
    // from the front window, so a new one does not hide another.
    let zoomed = place(controller.window, steppingFrom: active?.window)
    controllers.insert(controller, at: 0)
    controller.window.makeKeyAndOrderFront(nil)
    if zoomed { controller.window.zoom(nil) }
    return controller
  }

  /// The first windows at launch: one for each draft a crash left behind,
  /// or a blank one.
  func openStartupWindows() {
    if controllers.isEmpty { newWindow() }
    // Each window claims one draft as it opens, so a crash that left several
    // windows unsaved brings all of them back.
    for _ in 0..<RecoverySlot.unclaimedDraftCount() { newWindow() }
  }

  /// Two names for one file compare equal once links and relative parts are
  /// resolved.
  private func fileKey(_ url: URL?) -> String? {
    guard let url, url.isFileURL else { return nil }
    return url.resolvingSymlinksInPath().standardizedFileURL.path
  }

  /// A file from Finder, `open`, or the command line comes forward in the
  /// window that has it, fills an untouched blank window, or opens a window
  /// of its own.
  func openFile(_ url: URL) {
    let key = fileKey(url)
    var target = controllers.first { key != nil && fileKey($0.document.fileURL) == key }
    if target == nil {
      let controller = controllers.first { $0.document.isUntouched } ?? newWindow()
      controller.document.openOrStartFile(url)
      target = controller
    }
    if let target { bringForward(target) }
  }

  /// With no window to ask from, Open is a panel on its own.
  func showOpenPanel() {
    if let active {
      active.showOpenPanel()
      return
    }
    let panel = NSOpenPanel()
    panel.title = L10n.openFile
    panel.allowsMultipleSelection = false
    panel.begin { [weak self] response in
      MainActor.assumeIsolated {
        if response == .OK, let url = panel.url { self?.openFile(url) }
      }
    }
  }

  private func bringForward(_ controller: DocumentWindowController) {
    if controller.window.isMiniaturized { controller.window.deminiaturize(nil) }
    controller.window.makeKeyAndOrderFront(nil)
    NSApp.activate()
  }

  /// Asks every window with unsaved changes before any window closes. False
  /// while a window waits for an answer; the quit is retried once it closes,
  /// and called off if the writer cancels.
  func closeAllWindows() -> Bool {
    quitWaitingOn = nil
    // Every question comes before any window closes, so cancelling one
    // leaves the windows nobody was asked about open. The front window asks
    // first.
    for controller in controllers where controller.document.isModified {
      bringForward(controller)
      if !controller.closeIfPossible() {
        quitWaitingOn = controller
        return false
      }
    }
    // The front window closes last, so its place is the one remembered.
    for controller in controllers.reversed() where !controller.closeIfPossible() {
      quitWaitingOn = controller
      return false
    }
    return true
  }

  /// With every window closed, the Dock icon opens a new one. A minimized
  /// window is still open, and macOS brings it back itself.
  func reopen() {
    if controllers.isEmpty { newWindow() }
  }

  func windowActivated(_ controller: DocumentWindowController) {
    guard let index = controllers.firstIndex(where: { $0 === controller }), index > 0 else { return }
    controllers.move(fromOffsets: IndexSet(integer: index), toOffset: 0)
  }

  /// A quit waiting on this window's answer is off once the writer cancels.
  func closeCancelled(_ controller: DocumentWindowController) {
    if quitWaitingOn === controller { quitWaitingOn = nil }
  }

  /// The front window moved or changed size. Its place is kept right away,
  /// not only when it closes, so it survives a quit that closes nothing: a
  /// crash, a forced quit, or a stop from Xcode.
  func windowMovedOrResized(_ controller: DocumentWindowController) {
    if controller === active && controller.window.isVisible { rememberPlace(of: controller.window) }
  }

  private func rememberPlace(of window: NSWindow) {
    guard !window.styleMask.contains(.fullScreen) else { return }
    if !window.isZoomed { UserDefaults.standard.set(NSStringFromRect(window.frame), forKey: WindowManager.frameKey) }
    UserDefaults.standard.set(window.isZoomed, forKey: WindowManager.zoomedKey)
  }

  func windowClosed(_ controller: DocumentWindowController) {
    guard let index = controllers.firstIndex(where: { $0 === controller }) else { return }
    controllers.remove(at: index)
    // The last window to close says where the next launch opens. A
    // full-screen window's size is the screen's, not one to come back to.
    if controllers.isEmpty { rememberPlace(of: controller.window) }
    let resumesQuit = controller === quitWaitingOn
    if resumesQuit { quitWaitingOn = nil }
    // The window is still coming down, so its document waits until it is gone.
    DispatchQueue.main.async {
      controller.tearDown()
      // The writer answered this window's question, so the quit carries on
      // to the next window.
      if resumesQuit { NSApp.terminate(nil) }
    }
  }

  // MARK: - Placing windows

  /// Puts the window where it opens and says whether it opens zoomed.
  private func place(_ window: NSWindow, steppingFrom front: NSWindow?) -> Bool {
    // A full-screen or zoomed window has no place of its own to step from.
    guard let front, !front.styleMask.contains(.fullScreen), !front.isZoomed else {
      if let saved = UserDefaults.standard.string(forKey: WindowManager.frameKey) {
        let frame = NSRectFromString(saved)
        if frame.width > 0 && frame.height > 0 {
          window.setFrame(frame, display: false)
          return UserDefaults.standard.bool(forKey: WindowManager.zoomedKey)
        }
      }
      window.center()
      return UserDefaults.standard.bool(forKey: WindowManager.zoomedKey)
    }

    let available = front.screen?.visibleFrame ?? .zero
    func isTaken(_ topLeft: NSPoint) -> Bool {
      controllers.contains { NSPoint(x: $0.window.frame.minX, y: $0.window.frame.maxY) == topLeft }
    }
    // Step on past a window already sitting there. Past the screen's lower
    // right corner, start again from its upper left.
    var frame = front.frame
    for _ in 0...controllers.count {
      frame.origin.x += WindowManager.cascadeStep
      frame.origin.y -= WindowManager.cascadeStep
      if !available.isEmpty && (frame.maxX > available.maxX || frame.minY < available.minY) {
        frame.origin = NSPoint(x: available.minX, y: available.maxY - frame.height)
      }
      if !isTaken(NSPoint(x: frame.minX, y: frame.maxY)) { break }
    }
    window.setFrame(frame, display: false)
    return false
  }
}
