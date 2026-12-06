import AppKit
import SwiftUI

/// One key with its modifiers, as a menu item or the editor takes it. The
/// key is the character the key types without modifiers, or a name such as
/// "return" for a key that types none.
nonisolated struct Shortcut: Hashable, Sendable {
  struct Modifiers: OptionSet, Hashable, Sendable {
    let rawValue: Int
    static let control = Modifiers(rawValue: 1)
    static let option = Modifiers(rawValue: 2)
    static let shift = Modifiers(rawValue: 4)
    static let command = Modifiers(rawValue: 8)
  }

  var key: String
  var modifiers: Modifiers

  private static let namedKeyCodes: [UInt16: String] = [
    36: "return", 76: "return", 48: "tab", 49: "space", 51: "delete", 53: "escape", 117: "forwarddelete",
    123: "left", 124: "right", 125: "down", 126: "up", 115: "home", 119: "end", 116: "pageup", 121: "pagedown",
  ]
  private static let symbols: [String: String] = [
    "return": "↩", "tab": "⇥", "space": "Space", "delete": "⌫", "escape": "⎋", "forwarddelete": "⌦",
    "left": "←", "right": "→", "down": "↓", "up": "↑", "home": "↖", "end": "↘", "pageup": "⇞", "pagedown": "⇟",
  ]
  private static let storedModifiers: [(Modifiers, String)] = [
    (.control, "ctrl"), (.option, "opt"), (.shift, "shift"), (.command, "cmd"),
  ]

  init(_ key: String, _ modifiers: Modifiers) {
    self.key = key
    self.modifiers = modifiers
  }

  /// The shortcut a key press is, or nil for a press of modifiers alone.
  /// The keypad's Enter counts as Return.
  @MainActor init?(event: NSEvent) {
    var modifiers: Modifiers = []
    let flags = event.modifierFlags
    if flags.contains(.control) { modifiers.insert(.control) }
    if flags.contains(.option) { modifiers.insert(.option) }
    if flags.contains(.shift) { modifiers.insert(.shift) }
    if flags.contains(.command) { modifiers.insert(.command) }

    if let name = Shortcut.namedKeyCodes[event.keyCode] {
      self.init(name, modifiers)
      return
    }
    // The key as it types alone, so Shift+= is "=" with Shift, whatever the
    // layout puts on the shifted key.
    guard let character = event.characters(byApplyingModifiers: [])?.lowercased().first else { return nil }
    if let scalar = character.unicodeScalars.first, (NSF1FunctionKey...NSF35FunctionKey).contains(Int(scalar.value)) {
      self.init("f\(Int(scalar.value) - NSF1FunctionKey + 1)", modifiers)
      return
    }
    self.init(String(character), modifiers)
  }

  var functionKeyNumber: Int? {
    guard key.count > 1, key.hasPrefix("f"), let number = Int(key.dropFirst()), (1...35).contains(number)
    else { return nil }
    return number
  }

  var isReturn: Bool { key == "return" }

  /// How the shortcut is saved: "cmd+shift+s".
  var storageString: String {
    (Shortcut.storedModifiers.filter { modifiers.contains($0.0) }.map(\.1) + [key]).joined(separator: "+")
  }

  init?(storageString: String) {
    // The key itself may be "+", which the separator would otherwise swallow.
    var parts = storageString.components(separatedBy: "+")
    if storageString.hasSuffix("+") { parts = Array(parts.dropLast(2)) + ["+"] }
    guard let key = parts.last, !key.isEmpty else { return nil }
    var modifiers: Modifiers = []
    for name in parts.dropLast() {
      guard let modifier = Shortcut.storedModifiers.first(where: { $0.1 == name })?.0 else { return nil }
      modifiers.insert(modifier)
    }
    self.init(key, modifiers)
  }

  /// How macOS writes the shortcut: "⇧⌘S".
  var displayString: String {
    var text = ""
    if modifiers.contains(.control) { text += "⌃" }
    if modifiers.contains(.option) { text += "⌥" }
    if modifiers.contains(.shift) { text += "⇧" }
    if modifiers.contains(.command) { text += "⌘" }
    if let number = functionKeyNumber { return text + "F\(number)" }
    return text + (Shortcut.symbols[key] ?? key.uppercased())
  }

  var keyboardShortcut: KeyboardShortcut {
    var eventModifiers: EventModifiers = []
    if modifiers.contains(.control) { eventModifiers.insert(.control) }
    if modifiers.contains(.option) { eventModifiers.insert(.option) }
    if modifiers.contains(.shift) { eventModifiers.insert(.shift) }
    if modifiers.contains(.command) { eventModifiers.insert(.command) }
    return KeyboardShortcut(keyEquivalent, modifiers: eventModifiers)
  }

  private var keyEquivalent: KeyEquivalent {
    if let number = functionKeyNumber, let scalar = Unicode.Scalar(NSF1FunctionKey + number - 1) {
      return KeyEquivalent(Character(scalar))
    }
    switch key {
    case "return": return .return
    case "tab": return .tab
    case "space": return .space
    case "delete": return .delete
    case "escape": return .escape
    case "forwarddelete": return .deleteForward
    case "left": return .leftArrow
    case "right": return .rightArrow
    case "down": return .downArrow
    case "up": return .upArrow
    case "home": return .home
    case "end": return .end
    case "pageup": return .pageUp
    case "pagedown": return .pageDown
    default: return KeyEquivalent(key.first ?? " ")
    }
  }
}
