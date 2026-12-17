import AppKit
import Observation
import SwiftUI
import UniformTypeIdentifiers

/// One document's window: its sheets and panels, with `Document` as the
/// document behind them.
@Observable
final class DocumentWindowController: NSObject, NSWindowDelegate {
  /// What the unsaved-changes sheet was asked for.
  private enum Pending {
    case none, close
    case open(URL)
  }

  let document = Document()
  let window: NSWindow
  let scrollView = NSScrollView()
  let textView: EditorTextView
  let findBar = FindBarModel()

  private(set) var isFullScreen = false
  /// How many sheets and panels wait on the writer. Commands are off while
  /// any does: the menu bar matches its keys before a sheet would see them.
  private(set) var waitingCount = 0
  var commandsEnabled: Bool { waitingCount == 0 }

  @ObservationIgnored private weak var manager: WindowManager?
  @ObservationIgnored private var pending = Pending.none
  /// Only a save chosen in the sheet carries out the pending close or open,
  /// never an auto-save that lands meanwhile.
  @ObservationIgnored private var isAwaitingPendingSave = false
  @ObservationIgnored private var isCloseConfirmed = false
  @ObservationIgnored private var unsavedAlert: NSAlert?
  @ObservationIgnored private var changeAlert: NSAlert?
  @ObservationIgnored private var changeAlertIsForRemoval = false
  /// An outside change reported while another question was open, and
  /// whether it was a removal.
  @ObservationIgnored private var deferredChangeIsRemoval: Bool?
  @ObservationIgnored private var settingsObserver: NSObjectProtocol?

  init(manager: WindowManager) {
    self.manager = manager
    window = DocumentWindow(
      contentRect: NSRect(x: 0, y: 0, width: 1280, height: 820),
      styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: true)
    textView = EditorTextView(document: document)
    super.init()

    window.isReleasedWhenClosed = false
    window.isRestorable = false
    window.tabbingMode = .disallowed
    window.contentMinSize = NSSize(width: 720, height: 520)
    // The window around the editor takes the page's colour, title bar and all.
    window.titlebarAppearsTransparent = true
    window.titlebarSeparatorStyle = .none
    window.delegate = self

    scrollView.hasVerticalScroller = true
    scrollView.hasHorizontalScroller = false
    scrollView.drawsBackground = true
    scrollView.documentView = textView
    textView.attach(to: scrollView)
    findBar.editor = textView
    textView.onEdited = { [weak self] in self?.findBar.documentChanged() }
    textView.onViewChanged = { [weak self] in self?.findBar.updateHighlights() }

    document.onTitleChanged = { [weak self] in self?.updateTitle() }
    document.onSavePanelRequested = { [weak self] in self?.showSavePanel(suggestedURL: $0) }
    document.onExternalChange = { [weak self] deleted, _ in self?.askAboutExternalChange(deleted: deleted) }
    // A failed save leaves the document as it was, so the close or open it
    // was for is off; a later save must not carry it out.
    document.onSaveFailed = { [weak self] in self?.cancelPending() }
    document.onSaveSucceeded = { [weak self] in
      guard let self else { return }
      let confirmed = self.isAwaitingPendingSave
      self.isAwaitingPendingSave = false
      if confirmed { self.completePending() }
    }
    settingsObserver = NotificationCenter.default.addObserver(
      forName: EditorSettings.didChange, object: nil, queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated { self?.applyTheme() }
    }

    window.contentView = NSHostingView(rootView: DocumentView(controller: self))
    window.initialFirstResponder = textView
    applyTheme()
    // A draft a window that did not close left behind comes back here.
    document.restoreRecovery()
    updateTitle()
  }

  /// The window is gone: lets go of what would keep it alive.
  func tearDown() {
    if let settingsObserver { NotificationCenter.default.removeObserver(settingsObserver) }
    window.delegate = nil
    window.contentView = nil
  }

  private func applyTheme() {
    window.backgroundColor = EditorSettings.shared.theme.background
    scrollView.backgroundColor = EditorSettings.shared.theme.background
  }

