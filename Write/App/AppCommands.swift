import AppKit
import SwiftUI

/// A menu item for a command, with the key Settings gives it. Commands that
/// act on a document are off without one, and all but the window's own are
/// off while a sheet or panel waits on the writer: the menu bar matches its
/// keys before the sheet would see them. A view of its own, so the item
/// follows the shortcuts and the windows as they change.
private struct CommandItem: View {
  let command: Command
  var title: String?
  var needsDocument = true
  var held = true
  let action: (DocumentWindowController?) -> Void

  init(
    _ command: Command, title: String? = nil, needsDocument: Bool = true, held: Bool = true,
    action: @escaping (DocumentWindowController?) -> Void
  ) {
    self.command = command
    self.title = title
    self.needsDocument = needsDocument
    self.held = held
    self.action = action
  }

  var body: some View {
    let windows = WindowManager.shared
    Button(title ?? command.title) { action(windows.active) }
      .keyboardShortcut(ShortcutStore.shared.shortcut(for: command)?.keyboardShortcut)
      .disabled((needsDocument && windows.active == nil) || (held && !windows.commandsEnabled))
  }
}

private struct FullScreenItem: View {
  var body: some View {
    let isFullScreen = WindowManager.shared.active?.isFullScreen == true
    CommandItem(.fullScreen, title: isFullScreen ? L10n.exitFullScreen : L10n.enterFullScreen) {
      $0?.window.toggleFullScreen(nil)
    }
  }
}

/// The font is a family only: the size is Bigger and Smaller's, and bold
/// and italic are the Markdown's.
private struct FontPicker: View {
  var body: some View {
    let settings = EditorSettings.shared
    Picker(L10n.font, selection: Binding(get: { settings.fontName }, set: { settings.setFont(named: $0) })) {
      // A font picked in Settings from outside the short list still shows.
      let names = EditorSettings.availableFontNames
      ForEach(names.contains(settings.fontName) ? names : names + [settings.fontName], id: \.self) {
        Text($0).tag($0)
      }
    }
  }
}

/// The files opened last, each opened as Open would open it.
private struct OpenRecentMenu: View {
  var body: some View {
    let recent = RecentFiles.shared
    let windows = WindowManager.shared
    Menu(L10n.openRecent) {
      ForEach(Array(zip(recent.files, recent.titles)), id: \.0) { file, title in
        Button(title) { windows.openFile(file) }
      }
      Divider()
      Button(L10n.clearMenu) { recent.clear() }.disabled(recent.files.isEmpty)
    }
    .disabled(!windows.commandsEnabled)
  }
}

private struct UpdateItem: View {
  var body: some View {
    let updater = AppUpdater.shared
    if updater.isAvailable {
      Button(L10n.checkForUpdates) { updater.checkForUpdates() }
        .disabled(!updater.canCheckForUpdates)
    }
  }
}

/// The menu bar. Every command is in it, and each acts on the front
/// document window.
struct AppCommands: Commands {
  private var windows: WindowManager { .shared }
  private var settings: EditorSettings { .shared }

  private func item(
    _ command: Command, needsDocument: Bool = true, held: Bool = true,
    action: @escaping (DocumentWindowController?) -> Void
  ) -> CommandItem {
    CommandItem(command, needsDocument: needsDocument, held: held, action: action)
  }

  /// Sent to whatever the writer is typing in: the find or replace field,
  /// or the text, as the Edit menu works on anywhere on the Mac.
  private func send(_ selector: Selector) {
    NSApp.sendAction(selector, to: nil, from: nil)
  }

  var body: some Commands {
    CommandGroup(after: .appInfo) {
      UpdateItem()
      LicensesButton()
    }
    CommandGroup(replacing: .newItem) {
      item(.newWindow, needsDocument: false) { _ in windows.newWindow() }
      item(.open, needsDocument: false) { _ in windows.showOpenPanel() }
      OpenRecentMenu()
    }
    CommandGroup(replacing: .saveItem) {
      item(.save) { $0?.document.save() }
      item(.saveAs) { $0?.document.requestSavePanel() }
      Divider()
      item(.print) { $0?.printDocument() }
      Divider()
      item(.closeWindow, needsDocument: false) { _ in NSApp.keyWindow?.performClose(nil) }
    }
    CommandGroup(replacing: .printItem) {}
    CommandGroup(replacing: .undoRedo) {
      item(.undo) { _ in send(Selector(("undo:"))) }
      item(.redo) { _ in send(Selector(("redo:"))) }
    }
    CommandGroup(replacing: .pasteboard) {
      item(.cut) { _ in send(#selector(NSText.cut(_:))) }
      item(.copy) { _ in send(#selector(NSText.copy(_:))) }
      item(.paste) { _ in send(#selector(NSText.paste(_:))) }
      item(.selectAll) { _ in send(#selector(NSText.selectAll(_:))) }
      item(.copyAll) { $0?.document.copyAll() }
      item(.copyAsHTML) { $0?.document.copyAsHTML() }
      Divider()
      item(.pasteIntoClaude) { $0?.paste(into: .claude) }
      item(.pasteIntoCodex) { $0?.paste(into: .codex) }
    }
    CommandGroup(replacing: .textEditing) {
      item(.find) { $0?.findBar.open(withReplace: false) }
      item(.findAndReplace) { $0?.findBar.open(withReplace: true) }
      Divider()
      item(.bold) { $0?.textView.toggleWrap("**") }
      item(.italic) { $0?.textView.toggleWrap("*") }
      item(.strikethrough) { $0?.textView.toggleWrap("~~") }
      item(.link) { $0?.textView.insertLink() }
      Divider()
      item(.heading1) { $0?.textView.toggleHeading(level: 1) }
      item(.heading2) { $0?.textView.toggleHeading(level: 2) }
      item(.heading3) { $0?.textView.toggleHeading(level: 3) }
    }
    CommandGroup(replacing: .textFormatting) {}
    CommandGroup(replacing: .toolbar) {
      item(.bigger) { _ in settings.increaseTextSize() }
      item(.smaller) { _ in settings.decreaseTextSize() }
      item(.actualSize) { _ in settings.resetTextSize() }
      FontPicker()
      Divider()
      item(.moreSidePadding) { _ in settings.increaseSidePadding() }
      item(.lessSidePadding) { _ in settings.decreaseSidePadding() }
      Divider()
      FullScreenItem()
    }
    CommandGroup(replacing: .sidebar) {}
    CommandGroup(replacing: .windowSize) {
      item(.minimize, needsDocument: false, held: false) { _ in NSApp.keyWindow?.miniaturize(nil) }
      item(.zoom, needsDocument: false, held: false) { _ in NSApp.keyWindow?.zoom(nil) }
    }
    CommandGroup(replacing: .help) {}
  }
}
