import AppKit
import Observation

/// A command whose key the writer can change in Settings. The raw value
/// keys the saved setting.
nonisolated enum Command: String, CaseIterable, Sendable {
  case newWindow, open, save, saveAs, print, closeWindow
  case undo, redo, cut, copy, paste, selectAll, copyAll, copyAsHTML, pasteIntoClaude, pasteIntoCodex
  case find, findAndReplace
  case bold, italic, strikethrough, link
  case selectLineUp, selectLineDown, moveLineUp, moveLineDown, copyLineUp, copyLineDown, deleteLine
  case heading1, heading2, heading3
  case bigger, smaller, actualSize, moreSidePadding, lessSidePadding, fullScreen
  case minimize, zoom
  case lineBreak, paragraphBreak, horizontalRule

  enum Section: CaseIterable, Sendable {
    case file, edit, view, window, returnKey

    var title: String {
      switch self {
      case .file: L10n.file
      case .edit: L10n.edit
      case .view: L10n.view
      case .window: L10n.window
      case .returnKey: L10n.returnKey
      }
    }

    var commands: [Command] { Command.allCases.filter { $0.section == self } }
  }

  var section: Section {
    switch self {
    case .newWindow, .open, .save, .saveAs, .print, .closeWindow: .file
    case .undo, .redo, .cut, .copy, .paste, .selectAll, .copyAll, .copyAsHTML, .pasteIntoClaude, .pasteIntoCodex,
      .find, .findAndReplace, .bold, .italic,
      .strikethrough, .link, .selectLineUp, .selectLineDown, .moveLineUp, .moveLineDown, .copyLineUp, .copyLineDown,
      .deleteLine, .heading1, .heading2, .heading3: .edit
    case .bigger, .smaller, .actualSize, .moreSidePadding, .lessSidePadding, .fullScreen: .view
    case .minimize, .zoom: .window
    case .lineBreak, .paragraphBreak, .horizontalRule: .returnKey
    }
  }

  var title: String {
    switch self {
    case .newWindow: L10n.newWindow
    case .open: L10n.open
    case .save: L10n.save
    case .saveAs: L10n.saveAs
    case .print: L10n.print
    case .closeWindow: L10n.closeWindow
    case .undo: L10n.undo
    case .redo: L10n.redo
    case .cut: L10n.cut
    case .copy: L10n.copy
    case .paste: L10n.paste
    case .selectAll: L10n.selectAll
    case .copyAll: L10n.copyAll
    case .copyAsHTML: L10n.copyAsHTML
    case .pasteIntoClaude: L10n.pasteInto(AssistantApp.claude.name)
    case .pasteIntoCodex: L10n.pasteInto(AssistantApp.codex.name)
    case .find: L10n.find
    case .findAndReplace: L10n.findAndReplace
    case .bold: L10n.bold
    case .italic: L10n.italic
    case .strikethrough: L10n.strikethrough
    case .link: L10n.link
    case .selectLineUp: L10n.selectLineUp
    case .selectLineDown: L10n.selectLineDown
    case .moveLineUp: L10n.moveLineUp
    case .moveLineDown: L10n.moveLineDown
    case .copyLineUp: L10n.copyLineUp
    case .copyLineDown: L10n.copyLineDown
    case .deleteLine: L10n.deleteLine
    case .heading1, .heading2, .heading3: L10n.heading(headingLevel ?? 1)
    case .bigger: L10n.bigger
    case .smaller: L10n.smaller
    case .actualSize: L10n.actualSize
    case .moreSidePadding: L10n.moreSidePadding
    case .lessSidePadding: L10n.lessSidePadding
    case .fullScreen: L10n.enterFullScreen
    case .minimize: L10n.minimize
    case .zoom: L10n.zoom
    case .lineBreak: L10n.lineBreak
    case .paragraphBreak: L10n.paragraphBreak
    case .horizontalRule: L10n.horizontalRule
    }
  }

  /// How many "#" the command's heading takes, or nil for any other command.
  var headingLevel: Int? {
    switch self {
    case .heading1: 1
    case .heading2: 2
    case .heading3: 3
    default: nil
    }
  }

  /// The commands the editor runs rather than a menu: the Return Key
  /// commands, and selecting, moving, copying, and deleting a line.
  var isTyping: Bool {
    switch self {
    case .selectLineUp, .selectLineDown, .moveLineUp, .moveLineDown, .copyLineUp, .copyLineDown, .deleteLine: true
    default: section == .returnKey
    }
  }

  var defaultShortcut: Shortcut? {
    switch self {
    case .newWindow: Shortcut("n", .command)
    case .open: Shortcut("o", .command)
    case .save: Shortcut("s", .command)
    case .saveAs: Shortcut("s", [.command, .shift])
    case .print: Shortcut("p", .command)
    case .closeWindow: Shortcut("w", .command)
    case .undo: Shortcut("z", .command)
    case .redo: Shortcut("z", [.command, .shift])
    case .cut: Shortcut("x", .command)
    case .copy: Shortcut("c", .command)
    case .paste: Shortcut("v", .command)
    case .selectAll: Shortcut("a", .command)
    case .copyAll: Shortcut("c", [.command, .option])
    case .copyAsHTML: Shortcut("c", [.command, .shift])
    case .pasteIntoClaude: Shortcut("c", [.command, .control])
    case .pasteIntoCodex: Shortcut("x", [.command, .control])
    case .find: Shortcut("f", .command)
    // Cmd+H belongs to macOS, which hides the app with it.
    case .findAndReplace: Shortcut("f", [.command, .option])
    case .bold: Shortcut("b", .command)
    case .italic: Shortcut("i", .command)
    case .strikethrough: Shortcut("x", [.command, .shift])
    case .link: Shortcut("k", .command)
    case .selectLineUp: Shortcut("up", [.command, .shift])
    case .selectLineDown: Shortcut("down", [.command, .shift])
    case .moveLineUp: Shortcut("up", .option)
    case .moveLineDown: Shortcut("down", .option)
    case .copyLineUp: Shortcut("up", [.option, .shift])
    case .copyLineDown: Shortcut("down", [.option, .shift])
    case .deleteLine: Shortcut("delete", .command)
    case .heading1: Shortcut("1", .command)
    case .heading2: Shortcut("2", .command)
    case .heading3: Shortcut("3", .command)
    case .bigger: Shortcut("=", .command)
    case .smaller: Shortcut("-", .command)
    case .actualSize: Shortcut("0", .command)
    // Beside Bigger and Smaller, which take the same keys without Option.
    case .moreSidePadding: Shortcut("=", [.command, .option])
    case .lessSidePadding: Shortcut("-", [.command, .option])
    case .fullScreen: Shortcut("f", [.command, .control])
    case .minimize: Shortcut("m", .command)
    case .zoom: nil
    case .lineBreak: Shortcut("return", [])
    case .paragraphBreak: Shortcut("return", .command)
    case .horizontalRule: Shortcut("return", .shift)
    }
  }
}