  /// macOS shows unsaved changes as the dot in the close button, and a
  /// saved document's icon beside its name.
  private func updateTitle() {
    window.title = document.fileName
    window.isDocumentEdited = document.isModified
    window.representedURL = document.fileURL
  }

  func focusEditor() {
    window.makeFirstResponder(textView)
  }

  // MARK: - Waiting on the writer

  private func beginWaiting() { waitingCount += 1 }

  /// An outside change that came meanwhile is asked about next, once the
  /// answer has been carried out.
  private func endWaiting() {
    waitingCount = max(0, waitingCount - 1)
    guard waitingCount == 0, deferredChangeIsRemoval != nil else { return }
    DispatchQueue.main.async { [weak self] in
      guard let self, self.waitingCount == 0, let removal = self.deferredChangeIsRemoval, self.window.isVisible
      else { return }
      self.deferredChangeIsRemoval = nil
      self.askAboutExternalChange(deleted: removal)
    }
  }

  // MARK: - Closing

  func windowShouldClose(_ sender: NSWindow) -> Bool { canCloseNow() }

  /// True when the window may close at once. Otherwise the writer is asked,
  /// or is already answering another question, which comes first: a close
  /// now would stack a second sheet on it.
  private func canCloseNow() -> Bool {
    if !isCloseConfirmed && waitingCount > 0 && unsavedAlert == nil {
      DispatchQueue.main.async { [weak self] in
        guard let self else { return }
        self.manager?.closeCancelled(self)
      }
      return false
    }
    if isCloseConfirmed || !document.isModified { return true }
    pending = .close
    askAboutUnsavedChanges()
    return false
  }

  /// Closes the window unless the writer has to answer first.
  func closeIfPossible() -> Bool {
    guard canCloseNow() else { return false }
    window.close()
    return true
  }

  func windowWillClose(_ notification: Notification) {
    manager?.windowClosed(self)
  }

  func windowDidBecomeKey(_ notification: Notification) {
    manager?.windowActivated(self)
  }

  func windowDidMove(_ notification: Notification) { manager?.windowMovedOrResized(self) }

  /// A drag reports every size on its way; only where it ends is kept.
  func windowDidResize(_ notification: Notification) {
    if !window.inLiveResize { manager?.windowMovedOrResized(self) }
  }

  func windowDidEndLiveResize(_ notification: Notification) { manager?.windowMovedOrResized(self) }

  func windowDidEnterFullScreen(_ notification: Notification) { isFullScreen = true }
  func windowDidExitFullScreen(_ notification: Notification) { isFullScreen = false }

  // MARK: - Unsaved changes

  /// Opens a file here, asking first about unsaved changes.
  func requestOpen(_ url: URL) {
    guard document.isModified else {
      document.open(url)
      focusEditor()
      return
    }
    pending = .open(url)
    askAboutUnsavedChanges()
  }

  private func askAboutUnsavedChanges() {
    guard unsavedAlert == nil else { return }
    let alert = NSAlert()
    alert.messageText = L10n.saveChangesQuestion(document.fileName)
    alert.informativeText = L10n.changesWillBeLost
    alert.addButton(withTitle: L10n.save)
    alert.addButton(withTitle: L10n.cancel).keyEquivalent = "\u{1b}"
    // Every Mac app answers Don't Save with Cmd+D.
    let dontSave = alert.addButton(withTitle: L10n.dontSave)
    dontSave.keyEquivalent = "d"
    dontSave.keyEquivalentModifierMask = .command
    unsavedAlert = alert
    // Discard must still mean discard, so nothing is auto-saved while the
    // writer decides.
    document.holdAutoSave(true)
    beginWaiting()
    alert.beginSheetModal(for: window) { [weak self] response in
      MainActor.assumeIsolated { self?.unsavedChangesAnswered(response) }
    }
  }

  private func unsavedChangesAnswered(_ response: NSApplication.ModalResponse) {
    unsavedAlert = nil
    endWaiting()
    switch response {
    case .alertThirdButtonReturn:
      document.discardRecovery()
      // A window that closes takes its document with it; anything else the
      // sheet was for goes on with auto-save as before.
      var isClosing = false
      if case .close = pending { isClosing = true }
      completePending()
      if !isClosing { document.holdAutoSave(false) }
    case .alertFirstButtonReturn:
      document.holdAutoSave(false)
      isAwaitingPendingSave = true
      document.save()
    default:
      document.holdAutoSave(false)
      cancelPending()
    }
  }

