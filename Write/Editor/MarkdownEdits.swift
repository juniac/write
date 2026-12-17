import Foundation

/// One change to the text: what replaces `range`, and the selection that is
/// left afterwards, in the changed text's offsets. An empty replacement of an
/// empty range only moves the selection.
nonisolated struct TextEdit: Equatable, Sendable {
  var range: NSRange
  var replacement: String
  var selection: NSRange
}

/// An emphasis span: its markers from start to end, the text between them,
/// and where the visible text ends before markers nested inside closing with it.
nonisolated struct EmphasisSpan: Equatable, Sendable {
  var start: Int
  var end: Int
  var contentStart: Int
  var contentEnd: Int
  var textEnd: Int
}

/// The editor's Markdown rules: what Return, Backspace, pasting and the
/// formatting commands do to the text. Each reads the text and the selection
/// and answers with one edit, so one undo takes it back. Offsets are UTF-16
/// units, as the text storage counts them.
nonisolated enum MarkdownEdits {
  private static let listContinuation = try! NSRegularExpression(
    pattern: "^(\\s*)([-+*]|\\d+[.)]|>+)\\s+(.*)$")
  private static let listItem = try! NSRegularExpression(pattern: "^[ \\t]*(?:[-+*]|\\d+[.)])[ \\t]")
  private static let headingMarker = try! NSRegularExpression(pattern: "^#{1,6}(?:[ \\t]+|$)")
  private static let rule = try! NSRegularExpression(pattern: "^ {0,3}([-*])([ \\t]*\\1){2,}[ \\t]*$")

  // MARK: - Reading the text

  /// Line endings from elsewhere, \r\n and \r, become \n.
  static func normalizePlainText(_ text: String) -> String {
    text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
  }

  private static func between(_ text: NSString, _ from: Int, _ to: Int) -> String {
    text.substring(with: NSRange(location: from, length: max(0, to - from)))
  }

  /// The text between two positions with line separators read as \n, for
  /// finding the lines in it.
  private static func lines(_ text: NSString, _ from: Int, _ to: Int) -> String {
    between(text, from, to).replacingOccurrences(of: "\u{2028}", with: "\n")
  }

  static func lineStart(_ text: NSString, _ position: Int) -> Int {
    text.paragraphRange(for: NSRange(location: position, length: 0)).location
  }

  /// The break that ends the line holding the position, or the text's end.
  static func lineEnd(_ text: NSString, _ position: Int) -> Int {
    var contentsEnd = 0
    text.getParagraphStart(nil, end: nil, contentsEnd: &contentsEnd, for: NSRange(location: position, length: 0))
    return contentsEnd
  }

  private static func isBlank(_ text: String) -> Bool {
    text.unicodeScalars.allSatisfy { CharacterSet.whitespacesAndNewlines.contains($0) }
  }

  private static func utf16Length(_ text: String) -> Int { (text as NSString).length }

  // MARK: - Building edits

  /// Replaces [start, end). Offsets into the replacement select that part of
  /// it, equal ones placing the caret; without them the caret follows it.
  static func replace(
    _ text: NSString, from start: Int, to end: Int, with replacement: String, select: (Int, Int)? = nil
  ) -> TextEdit {
    let from = min(max(start, 0), text.length)
    let to = min(max(end, from), text.length)
    let inserted = normalizePlainText(replacement)
    let insertedEnd = from + utf16Length(inserted)
    var selection = NSRange(location: insertedEnd, length: 0)
    if let select {
      let first = min(max(from + select.0, from), insertedEnd)
      let last = min(max(from + select.1, from), insertedEnd)
      selection = NSRange(location: min(first, last), length: abs(last - first))
    }
    return TextEdit(range: NSRange(location: from, length: to - from), replacement: inserted, selection: selection)
  }

  private static func replaceSelection(_ text: NSString, _ selection: NSRange, with replacement: String) -> TextEdit {
    replace(text, from: selection.location, to: NSMaxRange(selection), with: replacement)
  }

  private static func moveCaret(to position: Int) -> TextEdit {
    TextEdit(range: NSRange(location: position, length: 0), replacement: "", selection: NSRange(location: position, length: 0))
  }

  // MARK: - Links

  static func escapeLinkText(_ text: String) -> String {
    text.replacingOccurrences(of: "\\", with: "\\\\")
      .replacingOccurrences(of: "[", with: "\\[")
      .replacingOccurrences(of: "]", with: "\\]")
  }

  static func escapeLinkDestination(_ url: String) -> String {
    url.replacingOccurrences(of: "\\", with: "\\\\")
      .replacingOccurrences(of: "(", with: "\\(")
      .replacingOccurrences(of: ")", with: "\\)")
  }

  static func markdownLink(label: String, url: String) -> String {
    "[" + escapeLinkText(label) + "](" + escapeLinkDestination(url) + ")"
  }

  /// Links the selection, or a placeholder, to the clipboard's URL, and
  /// selects what is left to type.
  static func insertLink(_ text: NSString, selection: NSRange, clipboardURL: String, placeholder: String) -> TextEdit {
    let start = selection.location
    let end = NSMaxRange(selection)
    let selected = between(text, start, end)
    let label = selected.isEmpty ? placeholder : selected
    let markdown = markdownLink(label: label, url: clipboardURL.isEmpty ? "https://" : clipboardURL)
    let labelLength = utf16Length(escapeLinkText(label))
    if selected.isEmpty {
      return replace(text, from: start, to: end, with: markdown, select: (1, 1 + labelLength))
    }
    if clipboardURL.isEmpty {
      return replace(text, from: start, to: end, with: markdown, select: (labelLength + 3, utf16Length(markdown) - 1))
    }
    return replace(text, from: start, to: end, with: markdown)
  }

  /// Links the selected text to a pasted URL. Nil when there is nothing to
  /// link: no selection, no URL, or only spaces selected.
  static func pasteURLAsLink(_ text: NSString, selection: NSRange, url: String) -> TextEdit? {
    guard selection.length > 0, !url.isEmpty else { return nil }
    let selected = between(text, selection.location, NSMaxRange(selection))
    // Spaces and line breaks selected along with the words stay outside the link.
    let space = CharacterSet.whitespacesAndNewlines
    let scalars = Array(selected.unicodeScalars)
    guard let first = scalars.firstIndex(where: { !space.contains($0) }),
      let last = scalars.lastIndex(where: { !space.contains($0) })
    else { return nil }
    func string(_ part: ArraySlice<Unicode.Scalar>) -> String {
      var view = String.UnicodeScalarView()
      view.append(contentsOf: part)
      return String(view)
    }
    let linked = string(scalars[..<first]) + markdownLink(label: string(scalars[first...last]), url: url)
      + string(scalars[(last + 1)...])
    return replaceSelection(text, selection, with: linked)
  }

  static func pastePlainText(_ text: NSString, selection: NSRange, pasted: String) -> TextEdit? {
    pasted.isEmpty ? nil : replaceSelection(text, selection, with: pasted)
  }

  // MARK: - Emphasis

  /// Wraps the selection in the marker, or unwraps it when the marker is
  /// already there, selected or just outside the selection. With nothing
  /// selected it acts on the span around the caret. A marker only counts as a
  /// whole run, so the "*" of "**bold**" is not taken for italic; "***"
  /// counts as both.
  static func toggleWrap(_ text: NSString, selection: NSRange, marker: String, span: EmphasisSpan?) -> TextEdit {
    let start = selection.location
    let end = NSMaxRange(selection)

    // At the end of the span's text the caret steps past the closing marker,
    // so typing carries on plain, and steps back in on a second press;
    // anywhere else in it the span comes off.
    if start == end, let span {
      if start == span.end { return moveCaret(to: span.textEnd) }
      if start >= span.textEnd { return moveCaret(to: span.end) }
      let content = between(text, span.contentStart, span.contentEnd)
      let caret = max(0, start - span.contentStart)
      return replace(text, from: span.start, to: span.end, with: content, select: (caret, caret))
    }

    let length = text.length
    let mark = (marker as NSString).character(at: 0)
    let size = utf16Length(marker)
    func unit(at position: Int) -> unichar {
      position < 0 || position >= length ? 0 : text.character(at: position)
    }
    func run(from position: Int, step: Int, limit: Int) -> Int {
      var count = 0
      while position + count * step != limit && unit(at: position + count * step) == mark { count += 1 }
      return count
    }
    func holds(_ run: Int) -> Bool { run == size || (mark == 0x2A && run == 3) }
    func hasMarker(_ part: NSString) -> Bool {
      var index = 0
      while index < part.length {
        var count = 0
        while index + count < part.length && part.character(at: index + count) == mark { count += 1 }
        if count > 0 && holds(count) { return true }
        index += max(1, count)
      }
      return false
    }
    let selected = between(text, start, end)
    let selectedLength = end - start
    let inner = selectedLength >= 2 * size ? between(text, start + size, end - size) : ""

    // A marker in the middle means separate spans, as in "**a** and **b**":
    // unwrapping would break them, so wrap instead.
    if holds(run(from: start - 1, step: -1, limit: -1)) && holds(run(from: end, step: 1, limit: length))
      && !hasMarker(selected as NSString) {
      return replace(text, from: start - size, to: end + size, with: selected, select: (0, selectedLength))
    }
    if selectedLength >= 2 * size && holds(run(from: start, step: 1, limit: end))
      && holds(run(from: end - 1, step: -1, limit: start - 1)) && !hasMarker(inner as NSString)
      && unit(at: start - 1) != mark && unit(at: end) != mark {
      return replace(text, from: start, to: end, with: inner, select: (0, utf16Length(inner)))
    }
    return replace(text, from: start, to: end, with: marker + selected + marker, select: (size, size + selectedLength))
  }

  // MARK: - Headings

  /// Makes the line the selection starts on a heading of the level, changes
  /// the level it has, or takes the marker off when it already has that
  /// level. The selection stays on the text it was on.
  static func toggleHeading(_ text: NSString, selection: NSRange, level: Int) -> TextEdit {
    let start = lineStart(text, selection.location)
    let line = lines(text, start, lineEnd(text, selection.location))
    let oldMarker = headingMarker.firstMatch(in: line, range: NSRange(location: 0, length: utf16Length(line)))?.range
    let oldLength = oldMarker?.length ?? 0
    let hasLevel = oldMarker.map { (line as NSString).substring(with: $0).filter { $0 == "#" }.count == level } ?? false
    let marker = hasLevel ? "" : String(repeating: "#", count: level) + " "
    let markerLength = utf16Length(marker)

    var edit = replace(text, from: start, to: start + oldLength, with: marker)
    func moved(_ position: Int) -> Int {
      position < start + oldLength ? start + markerLength : position + markerLength - oldLength
    }
    let from = moved(selection.location)
    edit.selection = NSRange(location: from, length: moved(NSMaxRange(selection)) - from)
    return edit
  }

  // MARK: - Return

  /// Lists, numbers and quotes carry on, and an empty item ends them. Nil on
  /// any other line, where the caller's own break applies.
  private static func continueListItem(_ text: NSString, selection: NSRange) -> TextEdit? {
    let position = NSMaxRange(selection)
    let start = lineStart(text, position)
    let line = lines(text, start, position)
    guard let match = listContinuation.firstMatch(in: line, range: NSRange(location: 0, length: utf16Length(line)))
    else { return nil }
    let source = line as NSString
    if match.range(at: 3).length == 0 {
      return replace(text, from: start, to: position, with: "\n")
    }
    var marker = source.substring(with: match.range(at: 2))
    if let first = marker.unicodeScalars.first, CharacterSet.decimalDigits.contains(first) {
      let number = Int(marker.dropLast()) ?? 0
      marker = String(number + 1) + String(marker.suffix(1))
    }
    return replaceSelection(text, selection, with: "\n" + source.substring(with: match.range(at: 1)) + marker + " ")
  }

  /// A single line break, carrying lists, numbers and quotes on. Inside
  /// fenced code each line is its own.
  static func lineReturn(_ text: NSString, selection: NSRange, insideFence: Bool) -> TextEdit {
    if !insideFence, let continued = continueListItem(text, selection: selection) { return continued }
    return replaceSelection(text, selection, with: "\n")
  }

  /// Ends the paragraph with a blank line; lists, numbers and quotes carry on.
  static func paragraphReturn(_ text: NSString, selection: NSRange, insideFence: Bool) -> TextEdit {
    if insideFence { return replaceSelection(text, selection, with: "\n") }
    if let continued = continueListItem(text, selection: selection) { return continued }

    // A new paragraph stands apart from the one above it by a blank line,
    // which is the second break here. A line that is already blank has
    // nothing to stand apart from, so that break would only be a gap nobody
    // asked for.
    let selectionEnd = NSMaxRange(selection)
    let head = lines(text, lineStart(text, selection.location), selection.location)
    let rest = lines(text, selectionEnd, lineEnd(text, selectionEnd))
    return replaceSelection(text, selection, with: isBlank(head) && isBlank(rest) ? "\n" : "\n\n")
  }

  /// A "---" rule on a line of its own. Right under a line of text "---"
  /// would make that line a heading, so the rule stands apart from text
  /// above it by a blank line.
  static func thematicBreak(_ text: NSString, selection: NSRange) -> TextEdit {
    let head = lines(text, lineStart(text, selection.location), selection.location)
    return replaceSelection(text, selection, with: isBlank(head) ? "\n---\n" : "\n\n---\n")
  }

  // MARK: - Whole lines

  /// The length of the break that ends the text in the range, or 0.
  private static func breakLength(_ text: NSString, _ range: NSRange) -> Int {
    var contentsEnd = 0
    text.getLineStart(nil, end: nil, contentsEnd: &contentsEnd, for: range)
    return NSMaxRange(range) - contentsEnd
  }

  /// The whole lines the selection touches or, when it already holds whole
  /// lines, those and the next one above or below.
  static func extendedLineSelection(_ text: NSString, selection: NSRange, up: Bool) -> NSRange {
    let lines = text.lineRange(for: selection)
    if lines != selection { return lines }
    let next = text.lineRange(for: NSRange(location: up ? max(0, lines.location - 1) : NSMaxRange(lines), length: 0))
    return NSUnionRange(lines, next)
  }

  /// Trades the lines the selection touches with the line above or below,
  /// and keeps the same text selected. Each break stays where it is, as the
  /// last line may have none. Nil at the edge of the text.
  static func moveLines(_ text: NSString, selection: NSRange, up: Bool) -> TextEdit? {
    let moving = text.lineRange(for: selection)
    if up ? moving.location == 0 : breakLength(text, moving) == 0 { return nil }
    let neighbor = text.lineRange(for: NSRange(location: up ? moving.location - 1 : NSMaxRange(moving), length: 0))
    let (first, second) = up ? (neighbor, moving) : (moving, neighbor)
    let firstEnd = NSMaxRange(first) - breakLength(text, first)
    let secondEnd = NSMaxRange(second) - breakLength(text, second)
    let separator = between(text, firstEnd, NSMaxRange(first))
    let replacement = between(text, second.location, secondEnd) + separator + between(text, first.location, firstEnd)

    let start = up ? selection.location - first.length
      : selection.location + secondEnd - second.location + utf16Length(separator)
    // A selection that held the break may have moved to the end, where
    // there is none.
    let length = min(selection.length, text.length - start)
    return TextEdit(
      range: NSRange(location: first.location, length: secondEnd - first.location), replacement: replacement,
      selection: NSRange(location: start, length: length))
  }

  /// Repeats the lines the selection touches right below them. The selection
  /// goes to the copy on the side asked for.
  static func copyLines(_ text: NSString, selection: NSRange, up: Bool) -> TextEdit {
    let range = text.lineRange(for: selection)
    let line = text.substring(with: range)
    let copy = breakLength(text, range) == 0 ? "\n" + line : line
    let start = up ? selection.location : selection.location + utf16Length(copy)
    return TextEdit(
      range: NSRange(location: NSMaxRange(range), length: 0), replacement: copy,
      selection: NSRange(location: start, length: selection.length))
  }

  // MARK: - Backspace

  /// Removes every line the selection touches, line breaks included. The
  /// last line has no break after it, so the one before it goes instead and
  /// no empty line is left behind.
  static func deleteLines(_ text: NSString, selection: NSRange) -> TextEdit {
    var range = text.lineRange(for: selection)
    let endsWithBreak = range.length > 0 && text.character(at: NSMaxRange(range) - 1) == 0x0A
    if !endsWithBreak && range.location > 0 {
      range = NSRange(location: range.location - 1, length: range.length + 1)
    }
    return TextEdit(range: range, replacement: "", selection: NSRange(location: range.location, length: 0))
  }

  /// Backspace right after a paragraph break takes the whole break. Nil when
  /// there is none to take and the editor's own Backspace should run.
  static func deleteParagraphBreakBehind(_ text: NSString, selection: NSRange) -> TextEdit? {
    let position = selection.location
    guard selection.length == 0, position >= 2, between(text, position - 2, position) == "\n\n" else { return nil }
    let start = position - 2
    let end = lineEnd(text, position)
    // Something on the caret's line and the pair above it is a paragraph
    // break and nothing else. On a blank line the pair may be a break Return
    // wrote and one that was already there, so both go only while a blank
    // line of the gap survives them.
    if isBlank(lines(text, position, end)) {
      if isBlank(lines(text, lineStart(text, start), start)) { return nil }
      if end >= text.length { return nil }
      if !isBlank(lines(text, end + 1, lineEnd(text, end + 1))) { return nil }
    }
    return replace(text, from: start, to: position, with: "")
  }

  // MARK: - Lists

  private static func hasText(_ line: String) -> Bool { !isBlank(line) }

  /// "* * *" and "- - -" are rules, not items.
  private static func isListItem(_ line: String) -> Bool {
    let whole = NSRange(location: 0, length: utf16Length(line))
    return listItem.firstMatch(in: line, range: whole) != nil && rule.firstMatch(in: line, range: whole) == nil
  }

  /// The spaces and tabs a line starts with.
  private static func indentLength(_ line: String) -> Int {
    line.prefix { $0 == " " || $0 == "\t" }.count
  }

  /// How many columns a line's indent spans, a tab running to the next
  /// four-column stop.
  private static func indentColumns(_ line: String) -> Int {
    line.prefix { $0 == " " || $0 == "\t" }.reduce(0) { $1 == "\t" ? $0 + 4 - $0 % 4 : $0 + 1 }
  }

  /// Tab nests the list items the caret or selection touches four spaces
  /// deeper, and Shift+Tab lifts them back out by the same step, keeping the
  /// nesting among them. Nil, for the editor to type a tab, unless the lines
  /// start at an item and hold only items, their indented lines and blanks,
  /// with neither end inside fenced code.
  static func nestListItems(
    _ text: NSString, selection: NSRange, outdent: Bool, insideFence: (Int) -> Bool
  ) -> TextEdit? {
    let selectionStart = selection.location
    let selectionEnd = NSMaxRange(selection)
    // A selection that ends at the start of a line leaves that line be.
    let start = lineStart(text, selectionStart)
    let end = lineEnd(text, max(start, selectionEnd - 1))
    // A line separator breaks a line as \n does, and each line keeps the
    // break it had.
    var lines: [String] = []
    var breaks: [String] = []
    var current = ""
    for character in between(text, start, end) {
      if character == "\n" || character == "\u{2028}" {
        lines.append(current)
        breaks.append(String(character))
        current = ""
      } else {
        current.append(character)
      }
    }
    lines.append(current)

    let filled = lines.filter(hasText)
    let strayParagraph = filled.contains { line in
      !(line.first?.isWhitespace ?? true) && !isListItem(line)
    }
    guard let first = filled.first, isListItem(first), !strayParagraph, !insideFence(start), !insideFence(end)
    else { return nil }

    // Every line moves by the same step, so the nesting among them is kept.
    // Four spaces nest under any marker up to "99.", and Shift+Tab lifts no
    // further than the shallowest line can go.
    var step = 4
    if outdent { step = -filled.reduce(4) { min($0, indentColumns($1)) } }
    if step == 0 {
      return TextEdit(range: NSRange(location: selectionStart, length: 0), replacement: "", selection: selection)
    }
    let moved = lines.map { line in
      hasText(line) ? String(repeating: " ", count: indentColumns(line) + step) + line.dropFirst(indentLength(line)) : line
    }
    var nested = moved[0]
    for index in 1..<moved.count { nested += breaks[index - 1] + moved[index] }

    // Neither end of the selection leaves its line, even when the indent it
    // sat in is gone.
    let nestedLength = utf16Length(nested)
    let from = max(start, selectionStart + utf16Length(moved[0]) - utf16Length(lines[0]))
    let lastStart = start + nestedLength - utf16Length(moved[moved.count - 1])
    let to = max(max(from, lastStart), selectionEnd + nestedLength - (end - start))
    var edit = replace(text, from: start, to: end, with: nested)
    edit.selection = NSRange(location: from, length: to - from)
    return edit
  }
}
