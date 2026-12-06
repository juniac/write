import AppKit

nonisolated extension NSAttributedString.Key {
  /// A Markdown marker the layout leaves out while the caret is elsewhere.
  static let hiddenMarker = NSAttributedString.Key("WriteHiddenMarker")
  /// A line of fenced code, its fence lines included.
  static let codeBlock = NSAttributedString.Key("WriteCodeBlock")
  /// The fence state a line was styled under, and the one it leaves behind,
  /// when either is inside a fence.
  static let fenceIn = NSAttributedString.Key("WriteFenceIn")
  static let fenceOut = NSAttributedString.Key("WriteFenceOut")
}

/// `-[NSMutableAttributedString setAttributes:range:]` as Objective-C
/// declares it, taking the dictionary as it is.
@objc private protocol AttributeSetting {
  @objc(setAttributes:range:) func setAttributes(_ attributes: NSDictionary?, range: NSRange)
}

/// Styles Markdown in a text storage, a paragraph at a time. An edit restyles
/// the paragraphs it touched and carries on only while the fence state it
/// leaves differs from the one the next paragraph was styled under, so typing
/// costs the lines it changed, not the document.
///
/// Inside a fence the state is 1 plus twice the fence characters past three
/// that opened it, plus one for tildes, since only a fence of the same
/// character at least that long closes it.
final class MarkdownStyler {
  private enum Tint: UInt8 { case text, marker, quote, link }

  private struct Face: OptionSet {
    let rawValue: UInt8
    static let bold = Face(rawValue: 1)
    static let italic = Face(rawValue: 2)
    static let strike = Face(rawValue: 4)
    static let underline = Face(rawValue: 8)
    static let code = Face(rawValue: 16)
    static let hidden = Face(rawValue: 32)
  }

  /// A hanging indent never takes more than this many characters of the
  /// column, so deep nesting in a narrow window still leaves room for text.
  private static let maximumHangingCharacters = 16
  private static let lineHeightMultiple: CGFloat = 1.4

  private static let heading = try! NSRegularExpression(pattern: "^(#{1,6})(\\s+)(.*)$")
  private static let quote = try! NSRegularExpression(
    pattern: "^((?:\\s*>)+\\s?)((?:[-+*]|\\d+[.)])\\s+)?(.*)$")
  private static let listItem = try! NSRegularExpression(pattern: "^(\\s*(?:[-+*]|\\d+[.)])\\s+)(.*)$")

  /// Where the caret is, so the markup it sits in shows its markers.
  private(set) var caret = -1
  private(set) var theme: Theme
  private var fonts: [NSFont] = []
  private(set) var characterWidth: CGFloat = 0
  private(set) var lineHeight: CGFloat = 0
  private var baselineOffset: CGFloat = 0
  /// Kept as the dictionaries AppKit takes, so a run is set without
  /// converting its attributes again.
  private var attributeCache: [UInt64: NSDictionary] = [:]
  private var paragraphStyles: [Int: NSParagraphStyle] = [:]
  private var faces: [Face] = []
  private var tints: [Tint] = []

  init(settings: EditorSettings) {
    theme = settings.theme
    configure(settings: settings)
  }

  /// Takes the font, text size, and theme; the caller restyles afterwards.
  func configure(settings: EditorSettings) {
    theme = settings.theme
    fonts = [
      settings.font(bold: false, italic: false), settings.font(bold: true, italic: false),
      settings.font(bold: false, italic: true), settings.font(bold: true, italic: true),
    ]
    let regular = fonts[0]
    characterWidth = ("0" as NSString).size(withAttributes: [.font: regular]).width
    let natural = NSLayoutManager().defaultLineHeight(for: regular)
    lineHeight = (natural * MarkdownStyler.lineHeightMultiple).rounded()
    // A fixed line height leaves its extra space above the text; half of it
    // goes back below.
    baselineOffset = ((lineHeight - natural) / 2).rounded(.down)
    attributeCache.removeAll()
    paragraphStyles.removeAll()
  }

  var regularFont: NSFont { fonts[0] }

  /// What newly typed text looks like until it is styled.
  var baseAttributes: [NSAttributedString.Key: Any] {
    attributes(tint: .text, face: [], indent: 0, codeBlock: false, fenceIn: 0, fenceOut: 0)
      as? [NSAttributedString.Key: Any] ?? [:]
  }

  // MARK: - Restyling

  func restyleAll(_ storage: NSTextStorage) {
    let text = storage.string as NSString
    storage.beginEditing()
    var position = 0
    var state = 0
    while position < text.length {
      let paragraph = text.paragraphRange(for: NSRange(location: position, length: 0))
      state = style(paragraph, in: storage, stateIn: state)
      position = NSMaxRange(paragraph)
    }
    storage.endEditing()
  }