  private func completePending() {
    let action = pending
    pending = .none
    switch action {
    case .none:
      break
    case .close:
      isCloseConfirmed = true
      window.close()
    case .open(let url):
      document.open(url)
      focusEditor()
    }
  }

  private func cancelPending() {
    let action = pending
    pending = .none
    isAwaitingPendingSave = false
    if case .close = action { manager?.closeCancelled(self) }
  }

  // MARK: - Panels

  /// Open is a panel of its own, as in other Mac apps; Save As is a sheet
  /// on the window it saves.
  func showOpenPanel() {
    let panel = NSOpenPanel()
    panel.title = L10n.openFile
    panel.canChooseFiles = true
    panel.canChooseDirectories = false
    panel.allowsMultipleSelection = false
    beginWaiting()
    panel.begin { [weak self] response in
      MainActor.assumeIsolated {
        self?.endWaiting()
        if response == .OK, let url = panel.url { self?.requestOpen(url) }
      }
    }
  }

  private func showSavePanel(suggestedURL: URL) {
    let panel = NSSavePanel()
    panel.title = L10n.saveFile
    panel.directoryURL = suggestedURL.deletingLastPathComponent()
    panel.nameFieldStringValue = suggestedURL.lastPathComponent
    if let markdown = UTType(filenameExtension: "md") { panel.allowedContentTypes = [markdown] }
    panel.allowsOtherFileTypes = true
    beginWaiting()
    panel.beginSheetModal(for: window) { [weak self] response in
      MainActor.assumeIsolated {
        guard let self else { return }
        self.endWaiting()
        if response == .OK, let url = panel.url {
          self.document.saveAs(url)
        } else {
          self.cancelPending()
        }
      }
    }
  }

  // MARK: - Outside changes

  private func externalChangeDescription(deleted: Bool) -> String {
    if deleted { return L10n.removedOutside }
    return document.isModified ? L10n.changedOutsideDiscards : L10n.changedOutside
  }

  private func askAboutExternalChange(deleted: Bool) {
    // What is unsaved now, not when the change was noticed: the Open panel
    // lets the writer type while a change waits for it to close.
    let locallyModified = document.isModified
    // The file can come back, or go again, while the writer decides, and
    // the sheet asks about it as it is now.
    if let changeAlert {
      if changeAlertIsForRemoval == deleted {
        changeAlert.informativeText = externalChangeDescription(deleted: deleted)
      } else {
        deferredChangeIsRemoval = deleted
        window.endSheet(changeAlert.window, returnCode: .abort)
      }
      return
    }
    guard waitingCount == 0 else {
      deferredChangeIsRemoval = deleted
      return
    }
    // With nothing unsaved there is nothing to lose, so the window follows
    // the file without asking, as Mac apps do.
    if !deleted && !locallyModified {
      reloadKeepingPlace()
      return
    }

    let alert = NSAlert()
    alert.messageText = deleted ? L10n.fileRemoved : L10n.fileChanged
    alert.informativeText = externalChangeDescription(deleted: deleted)
    // There is nothing to reload from a removed file, so Reload goes while
    // it is gone. Return keeps the writer's text whenever it holds something
    // the file does not.
    var reloadResponse: NSApplication.ModalResponse?
    if deleted {
      alert.addButton(withTitle: L10n.keepMine)
    } else if locallyModified {
      alert.addButton(withTitle: L10n.keepMine)
      alert.addButton(withTitle: L10n.reload)
      reloadResponse = .alertSecondButtonReturn
    } else {
      alert.addButton(withTitle: L10n.reload)
      alert.addButton(withTitle: L10n.keepMine)
      reloadResponse = .alertFirstButtonReturn
    }
    changeAlert = alert
    changeAlertIsForRemoval = deleted
    beginWaiting()
    alert.beginSheetModal(for: window) { [weak self] response in
      MainActor.assumeIsolated {
        guard let self else { return }
        self.changeAlert = nil
        if response == .abort {
          // The file changed state under the sheet; `endWaiting` asks again.
        } else if response == reloadResponse {
          self.reloadKeepingPlace()
        } else {
          self.document.keepExternalVersion()
        }
        self.endWaiting()
      }
    }
  }

