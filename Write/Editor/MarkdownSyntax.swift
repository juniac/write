import Foundation

/// A run of UTF-16 units in a line.
nonisolated struct Span: Equatable, Sendable {
  var start: Int
  var length: Int
  var end: Int { start + length }
}

nonisolated enum InlineKind: Sendable {
  case bold, italic, strikethrough, link
}

/// One piece of inline Markdown: its content, the markers around it, and for
/// a link its destination.
nonisolated struct InlineMarkup: Equatable, Sendable {
  var kind: InlineKind
  var content: Span
  var opening: Span
  var closing: Span
  var destination = Span(start: 0, length: 0)

  /// From the opening marker's first unit to past the closing marker's last.
  var whole: Span { Span(start: opening.start, length: closing.end - opening.start) }
}

/// The Markdown Write reads in a line. Offsets are UTF-16 units into the line,
/// as the text storage counts them. This is the single source of truth for
/// inline spans: the styler hides markers with it, and the document finds
/// what the caret sits in.
nonisolated enum MarkdownSyntax {
  private static func regex(_ pattern: String) -> NSRegularExpression {
    // The patterns are literals in this file, so a failure is a typo here.
    try! NSRegularExpression(pattern: pattern)
  }

  private static let openingFence = regex("^ {0,3}(?:(`{3,})[^`]*|(~{3,}).*)$")
  private static let closingFence = regex("^ {0,3}(`{3,}|~{3,})\\s*$")
  private static let thematicBreak = regex("^\\s{0,3}([-*_])(?:\\s*\\1){2,}\\s*$")
  private static let codeSpan = regex("`([^`]+)`")
  private static let boldItalic = regex("(?<!\\*)\\*\\*\\*(?![\\s*])(.*?[^\\s*])\\*\\*\\*(?!\\*)")
  private static let bold = regex("\\*\\*(.+?)\\*\\*|(?<!\\w)__(.+?)__(?!\\w)")
  private static let italic = regex(
    "(?<!\\*)\\*(?![\\s*])([^*\\n]*[^\\s*])\\*(?!\\*)|(?<!\\w)_([^_\\n]+)_(?!\\w)")
  private static let strike = regex("(?<!~)~~(?![\\s~])(.*?[^\\s~])~~(?!~)")
  private static let link = regex("\\[([^\\]]+)\\]\\(((?:\\\\.|\\([^()]*\\)|[^()])+)\\)")
  private static let escapedPunctuation = regex("\\\\([!-/:-@\\[-`{-~])")
  private static let headingPrefix = regex("^#{1,6}[ \\t]+")
  private static let blockPrefix = regex(
    "^((?:[ \\t]{0,3}>[ \\t]?)+)?([ \\t]*(?:[-+*]|\\d{1,9}[.)])[ \\t]+(?:\\[[ xX]\\][ \\t]+)?)?")

  private static func whole(_ text: NSString) -> NSRange { NSRange(location: 0, length: text.length) }

  private static func span(_ range: NSRange) -> Span {
    Span(start: range.location, length: range.length)
  }

  /// The first unit past the leading spaces and tabs, or 0.
  static func firstNonBlank(_ text: NSString) -> unichar {
    for index in 0..<text.length {
      let unit = text.character(at: index)
      if unit != 0x20 && unit != 0x09 { return unit }
    }
    return 0
  }

  /// Three or more backticks or tildes, indented at most three spaces. An info
  /// string may follow, but a backtick fence's may not hold a backtick:
  /// "```code```" is inline code. 0 when the line opens no fence.
  static func openingFenceLength(_ text: NSString) -> Int {
    let first = firstNonBlank(text)
    guard first == 0x60 || first == 0x7E,
      let match = openingFence.firstMatch(in: text as String, range: whole(text))
    else { return 0 }
    let backticks = match.range(at: 1)
    let tildes = match.range(at: 2)
    return max(backticks.location == NSNotFound ? 0 : backticks.length,
               tildes.location == NSNotFound ? 0 : tildes.length)
  }

  /// At least as many of the same fence character as opened it, and nothing after.
  static func closesFence(_ text: NSString, openingLength: Int, tildes: Bool) -> Bool {
    let first = firstNonBlank(text)
    guard first == (tildes ? 0x7E : 0x60),
      let match = closingFence.firstMatch(in: text as String, range: whole(text))
    else { return false }
    return match.range(at: 1).length >= openingLength
  }

  /// A line of three or more -, * or _ (spaces allowed between) is a rule, not
  /// emphasis: "***" and "___" draw a line.
  static func isThematicBreak(_ text: NSString) -> Bool {
    var first: unichar = 0
    for index in 0..<text.length {
      let unit = text.character(at: index)
      if unit != 0x20 && unit != 0x09 && !(0x0A...0x0D).contains(unit) {
        first = unit
        break
      }
    }
    guard first == 0x2D || first == 0x2A || first == 0x5F else { return false }
    return thematicBreak.firstMatch(in: text as String, range: whole(text)) != nil
  }

  private static func isEscaped(_ text: NSString, at position: Int) -> Bool {
    var backslashes = 0
    var index = position - 1
    while index >= 0 && text.character(at: index) == 0x5C {
      backslashes += 1
      index -= 1
    }
    return backslashes % 2 != 0
  }

  /// Inline code spans, backticks included.
  static func codeSpans(_ text: NSString) -> [Span] {
    var spans: [Span] = []
    var from = 0
    let length = text.length
    while from < length {
      let found = text.range(of: "`", options: .literal, range: NSRange(location: from, length: length - from))
      guard found.location != NSNotFound else { break }
      from = found.location
      // Backslashes escape opening backticks in prose, but are literal once
      // inside code, including immediately before the closing backtick.
      if isEscaped(text, at: from) {
        from += 1
        continue
      }
      guard let match = codeSpan.firstMatch(
        in: text as String, options: .anchored, range: NSRange(location: from, length: length - from))
      else {
        from += 1
        continue
      }
      spans.append(span(match.range))
      from = NSMaxRange(match.range)
    }
    return spans
  }

  static func inlineMarkup(_ text: NSString) -> [InlineMarkup] {
    // Each pattern needs its markers somewhere in the line, so one pass over
    // the line says which patterns are worth running at all.
    let length = text.length
    var asterisks = false, doubleAsterisks = false, tripleAsterisks = false
    var underscores = false, doubleUnderscores = false, tildes = false, brackets = false
    withUnsafeTemporaryAllocation(of: unichar.self, capacity: max(length, 1)) { units in
      guard let base = units.baseAddress else { return }
      text.getCharacters(base, range: NSRange(location: 0, length: length))
      var previous: unichar = 0
      var beforePrevious: unichar = 0
      for index in 0..<length {
        let unit = units[index]
        switch unit {
        case 0x2A:
          asterisks = true
          if previous == 0x2A {
            doubleAsterisks = true
            if beforePrevious == 0x2A { tripleAsterisks = true }
          }
        case 0x5F:
          underscores = true
          if previous == 0x5F { doubleUnderscores = true }
        case 0x7E:
          if previous == 0x7E { tildes = true }
        case 0x28:
          if previous == 0x5D { brackets = true }
        default:
          break
        }
        beforePrevious = previous
        previous = unit
      }
    }
    guard asterisks || underscores || tildes || brackets else { return [] }
    if isThematicBreak(text) { return [] }

    var markup: [InlineMarkup] = []
    // Inline code is literal, so a `*`, `_` or `[` inside backticks is not a
    // marker: `default_line_height` keeps its underscores. Markup whose
    // markers land in a code span is dropped; markup that merely wraps one
    // (**bold with `code` inside**) still applies. A backslash escapes a
    // marker, as it does a backtick.
    let code = codeSpans(text)
    func append(_ item: InlineMarkup) -> Bool {
      for marker in [item.opening, item.closing] {
        if isEscaped(text, at: marker.start) { return false }
        for span in code where marker.start < span.end && span.start < marker.end { return false }
      }
      markup.append(item)
      return true
    }

    // "***word***" is bold and italic at once, as Cmd+B then Cmd+I writes it:
    // the outer two asterisks of each run are bold, the inner one italic. Its
    // runs are then masked so the patterns below do not split them again.
    var unclaimed = text
    if tripleAsterisks {
      let masked = NSMutableString(string: text)
      var claimed = false
      for match in boldItalic.matches(in: text as String, range: whole(text)) {
        let all = span(match.range)
        let item = InlineMarkup(
          kind: .bold, content: Span(start: all.start + 2, length: all.length - 4),
          opening: Span(start: all.start, length: 2), closing: Span(start: all.end - 2, length: 2))
        guard append(item) else { continue }
        markup.append(InlineMarkup(
          kind: .italic, content: span(match.range(at: 1)),
          opening: Span(start: all.start + 2, length: 1), closing: Span(start: all.end - 3, length: 1)))
        for index in [all.start, all.start + 1, all.start + 2, all.end - 3, all.end - 2, all.end - 1] {
          masked.replaceCharacters(in: NSRange(location: index, length: 1), with: "\u{FFFC}")
        }
        claimed = true
      }
      if claimed { unclaimed = masked }
    }
    let source = unclaimed as String
    let range = whole(unclaimed)

    // Underscores only delimit emphasis at a word boundary, so identifiers
    // such as snake_case_name read as themselves. Asterisks delimit anywhere.
    if doubleAsterisks || doubleUnderscores {
      for match in bold.matches(in: source, range: range) {
        let all = span(match.range)
        let content = match.range(at: 1).location != NSNotFound ? match.range(at: 1) : match.range(at: 2)
        _ = append(InlineMarkup(
          kind: .bold, content: span(content),
          opening: Span(start: all.start, length: 2), closing: Span(start: all.end - 2, length: 2)))
      }
    }

    // An asterisk delimiter may not be followed (opening) or preceded
    // (closing) by whitespace, so `* first *important* point` keeps its bullet
    // and `2 * 3 * 4` stays literal instead of pairing stray asterisks.
    if asterisks || underscores {
      for match in italic.matches(in: source, range: range) {
        let all = span(match.range)
        let content = match.range(at: 1).location != NSNotFound ? match.range(at: 1) : match.range(at: 2)
        _ = append(InlineMarkup(
          kind: .italic, content: span(content),
          opening: Span(start: all.start, length: 1), closing: Span(start: all.end - 1, length: 1)))
      }
    }

    // Exactly two tildes, opening before text and closing after it.
    if tildes {
      for match in strike.matches(in: source, range: range) {
        let all = span(match.range)
        _ = append(InlineMarkup(
          kind: .strikethrough, content: span(match.range(at: 1)),
          opening: Span(start: all.start, length: 2), closing: Span(start: all.end - 2, length: 2)))
      }
    }

    if brackets {
      for match in link.matches(in: source, range: range) {
        let all = span(match.range)
        let content = span(match.range(at: 1))
        _ = append(InlineMarkup(
          kind: .link, content: content,
          opening: Span(start: all.start, length: 1),
          closing: Span(start: content.end, length: all.end - content.end),
          destination: span(match.range(at: 2))))
      }
    }
    return markup
  }

  /// The destination of the link whose text holds the position, or nil.
  static func linkURL(in text: NSString, at position: Int) -> String? {
    guard position >= 0 && position < text.length else { return nil }
    for item in inlineMarkup(text)
    where item.kind == .link && position >= item.content.start && position < item.content.end {
      // Markdown escapes punctuation in a destination, as the editor does
      // for parentheses; show the URL itself.
      let destination = text.substring(
        with: NSRange(location: item.destination.start, length: item.destination.length))
      return escapedPunctuation.stringByReplacingMatches(
        in: destination, range: NSRange(location: 0, length: (destination as NSString).length),
        withTemplate: "$1")
    }
    return nil
  }

  /// How many units open a line before its text: a heading's hashes, a
  /// quote's ">", a list's marker and task box, and the spaces around them.
  /// Its wrapped lines line up after them.
  static func hangingIndentLength(_ text: NSString) -> Int {
    let first = firstNonBlank(text)
    if first == 0x23, let match = headingPrefix.firstMatch(in: text as String, range: whole(text)) {
      return match.range.length
    }
    let isDigit = (0x30...0x39).contains(first)
    guard first == 0x3E || first == 0x2D || first == 0x2B || first == 0x2A || isDigit,
      let match = blockPrefix.firstMatch(in: text as String, range: whole(text))
    else { return 0 }
    return match.range.length
  }

  /// A heading's text as it reads, without the markers around its markup or
  /// a link's destination.
  static func shownText(_ text: NSString) -> String {
    var marker = [Bool](repeating: false, count: text.length)
    for item in inlineMarkup(text) {
      for span in [item.opening, item.closing] {
        for index in span.start..<span.end { marker[index] = true }
      }
    }
    var shown: [unichar] = []
    for index in 0..<text.length where !marker[index] && text.character(at: index) != 0x60 {
      shown.append(text.character(at: index))
    }
    return String(utf16CodeUnits: shown, count: shown.count)
  }
}