  /// Restyles after the characters in `editedRange` changed. Called while
  /// the storage processes the edit, when attributes may still change.
  /// Returns the range that was restyled.
  func restyle(_ storage: NSTextStorage, editedRange: NSRange) -> NSRange {
    // The caret follows the edit; the selection has not caught up yet.
    caret = NSMaxRange(editedRange)
    let text = storage.string as NSString
    let edited = text.paragraphRange(for: editedRange)
    var position = edited.location
    var state = fenceState(before: position, in: storage)
    while position < text.length {
      let paragraph = text.paragraphRange(for: NSRange(location: position, length: 0))
      if position >= NSMaxRange(edited) && storedState(.fenceIn, at: position, in: storage) == state {
        break
      }
      state = style(paragraph, in: storage, stateIn: state)
      position = NSMaxRange(paragraph)
    }
    return NSRange(location: edited.location, length: position - edited.location)
  }

  /// Shows the markers of the markup the caret entered and hides those it
  /// left. Only the two lines involved can change, and only when a marker's
  /// visibility does.
  func moveCaret(to position: Int, in storage: NSTextStorage) {
    let previous = caret
    caret = position
    let text = storage.string as NSString
    var restyled: [NSRange] = []
    for location in [previous, position] where location >= 0 && location <= text.length {
      let paragraph = text.paragraphRange(for: NSRange(location: location, length: 0))
      guard paragraph.length > 0, !restyled.contains(paragraph),
        storage.attribute(.codeBlock, at: paragraph.location, effectiveRange: nil) == nil
      else { continue }
      let line = text.substring(with: contents(of: paragraph, in: text)) as NSString
      let before = previous - paragraph.location
      let after = position - paragraph.location
      let changes = MarkdownSyntax.inlineMarkup(line).contains { item in
        (before >= item.opening.start && before <= item.closing.end)
          != (after >= item.opening.start && after <= item.closing.end)
      }
      guard changes else { continue }
      restyled.append(paragraph)
    }
    guard !restyled.isEmpty else { return }
    storage.beginEditing()
    for paragraph in restyled {
      _ = style(paragraph, in: storage, stateIn: fenceState(before: paragraph.location, in: storage))
      // Styling put the editor font on everything; characters it lacks, such
      // as Hangul, need their fallback font back before the next layout.
      storage.fixFontAttribute(in: paragraph)
    }
    storage.endEditing()
  }

  // MARK: - Fence state

  private func storedState(_ key: NSAttributedString.Key, at position: Int, in storage: NSTextStorage) -> Int {
    (storage.attribute(key, at: position, effectiveRange: nil) as? Int) ?? 0
  }

  /// The state the paragraph before `position` left behind.
  func fenceState(before position: Int, in storage: NSTextStorage) -> Int {
    position > 0 ? storedState(.fenceOut, at: position - 1, in: storage) : 0
  }

  /// A fence line itself is only code on its inner side: past an opening
  /// fence's backticks or tildes, or anywhere before the end of a closing one.
  func isInsideFence(_ position: Int, in storage: NSTextStorage) -> Bool {
    let text = storage.string as NSString
    let location = min(max(position, 0), text.length)
    let paragraph = text.paragraphRange(for: NSRange(location: location, length: 0))
    let stateIn = fenceState(before: paragraph.location, in: storage)
    // The empty last line has no characters to carry a state of its own.
    let stateOut = paragraph.length > 0 ? storedState(.fenceOut, at: paragraph.location, in: storage) : stateIn
    let offset = location - paragraph.location
    if stateOut >= 1 && stateIn == 0 {
      let line = text.substring(with: contents(of: paragraph, in: text)) as NSString
      let mark = line.rangeOfCharacter(from: CharacterSet(charactersIn: "`~")).location
      return mark != NSNotFound && offset >= mark + 3
    }
    if stateIn >= 1 && stateOut == 0 {
      return offset < contents(of: paragraph, in: text).length
    }
    return stateOut >= 1
  }

  /// Whether the line holding the position is fenced code, fence lines included.
  func isFencedCode(_ position: Int, in storage: NSTextStorage) -> Bool {
    let text = storage.string as NSString
    let location = min(max(position, 0), text.length)
    let paragraph = text.paragraphRange(for: NSRange(location: location, length: 0))
    if paragraph.length == 0 { return fenceState(before: paragraph.location, in: storage) >= 1 }
    return storage.attribute(.codeBlock, at: paragraph.location, effectiveRange: nil) != nil
  }

  // MARK: - One paragraph

  private func contents(of paragraph: NSRange, in text: NSString) -> NSRange {
    var contentsEnd = 0
    text.getParagraphStart(nil, end: nil, contentsEnd: &contentsEnd, for: NSRange(location: paragraph.location, length: 0))
    return NSRange(location: paragraph.location, length: contentsEnd - paragraph.location)
  }

