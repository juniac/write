import AppKit

/// An assistant app whose message box takes text from Write.
nonisolated enum AssistantApp: Sendable {
  case claude, codex

  enum PasteOutcome: Sendable {
    case pasted
    /// The text is on the clipboard, and the writer pastes it.
    case copied
    case notInstalled
  }

  /// A product name, which no language translates.
  var name: String {
    switch self {
    case .claude: "Claude"
    case .codex: "Codex"
    }
  }

  var bundleIdentifier: String {
    switch self {
    case .claude: "com.anthropic.claudefordesktop"
    case .codex: "com.openai.codex"
    }
  }

  /// How long the app gets to come forward and focus its message box before
  /// the paste key is pressed.
  // ponytail: a fixed wait. An app that is still launching can miss the key,
  // and the text is then on the clipboard to paste by hand. Watch for the
  // app's focused element through Accessibility if that happens often.
  private static let focusDelaySeconds = 0.4
  /// The key in V's place on an ANSI keyboard.
  // ponytail: a layout that moves V, such as plain Dvorak, gets another
  // key. Look the key up through the input source if that matters.
  private static let pasteKeyCode: CGKeyCode = 9

  /// Puts the text on the clipboard, brings the app forward, and presses
  /// Cmd+V there. Neither app takes text any other way. Pressing a key in
  /// another app needs the Accessibility permission, which macOS asks for
  /// the first time; without it the text only waits on the clipboard.
  @MainActor
  func paste(_ text: String, onOutcome: @escaping @MainActor (PasteOutcome) -> Void) {
    guard let location = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) else {
      onOutcome(.notInstalled)
      return
    }
    let pasteboard = NSPasteboard.general
    pasteboard.clearContents()
    pasteboard.setString(text, forType: .string)

    let mayPressKeys = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    NSWorkspace.shared.openApplication(at: location, configuration: NSWorkspace.OpenConfiguration()) { app, _ in
      let isOpen = app != nil
      DispatchQueue.main.asyncAfter(deadline: .now() + AssistantApp.focusDelaySeconds) {
        MainActor.assumeIsolated {
          // The key goes to whichever app is in front. If the assistant did
          // not come forward, the text would land in another app.
          let isInFront = NSWorkspace.shared.frontmostApplication?.bundleIdentifier == bundleIdentifier
          guard isOpen, mayPressKeys, isInFront else {
            onOutcome(.copied)
            return
          }
          AssistantApp.pressPaste()
          onOutcome(.pasted)
        }
      }
    }
  }

  /// Cmd+V alone, whatever modifiers the writer still holds from the
  /// shortcut that asked for it.
  private static func pressPaste() {
    let source = CGEventSource(stateID: .combinedSessionState)
    for isKeyDown in [true, false] {
      let event = CGEvent(keyboardEventSource: source, virtualKey: pasteKeyCode, keyDown: isKeyDown)
      event?.flags = .maskCommand
      event?.post(tap: .cghidEventTap)
    }
  }
}
