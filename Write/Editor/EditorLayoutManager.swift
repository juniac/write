import AppKit

/// Lays the text out in TextKit 1 with holes allowed, so a long document is
/// laid out where it is looked at, and leaves hidden Markdown markers out of
/// the layout.
nonisolated final class EditorLayoutManager: NSLayoutManager, NSLayoutManagerDelegate {
  override init() {
    super.init()
    delegate = self
    allowsNonContiguousLayout = true
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  /// A hidden marker becomes a null glyph: it takes no room and draws
  /// nothing, while its characters stay in the text.
  func layoutManager(
    _ layoutManager: NSLayoutManager, shouldGenerateGlyphs glyphs: UnsafePointer<CGGlyph>,
    properties: UnsafePointer<NSLayoutManager.GlyphProperty>, characterIndexes: UnsafePointer<Int>,
    font: NSFont, forGlyphRange glyphRange: NSRange
  ) -> Int {
    guard let storage = textStorage, glyphRange.length > 0 else { return 0 }
    let count = glyphRange.length
    let first = characterIndexes[0]
    let last = characterIndexes[count - 1]
    guard first <= last, last < storage.length else { return 0 }

    var hidden: [NSRange] = []
    storage.enumerateAttribute(.hiddenMarker, in: NSRange(location: first, length: last - first + 1)) { value, range, _ in
      if value != nil { hidden.append(range) }
    }
    guard !hidden.isEmpty else { return 0 }

    var changed = Array(UnsafeBufferPointer(start: properties, count: count))
    for index in 0..<count where hidden.contains(where: { NSLocationInRange(characterIndexes[index], $0) }) {
      changed[index] = .null
    }
    setGlyphs(glyphs, properties: changed, characterIndexes: characterIndexes, font: font, forGlyphRange: glyphRange)
    return count
  }
}