  /// Styles the paragraph, its terminator included, and returns the fence
  /// state it leaves behind.
  private func style(_ paragraph: NSRange, in storage: NSTextStorage, stateIn: Int) -> Int {
    let text = storage.string as NSString
    let contentRange = contents(of: paragraph, in: text)
    let line = text.substring(with: contentRange) as NSString

    // A fenced run of code is literal from its opening fence through its
    // closing one, so no markup runs inside it.
    if stateIn >= 1 {
      let fence = stateIn - 1
      let closing = MarkdownSyntax.closesFence(line, openingLength: fence / 2 + 3, tildes: fence % 2 == 1)
      let stateOut = closing ? 0 : stateIn
      set(
        attributes(tint: closing ? .marker : .text, face: [], indent: 0, codeBlock: true,
                   fenceIn: stateIn, fenceOut: stateOut),
        range: paragraph, in: storage)
      return stateOut
    }
    let opening = MarkdownSyntax.openingFenceLength(line)
    if opening > 0 {
      let tildes = MarkdownSyntax.firstNonBlank(line) == 0x7E
      let stateOut = 1 + (opening - 3) * 2 + (tildes ? 1 : 0)
      set(
        attributes(tint: .marker, face: [], indent: 0, codeBlock: true, fenceIn: 0, fenceOut: stateOut),
        range: paragraph, in: storage)
      return stateOut
    }

    let length = line.length
    let indent = min(MarkdownSyntax.hangingIndentLength(line), MarkdownStyler.maximumHangingCharacters)
    guard length > 0 else {
      set(
        attributes(tint: .text, face: [], indent: 0, codeBlock: false, fenceIn: 0, fenceOut: 0),
        range: paragraph, in: storage)
      return 0
    }
    faces = [Face](repeating: [], count: length)
    tints = [Tint](repeating: .text, count: length)
    styleBlockMarkers(line)
    if line.rangeOfCharacter(from: MarkdownStyler.inlineMarkers).location != NSNotFound {
      let caretOffset = caret >= paragraph.location && caret <= NSMaxRange(contentRange)
        ? caret - paragraph.location : -1
      styleInline(line, caretOffset: caretOffset)
    }

    // One run for each stretch that shares a look. The terminator takes the
    // plain look, as a background or an underline on it would run on to the
    // end of the line.
    var start = 0
    while start < length {
      var end = start + 1
      while end < length && faces[end] == faces[start] && tints[end] == tints[start] { end += 1 }
      set(
        attributes(tint: tints[start], face: faces[start], indent: indent, codeBlock: false,
                   fenceIn: 0, fenceOut: 0),
        range: NSRange(location: paragraph.location + start, length: end - start), in: storage)
      start = end
    }
    if NSMaxRange(paragraph) > NSMaxRange(contentRange) {
      set(
        attributes(tint: .text, face: [], indent: indent, codeBlock: false, fenceIn: 0, fenceOut: 0),
        range: NSRange(location: NSMaxRange(contentRange), length: NSMaxRange(paragraph) - NSMaxRange(contentRange)),
        in: storage)
    }
    return 0
  }

  private static let inlineMarkers = CharacterSet(charactersIn: "`*_[~")

  private func set(_ range: NSRange, tint: Tint, face: Face) {
    guard range.location != NSNotFound else { return }
    for index in range.location..<NSMaxRange(range) {
      tints[index] = tint
      faces[index] = face
    }
  }

  private func styleBlockMarkers(_ line: NSString) {
    let length = line.length
    var first = 0
    let whitespace = CharacterSet.whitespacesAndNewlines
    while first < length, let scalar = Unicode.Scalar(line.character(at: first)), whitespace.contains(scalar) {
      first += 1
    }
    guard first < length else { return }
    let firstUnit = line.character(at: first)
    let source = line as String
    let whole = NSRange(location: 0, length: length)

    if first == 0 && firstUnit == 0x23,
      let match = MarkdownStyler.heading.firstMatch(in: source, range: whole) {
      set(NSRange(location: 0, length: match.range(at: 1).length + match.range(at: 2).length),
          tint: .marker, face: [])
      set(match.range(at: 3), tint: .text, face: .bold)
      return
    }
    if firstUnit == 0x3E, let match = MarkdownStyler.quote.firstMatch(in: source, range: whole) {
      // Every ">" of a nested quote, as "> >" or ">>", is a marker, and so
      // is a list's marker inside the quote.
      let list = match.range(at: 2)
      set(NSRange(location: 0, length: match.range(at: 1).length + (list.location == NSNotFound ? 0 : list.length)),
          tint: .marker, face: [])
      set(match.range(at: 3), tint: .quote, face: .italic)
    }
    let isDigit = (0x30...0x39).contains(firstUnit)
    if firstUnit == 0x2D || firstUnit == 0x2B || firstUnit == 0x2A || isDigit,
      let match = MarkdownStyler.listItem.firstMatch(in: source, range: whole) {
      set(NSRange(location: 0, length: match.range(at: 1).length), tint: .marker, face: [])
    }
    if MarkdownSyntax.isThematicBreak(line) {
      set(whole, tint: .marker, face: [])
    }
  }