  /// The caret and the view stay where the writer was; only opening a file
  /// starts at the top.
  private func reloadKeepingPlace() {
    let caret = textView.selectedRange().location
    let scrolled = scrollView.contentView.bounds.origin
    document.reloadFromDisk()
    textView.setSelectedRange(NSRange(location: min(caret, document.storage.length), length: 0))
    textView.scroll(scrolled)
  }

  // MARK: - Assistants

  /// Pastes the selected text, or the whole document with nothing selected,
  /// into the assistant's message box.
  func paste(into app: AssistantApp) {
    let selection = textView.selectedRange()
    let text = selection.length > 0 ? document.text.substring(with: selection) : document.storage.string
    guard !text.isEmpty else { return }
    app.paste(text) { [weak self] outcome in
      switch outcome {
      case .pasted: break
      case .copied: self?.document.setStatus(L10n.copied)
      case .notInstalled: self?.document.setStatus(L10n.notInstalled(app.name))
      }
    }
  }

  // MARK: - Printing

  /// Prints the rendered document in the writing font, at the editor's size.
  func printDocument() {
    let rendered = MarkdownRenderer.render(document.storage.string)
    let font = document.styler.regularFont
    let page = MarkdownRenderer.page(
      rendered, fontFamily: font.familyName ?? "Menlo", pointSize: Double(font.pointSize))
    guard let data = page.data(using: .utf8),
      let text = NSAttributedString(
        html: data, options: [.characterEncoding: String.Encoding.utf8.rawValue], documentAttributes: nil)
    else { return }

    let printInfo = NSPrintInfo.shared.copy() as? NSPrintInfo ?? NSPrintInfo.shared
    printInfo.isVerticallyCentered = false
    printInfo.horizontalPagination = .fit
    printInfo.verticalPagination = .automatic
    let width = printInfo.paperSize.width - printInfo.leftMargin - printInfo.rightMargin
    let printed = NSTextView(frame: NSRect(x: 0, y: 0, width: width, height: 100))
    printed.textStorage?.setAttributedString(text)
    printed.sizeToFit()
    let operation = NSPrintOperation(view: printed, printInfo: printInfo)
    operation.jobTitle = L10n.printTitle(document.fileName)
    operation.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
  }
}

/// A document window that stays under the pointer as it is dragged to
/// another display. With a transparent title bar, AppKit answers the first
/// move onto the other display by placing the window there itself, from the
/// frame it last knew, which throws the window a display's width away in
/// the middle of the drag. The window server already has the window where
/// the pointer took it, so AppKit is given that frame instead.
final class DocumentWindow: NSWindow {
  override func setFrame(_ frameRect: NSRect, display displayFlag: Bool, animate animateFlag: Bool) {
    // AppKit animates a frame of its own choosing with the button down only
    // here: zooming from the title bar waits for the button to come up.
    guard NSEvent.pressedMouseButtons & 1 != 0, let dragged = frameOnWindowServer else {
      super.setFrame(frameRect, display: displayFlag, animate: animateFlag)
      return
    }
    super.setFrame(dragged, display: displayFlag)
  }

  /// Where the window server has the window, in AppKit's coordinates, whose
  /// origin is the lower left of the first screen.
  private var frameOnWindowServer: NSRect? {
    guard windowNumber > 0, let firstScreen = NSScreen.screens.first,
      let windows = CGWindowListCopyWindowInfo(.optionIncludingWindow, CGWindowID(windowNumber)) as? [[CFString: Any]],
      let bounds = windows.first?[kCGWindowBounds] as? NSDictionary,
      let rect = CGRect(dictionaryRepresentation: bounds)
    else { return nil }
    return NSRect(x: rect.minX, y: firstScreen.frame.maxY - rect.maxY, width: rect.width, height: rect.height)
  }
}
