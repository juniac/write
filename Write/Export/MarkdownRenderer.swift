import Foundation

/// Renders Markdown as HTML and as plain text, for Copy as HTML and for
/// printing. Foundation parses the Markdown; this walks the result and
/// writes the tags, so no parser is bundled.
nonisolated enum MarkdownRenderer {
  struct Rendered: Equatable {
    var html: String
    var plainText: String
  }

  private struct OpenBlock {
    var component: PresentationIntent.IntentType
    var closingTag: String
    var childCount = 0
  }

  static func escape(_ text: String) -> String {
    text.replacingOccurrences(of: "&", with: "&amp;")
      .replacingOccurrences(of: "<", with: "&lt;")
      .replacingOccurrences(of: ">", with: "&gt;")
      .replacingOccurrences(of: "\"", with: "&quot;")
  }

  static func render(_ markdown: String) -> Rendered {
    let options = AttributedString.MarkdownParsingOptions(
      allowsExtendedAttributes: false, interpretedSyntax: .full,
      failurePolicy: .returnPartiallyParsedIfPossible)
    guard let parsed = try? AttributedString(markdown: markdown, options: options) else {
      return Rendered(html: "<p>" + escape(markdown) + "</p>", plainText: markdown)
    }

    var html = ""
    var plain = ""
    var open: [OpenBlock] = []

    func close(to depth: Int) {
      while open.count > depth { html += open.removeLast().closingTag }
    }

    func openBlock(_ component: PresentationIntent.IntentType) {
      let parentKind = open.last?.component.kind
      var opening = ""
      var closing = ""
      switch component.kind {
      case .paragraph:
        // A list item's first paragraph is the item's own text.
        if case .listItem = parentKind {
          opening = (open.last?.childCount ?? 0) > 0 ? "<br>\n" : ""
        } else {
          opening = "<p>"
          closing = "</p>\n"
        }
      case .header(let level):
        opening = "<h\(level)>"
        closing = "</h\(level)>\n"
      case .orderedList:
        opening = "<ol>\n"
        closing = "</ol>\n"
      case .unorderedList:
        opening = "<ul>\n"
        closing = "</ul>\n"
      case .listItem:
        opening = "<li>"
        closing = "</li>\n"
      case .codeBlock:
        opening = "<pre><code>"
        closing = "</code></pre>\n"
      case .blockQuote:
        opening = "<blockquote>\n"
        closing = "</blockquote>\n"
      case .thematicBreak:
        opening = "<hr>\n"
      case .table:
        opening = "<table>\n"
        closing = "</table>\n"
      case .tableHeaderRow, .tableRow:
        opening = "<tr>"
        closing = "</tr>\n"
      case .tableCell:
        if case .tableHeaderRow = parentKind {
          opening = "<th>"
          closing = "</th>"
        } else {
          opening = "<td>"
          closing = "</td>"
        }
      @unknown default:
        break
      }
      if !open.isEmpty { open[open.count - 1].childCount += 1 }
      html += opening
      open.append(OpenBlock(component: component, closingTag: closing))

      // In plain text each block of words starts a line of its own.
      switch component.kind {
      case .paragraph, .header, .codeBlock, .thematicBreak, .tableHeaderRow, .tableRow:
        if !plain.isEmpty && !plain.hasSuffix("\n") { plain += "\n" }
      case .tableCell:
        if !plain.isEmpty && !plain.hasSuffix("\n") { plain += "\t" }
      default:
        break
      }
    }

    for run in parsed.runs {
      // Outermost first, as the tags nest.
      let path = Array((run.presentationIntent?.components ?? []).reversed())
      var shared = 0
      while shared < min(open.count, path.count) && open[shared].component == path[shared] { shared += 1 }
      close(to: shared)
      for component in path[shared...] { openBlock(component) }

      if case .thematicBreak = path.last?.kind { continue }
      let text = String(parsed[run.range].characters)
      let intent = run.inlinePresentationIntent ?? []
      if intent.contains(.lineBreak) {
        html += "<br>\n"
        plain += "\n"
        continue
      }
      if intent.contains(.softBreak) {
        html += "\n"
        plain += " "
        continue
      }
      if let image = run.imageURL {
        html += "<img src=\"\(escape(image.absoluteString))\" alt=\"\(escape(text))\">"
        plain += text
        continue
      }

      var opening = ""
      var closing = ""
      func wrap(_ tag: String, attributes: String = "") {
        opening += "<\(tag)\(attributes)>"
        closing = "</\(tag)>" + closing
      }
      if let link = run.link { wrap("a", attributes: " href=\"\(escape(link.absoluteString))\"") }
      if intent.contains(.stronglyEmphasized) { wrap("strong") }
      if intent.contains(.emphasized) { wrap("em") }
      if intent.contains(.strikethrough) { wrap("del") }
      if intent.contains(.code) { wrap("code") }
      html += opening + escape(text) + closing
      plain += text
    }
    close(to: 0)
    return Rendered(html: html, plainText: plain)
  }

  /// A whole page around the rendered text, set in the given font, for the
  /// printer.
  static func page(_ rendered: Rendered, fontFamily: String, pointSize: Double) -> String {
    """
    <html><head><meta charset="utf-8"><style>
    body { font-family: '\(fontFamily)', Menlo, monospace; font-size: \(pointSize)pt; line-height: 1.4; }
    pre, code { font-family: inherit; }
    blockquote { margin-left: 1em; padding-left: 1em; border-left: 2px solid #aaa; color: #555; }
    a { color: #2077b2; }
    </style></head><body>
    \(rendered.html)</body></html>
    """
  }
}