  /// Inline styles merge onto what the block already set, so a heading stays
  /// bold and a quote keeps its colour under emphasis.
  private func styleInline(_ line: NSString, caretOffset: Int) {
    // Code keeps its own styling even when emphasis or a link encloses it.
    var inCode = [Bool](repeating: false, count: line.length)
    for code in MarkdownSyntax.codeSpans(line) {
      for index in code.start..<code.end {
        tints[index] = .text
        faces[index].insert(.code)
        inCode[index] = true
      }
    }

    // Outer markup first, so what it encloses has the last word: a link
    // inside bold keeps its colour. Strikethrough draws over code too.
    let markup = MarkdownSyntax.inlineMarkup(line).enumerated()
      .sorted { ($0.element.content.length, $1.offset) > ($1.element.content.length, $0.offset) }
      .map(\.element)
    for item in markup {
      for index in item.content.start..<item.content.end where !inCode[index] || item.kind == .strikethrough {
        switch item.kind {
        case .bold: faces[index].insert(.bold)
        case .italic: faces[index].insert(.italic)
        case .strikethrough: faces[index].insert(.strike)
        case .link:
          tints[index] = .link
          faces[index].insert(.underline)
        }
      }
    }

    // Last, so no enclosing style shows a marker that should be hidden.
    for item in markup {
      let atCaret = caretOffset >= item.opening.start && caretOffset <= item.closing.end
      for marker in [item.opening, item.closing] {
        for index in marker.start..<marker.end {
          tints[index] = .marker
          if !atCaret { faces[index] = .hidden }
        }
      }
    }
  }

  // MARK: - Attributes

  private func paragraphStyle(indent: Int) -> NSParagraphStyle {
    if let cached = paragraphStyles[indent] { return cached }
    let style = NSMutableParagraphStyle()
    style.minimumLineHeight = lineHeight
    style.maximumLineHeight = lineHeight
    // A wrapped list item, quote or heading continues under its text.
    style.headIndent = CGFloat(indent) * characterWidth
    paragraphStyles[indent] = style
    return style
  }

  /// Sets a run's attributes from a cached dictionary. Swift's own
  /// `setAttributes` converts the dictionary on every call, which for a
  /// whole document is most of the time a restyle takes.
  private func set(_ attributes: NSDictionary, range: NSRange, in storage: NSTextStorage) {
    unsafeBitCast(storage, to: AttributeSetting.self).setAttributes(attributes, range: range)
  }

  /// Shared dictionaries, so equal runs coalesce in the storage and a long
  /// document holds a handful of them rather than one per run.
  private func attributes(
    tint: Tint, face: Face, indent: Int, codeBlock: Bool, fenceIn: Int, fenceOut: Int
  ) -> NSDictionary {
    let key = UInt64(tint.rawValue) | UInt64(face.rawValue) << 3 | (codeBlock ? 1 << 9 : 0)
      | UInt64(indent) << 10 | UInt64(fenceIn) << 26 | UInt64(fenceOut) << 42
    if let cached = attributeCache[key] { return cached }

    let color: NSColor = switch tint {
    case .text: theme.foreground
    case .marker: theme.marker
    case .quote: theme.quote
    case .link: theme.accent
    }
    var result: [NSAttributedString.Key: Any] = [
      .font: fonts[(face.contains(.bold) ? 1 : 0) | (face.contains(.italic) ? 2 : 0)],
      .foregroundColor: color,
      .paragraphStyle: paragraphStyle(indent: indent),
      .baselineOffset: baselineOffset,
    ]
    if face.contains(.strike) { result[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
    if face.contains(.underline) { result[.underlineStyle] = NSUnderlineStyle.single.rawValue }
    if face.contains(.code) { result[.backgroundColor] = theme.codeBackground }
    if face.contains(.hidden) { result[.hiddenMarker] = true }
    if codeBlock { result[.codeBlock] = true }
    if fenceIn > 0 { result[.fenceIn] = fenceIn }
    if fenceOut > 0 { result[.fenceOut] = fenceOut }
    let dictionary = result as NSDictionary
    attributeCache[key] = dictionary
    return dictionary
  }
}
