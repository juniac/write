import AppKit
import SwiftUI

/// A text field that hands Return and Escape to the find bar instead of a
/// default button, and takes the keyboard when asked.
struct FindField: NSViewRepresentable {
  @Binding var text: String
  let placeholder: String
  var isSearch = false
  /// A new value puts the writer in the field with its text selected.
  var focusRequest: Int?
  var onReturn: (_ shiftHeld: Bool) -> Void
  var onEscape: () -> Void

  final class Coordinator: NSObject, NSTextFieldDelegate, NSSearchFieldDelegate {
    var parent: FindField
    var lastFocusRequest: Int?

    init(_ parent: FindField) { self.parent = parent }

    func controlTextDidChange(_ notification: Notification) {
      guard let field = notification.object as? NSTextField else { return }
      parent.text = field.stringValue
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
      if selector == #selector(NSResponder.insertNewline(_:)) {
        parent.onReturn(NSApp.currentEvent?.modifierFlags.contains(.shift) ?? false)
        return true
      }
      if selector == #selector(NSResponder.cancelOperation(_:)) {
        parent.onEscape()
        return true
      }
      return false
    }
  }

  func makeCoordinator() -> Coordinator { Coordinator(self) }

  func makeNSView(context: Context) -> NSTextField {
    let field: NSTextField = isSearch ? NSSearchField() : NSTextField()
    field.placeholderString = placeholder
    field.delegate = context.coordinator
    field.lineBreakMode = .byTruncatingTail
    field.setContentHuggingPriority(.defaultLow, for: .horizontal)
    return field
  }

  func updateNSView(_ field: NSTextField, context: Context) {
    context.coordinator.parent = self
    if field.stringValue != text { field.stringValue = text }
    guard let focusRequest, context.coordinator.lastFocusRequest != focusRequest else { return }
    context.coordinator.lastFocusRequest = focusRequest
    // The field joins its window after this update.
    DispatchQueue.main.async {
      field.window?.makeFirstResponder(field)
      field.selectText(nil)
    }
  }
}

struct FindBarView: View {
  @Bindable var model: FindBarModel

  var body: some View {
    VStack(spacing: 6) {
      HStack(spacing: 8) {
        FindField(
          text: $model.query, placeholder: L10n.find, isSearch: true, focusRequest: model.focusRequest,
          onReturn: { model.step($0 ? -1 : 1) }, onEscape: { model.dismiss() })
        Text(model.countText)
          .monospacedDigit()
          .foregroundStyle(.secondary)
        Button { model.step(-1) } label: { Image(systemName: "chevron.left") }
          .help(L10n.previous)
          .accessibilityLabel(L10n.previous)
        Button { model.step(1) } label: { Image(systemName: "chevron.right") }
          .help(L10n.next)
          .accessibilityLabel(L10n.next)
        Button(L10n.done) { model.dismiss() }
      }
      if model.showsReplace {
        HStack(spacing: 8) {
          FindField(
            text: $model.replacement, placeholder: L10n.replaceWith,
            onReturn: { _ in model.replaceCurrent() }, onEscape: { model.dismiss() })
          Button(L10n.replace) { model.replaceCurrent() }
          Button(L10n.all) { model.replaceAll() }
        }
      }
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 8)
    .background(.bar)
  }
}
