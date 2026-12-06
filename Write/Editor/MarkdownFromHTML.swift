import Foundation

/// Turns copied web content into Markdown, so headings, lists, emphasis, and
/// links survive a paste that would otherwise flatten them to plain lines.
///
/// ponytail: Markdown characters in the text are not escaped, and styling
/// set only through CSS (as Google Docs does for bold) is not read. Add
/// both when pasted text shows stray formatting or loses emphasis.
nonisolated struct MarkdownFromHTML {
  private static let blockNames: Set<String> = [
    "html", "body", "div", "p", "section", "article", "main", "header", "footer", "nav", "aside", "figure",
    "h1", "h2", "h3", "h4", "h5", "h6", "ul", "ol", "li", "pre", "blockquote", "hr", "table", "dl", "dt", "dd",
  ]
  private static let skippedNames: Set<String> = ["head", "script", "style", "title", "meta", "link"]

  private var foundMarkup = false

  /// Nil when the HTML holds no structure worth keeping; the plain text of
  /// the clipboard then keeps its exact spacing.
  static func convert(_ html: String) -> String? {
    guard let document = try? XMLDocument(xmlString: html, options: [.documentTidyHTML]),
      let root = document.rootElement()
    else { return nil }
    var conversion = MarkdownFromHTML()
    let markdown = conversion.blocks(in: root).joined(separator: "\n\n")
    return conversion.foundMarkup && !markdown.isEmpty ? markdown : nil
  }

  /// One string per block: a paragraph, a heading, a whole list.
  private mutating func blocks(in node: XMLNode) -> [String] {
    var result: [String] = []
    var paragraph = ""
    func flushParagraph() {
      let text = paragraph.replacingOccurrences(of: "\n ", with: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
      if !text.isEmpty { result.append(text) }
      paragraph = ""
    }
    for child in node.children ?? [] {
      let name = child.name?.lowercased() ?? ""
      guard child.kind == .element, MarkdownFromHTML.blockNames.contains(name) else {
        paragraph += inline(child)
        continue
      }
      flushParagraph()
      switch name {
      case "h1", "h2", "h3", "h4", "h5", "h6":
        let title = inlineChildren(of: child).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { break }
        foundMarkup = true
        result.append(String(repeating: "#", count: Int(name.dropFirst()) ?? 1) + " " + title)
      case "ul", "ol":
        let items = list(child, ordered: name == "ol")
        if !items.isEmpty { result.append(items) }
      case "pre":
        foundMarkup = true
        let code = (child.stringValue ?? "").trimmingCharacters(in: .newlines)
        result.append("```\n" + code + "\n```")
      case "blockquote":
        foundMarkup = true
        let quoted = blocks(in: child).joined(separator: "\n\n")
        result.append(quoted.split(separator: "\n", omittingEmptySubsequences: false)
          .map { $0.isEmpty ? ">" : "> " + $0 }.joined(separator: "\n"))
      case "hr":
        foundMarkup = true
        result.append("---")
      case "table":
        let rows = table(child)
        if !rows.isEmpty { result.append(rows) }
      default:
        result += blocks(in: child)
      }
    }
    flushParagraph()
    return result
  }

  /// Items one per line; what an item holds past its first line, a nested
  /// list included, is indented under its text.
  private mutating func list(_ node: XMLNode, ordered: Bool) -> String {
    var lines: [String] = []
    var number = 0
    for item in node.children ?? [] where item.name?.lowercased() == "li" {
      number += 1
      foundMarkup = true
      let marker = ordered ? "\(number). " : "- "
      let indent = String(repeating: " ", count: marker.count)
      let content = blocks(in: item).joined(separator: "\n").split(separator: "\n", omittingEmptySubsequences: false)
      lines.append(marker + (content.first ?? ""))
      lines += content.dropFirst().map { indent + $0 }
    }
    return lines.joined(separator: "\n")
  }

  private mutating func table(_ node: XMLNode) -> String {
    var lines: [String] = []
    for row in descendants(of: node, named: "tr") {
      var cells: [String] = []
      for cell in row.children ?? [] where ["td", "th"].contains(cell.name?.lowercased() ?? "") {
        cells.append(inlineChildren(of: cell).replacingOccurrences(of: "\n", with: " ")
          .trimmingCharacters(in: .whitespaces))
      }
      guard !cells.isEmpty else { continue }
      lines.append("| " + cells.joined(separator: " | ") + " |")
      if lines.count == 1 { lines.append("|" + String(repeating: " --- |", count: cells.count)) }
    }
    if !lines.isEmpty { foundMarkup = true }
    return lines.joined(separator: "\n")
  }

  private func descendants(of node: XMLNode, named name: String) -> [XMLNode] {
    (node.children ?? []).flatMap { child in
      child.name?.lowercased() == name ? [child] : descendants(of: child, named: name)
    }
  }

  private mutating func inlineChildren(of node: XMLNode) -> String {
    var text = ""
    for child in node.children ?? [] { text += inline(child) }
    return text
  }

  private mutating func inline(_ node: XMLNode) -> String {
    if node.kind == .text {
      // HTML treats any run of spaces and line breaks as one space.
      return (node.stringValue ?? "").replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
    }
    guard node.kind == .element, let element = node as? XMLElement else { return "" }
    let name = element.name?.lowercased() ?? ""
    if MarkdownFromHTML.skippedNames.contains(name) { return "" }
    if name == "br" { return "\n" }
    if name == "img" {
      guard let source = element.attribute(forName: "src")?.stringValue, !source.hasPrefix("data:") else { return "" }
      foundMarkup = true
      return "![\(element.attribute(forName: "alt")?.stringValue ?? "")](\(source))"
    }
    let inner = inlineChildren(of: element)
    switch name {
    case "strong", "b":
      // Google Docs wraps a whole copy in a bold tag that is not bold.
      let style = element.attribute(forName: "style")?.stringValue ?? ""
      return style.replacingOccurrences(of: " ", with: "").contains("font-weight:normal") ? inner : wrap(inner, in: "**")
    case "em", "i": return wrap(inner, in: "*")
    case "del", "s", "strike": return wrap(inner, in: "~~")
    case "code", "kbd", "samp": return wrap(inner, in: "`")
    case "a":
      let label = inner.trimmingCharacters(in: .whitespacesAndNewlines)
      guard let target = element.attribute(forName: "href")?.stringValue, !target.isEmpty, !label.isEmpty
      else { return inner }
      foundMarkup = true
      return "[\(label)](\(target))"
    default: return inner
    }
  }

  /// Markers hug the text; a space inside them would stop them from counting.
  private mutating func wrap(_ inner: String, in marker: String) -> String {
    let core = inner.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !core.isEmpty else { return inner }
    foundMarkup = true
    return (inner.first?.isWhitespace == true ? " " : "") + marker + core + marker
      + (inner.last?.isWhitespace == true ? " " : "")
  }
}
