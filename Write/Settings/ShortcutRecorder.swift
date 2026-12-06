import AppKit
import SwiftUI

/// Shows a command's key and records a new one: click it, then press the
/// key. A key that cannot be a shortcut is refused with a beep.
struct ShortcutRecorder: View {
  let command: Command
  private let store = ShortcutStore.shared

  var body: some View {
    let shortcut = store.shortcut(for: command)
    HStack(spacing: 6) {
      RecorderField(shortcut: shortcut) { store.setShortcut($0, for: command) }
        .frame(width: 120, height: 22)
        .accessibilityLabel(command.title)
      Button {
        store.setShortcut(nil, for: command)
      } label: {
        Image(systemName: "xmark.circle.fill")
      }
      .buttonStyle(.plain)
      .foregroundStyle(.secondary)
      .opacity(shortcut == nil ? 0 : 1)
      .disabled(shortcut == nil)
    }
  }
}

private struct RecorderField: NSViewRepresentable {
  let shortcut: Shortcut?
  /// Takes the recorded shortcut and says whether it was accepted.
  let onRecord: (Shortcut?) -> Bool

  func makeNSView(context: Context) -> RecorderControl { RecorderControl() }

  func updateNSView(_ control: RecorderControl, context: Context) {
    control.shortcut = shortcut
    control.onRecord = onRecord
  }
}

/// The recorder itself. It records while it has the keyboard, and takes
/// keys held with Command before the menu bar would run them.
private final class RecorderControl: NSView {
  var shortcut: Shortcut? {
    didSet { needsDisplay = true }
  }
  var onRecord: ((Shortcut?) -> Bool)?

  private var isRecording: Bool { window?.firstResponder === self }

  override var acceptsFirstResponder: Bool { true }
  /// Only a click starts a recording, never the window choosing a first view.
  override var canBecomeKeyView: Bool { false }
  override var intrinsicContentSize: NSSize { NSSize(width: 120, height: 22) }

  override func mouseDown(with event: NSEvent) {
    window?.makeFirstResponder(isRecording ? nil : self)
  }

  override func becomeFirstResponder() -> Bool {
    needsDisplay = true
    return true
  }

  override func resignFirstResponder() -> Bool {
    needsDisplay = true
    return true
  }

  /// True once the key press was taken as a recording.
  private func record(_ event: NSEvent) -> Bool {
    guard isRecording, let pressed = Shortcut(event: event) else { return false }
    if pressed.modifiers.isEmpty && pressed.key == "escape" {
      window?.makeFirstResponder(nil)
      return true
    }
    // Delete alone clears the key.
    let recorded = pressed.modifiers.isEmpty && pressed.key == "delete" ? nil : pressed
    if onRecord?(recorded) == true {
      window?.makeFirstResponder(nil)
    } else {
      NSSound.beep()
    }
    return true
  }

  override func keyDown(with event: NSEvent) {
    if !record(event) { super.keyDown(with: event) }
  }

  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    record(event) || super.performKeyEquivalent(with: event)
  }

  override func draw(_ dirtyRect: NSRect) {
    let box = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 5, yRadius: 5)
    NSColor.controlBackgroundColor.setFill()
    box.fill()
    (isRecording ? NSColor.controlAccentColor : NSColor.separatorColor).setStroke()
    box.lineWidth = isRecording ? 2 : 1
    box.stroke()

    let text = isRecording ? "⌨" : shortcut?.displayString ?? "–"
    let attributes: [NSAttributedString.Key: Any] = [
      .font: NSFont.systemFont(ofSize: NSFont.systemFontSize),
      .foregroundColor: shortcut == nil || isRecording ? NSColor.secondaryLabelColor : NSColor.labelColor,
    ]
    let size = (text as NSString).size(withAttributes: attributes)
    (text as NSString).draw(
      at: NSPoint(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2),
      withAttributes: attributes)
  }
}