/// The key of every command, shared by all windows and kept in the app's
/// settings. Only keys that differ from the defaults are saved, so a later
/// default change still reaches writers who never touched that key.
@Observable
final class ShortcutStore {
  static let shared = ShortcutStore()

  /// Cmd+, opens Settings, so it can never be taken away from there. Cmd+Q,
  /// Cmd+H, and Cmd+Option+H belong to the application menu.
  nonisolated static let reserved: Set<Shortcut> = [
    Shortcut(",", .command), Shortcut("q", .command), Shortcut("h", .command), Shortcut("h", [.command, .option]),
  ]

  private(set) var shortcuts: [Command: Shortcut] = [:]
  @ObservationIgnored private let defaults: UserDefaults

  init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
    for command in Command.allCases {
      // An empty saved value is a key the writer cleared, unlike a missing one.
      if let saved = defaults.string(forKey: ShortcutStore.key(command)) {
        shortcuts[command] = Shortcut(storageString: saved)
      } else {
        shortcuts[command] = command.defaultShortcut
      }
    }
  }

  private static func key(_ command: Command) -> String { "shortcut." + command.rawValue }

  func shortcut(for command: Command) -> Shortcut? { shortcuts[command] }

  /// The command the shortcut runs, or nil.
  func command(for shortcut: Shortcut) -> Command? {
    shortcuts.first { $0.value == shortcut }?.key
  }

  /// The editor command a key press runs, or nil.
  func typingCommand(for event: NSEvent) -> Command? {
    guard let shortcut = Shortcut(event: event), let command = command(for: shortcut), command.isTyping
    else { return nil }
    return command
  }

  /// False for a key without Cmd, Option, or Control, which would take a
  /// letter away from the text, and for keys macOS or Write keeps. Return
  /// with any modifiers breaks a line somehow, so only the Return Key
  /// commands may take it bare or with Shift.
  nonisolated static func isAssignable(_ shortcut: Shortcut?, to command: Command) -> Bool {
    guard let shortcut else { return true }
    if reserved.contains(shortcut) { return false }
    if command.isTyping && shortcut.isReturn { return true }
    if shortcut.functionKeyNumber != nil { return true }
    return !shortcut.modifiers.isDisjoint(with: [.command, .option, .control])
  }

  /// Gives the command the shortcut, or none. A shortcut another command
  /// had moves here, so no key ever runs two commands. False when the
  /// shortcut cannot be assigned.
  @discardableResult
  func setShortcut(_ shortcut: Shortcut?, for command: Command) -> Bool {
    guard ShortcutStore.isAssignable(shortcut, to: command) else { return false }
    guard shortcuts[command] != shortcut else { return true }
    if let shortcut, let previousOwner = self.command(for: shortcut) {
      shortcuts[previousOwner] = nil
      save(previousOwner)
    }
    shortcuts[command] = shortcut
    save(command)
    return true
  }

  func restoreDefaults() {
    for command in Command.allCases {
      defaults.removeObject(forKey: ShortcutStore.key(command))
      shortcuts[command] = command.defaultShortcut
    }
  }

  private func save(_ command: Command) {
    let shortcut = shortcuts[command]
    if shortcut == command.defaultShortcut {
      defaults.removeObject(forKey: ShortcutStore.key(command))
    } else {
      defaults.set(shortcut?.storageString ?? "", forKey: ShortcutStore.key(command))
    }
  }
}
