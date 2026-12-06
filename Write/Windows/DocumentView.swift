import AppKit
import SwiftUI

/// The editor's scroll view, which the window controller owns.
struct EditorScrollView: NSViewRepresentable {
  let scrollView: NSScrollView

  func makeNSView(context: Context) -> NSScrollView { scrollView }
  func updateNSView(_ scrollView: NSScrollView, context: Context) {}
}

/// A plain row under the text: the document's status and its word count.
struct StatusLineView: View {
  let document: Document

  var body: some View {
    let theme = EditorSettings.shared.theme
    HStack {
      Text(document.status)
        .lineLimit(1)
        .truncationMode(.tail)
        .frame(maxWidth: 360, alignment: .leading)
        .help(document.status)
      Spacer()
      Text(L10n.words(document.wordCount))
    }
    .font(.system(size: 11))
    .foregroundStyle(Color(nsColor: theme.muted))
    .padding(EdgeInsets(top: 4, leading: 14, bottom: 8, trailing: 14))
    .background(Color(nsColor: theme.background))
  }
}

/// One document's window: the find bar, the editor, and the status line.
struct DocumentView: View {
  let controller: DocumentWindowController

  var body: some View {
    VStack(spacing: 0) {
      if controller.findBar.isOpen {
        FindBarView(model: controller.findBar)
      }
      EditorScrollView(scrollView: controller.scrollView)
      StatusLineView(document: controller.document)
    }
    .background(Color(nsColor: EditorSettings.shared.theme.background))
  }
}
