import Foundation

/// Finds a query in text ignoring case and, for the query's plain Latin and
/// Greek letters, diacritics: "tara" finds "țară". An accented letter in the
/// query matches only itself, though ş and ș, ţ and ț count as one. Folding
/// keeps one UTF-16 unit per unit, so offsets and lengths are the text's own.
nonisolated enum SearchFolding {
  /// Each UTF-16 unit case-folded and, for Latin and Greek letters, stripped
  /// of its canonical diacritics: 'Ț' becomes 't'. Other scripts keep their
  /// marks, since there they tell letters apart (и and й, か and が), and
  /// Hangul syllables would fold to their first jamo. Surrogates map to
  /// themselves here and are folded in pairs by `folded`. Built on the first
  /// search, as it is 128 KB that a session without one never needs.
  private static let table: [unichar] = {
    var folded = [unichar](repeating: 0, count: 0x10000)
    // The Latin and Greek units, found in one pass over every unit.
    var units: [unichar] = Array(0..<0xD800) + Array(0xE000...0xFFFF)
    let everything = NSString(characters: &units, length: units.count)
    var strips = [Bool](repeating: false, count: 0x10000)
    let script = try! NSRegularExpression(pattern: "[\\p{Latin}\\p{Greek}]+")
    for match in script.matches(in: everything as String, range: NSRange(location: 0, length: everything.length)) {
      for index in match.range.location..<NSMaxRange(match.range) { strips[Int(units[index])] = true }
    }

    for unit in 0..<0x10000 {
      guard let scalar = Unicode.Scalar(UInt32(unit)) else {
        folded[unit] = unichar(unit)
        continue
      }
      let caseFolded = caseFold(scalar)
      var result = caseFolded
      if strips[unit], let base = String(caseFolded).decomposedStringWithCanonicalMapping.unicodeScalars.first,
        base != caseFolded, base.value < 0x10000 {
        result = caseFold(base)
      }
      folded[unit] = unichar(result.value)
    }
    // A stroke or a missing dot is part of the letter, not a mark on it, so
    // these have no decomposition to strip.
    let plain: [unichar: unichar] = [0x0142: 0x6C, 0x0111: 0x64, 0x00F8: 0x6F, 0x0127: 0x68, 0x0131: 0x69]
    for index in folded.indices {
      if let replacement = plain[folded[index]] { folded[index] = replacement }
    }
    // A space in the query finds a non-breaking one too, and a line
    // separator reads as a line break.
    folded[0x00A0] = 0x20
    folded[0x2028] = 0x0A
    folded[0x2029] = 0x0A
    return folded
  }()

  /// One scalar's case folding, when it stays one scalar of the same width.
  private static func caseFold(_ scalar: Unicode.Scalar) -> Unicode.Scalar {
    // Lowercasing leaves these two apart from the letters they fold to.
    if scalar.value == 0x017F { return "s" }
    if scalar.value == 0x03C2 { return "\u{03C3}" }
    let lowered = scalar.properties.lowercaseMapping.unicodeScalars
    guard lowered.count == 1, let folded = lowered.first, (folded.value < 0x10000) == (scalar.value < 0x10000)
    else { return scalar }
    return folded
  }

  /// Romanian is written with ș and ț but much text has the older ş and ţ.
  private static func commaBelow(_ unit: unichar) -> unichar {
    switch unit {
    case 0x015F: 0x0219
    case 0x0163: 0x021B
    default: unit
    }
  }

  private static func caseFold(_ unit: unichar) -> unichar {
    guard let scalar = Unicode.Scalar(UInt32(unit)) else { return unit }
    return unichar(caseFold(scalar).value)
  }

  /// The text folded unit by unit through the table, then each surrogate
  /// pair case-folded as the one letter it encodes, which stays a pair.
  static func folded(_ text: NSString) -> [unichar] {
    let length = text.length
    var units = [unichar](repeating: 0, count: length)
    text.getCharacters(&units, range: NSRange(location: 0, length: length))
    let table = table
    var hasSurrogates = false
    for index in 0..<length {
      let unit = units[index]
      if unit & 0xF800 == 0xD800 { hasSurrogates = true } else { units[index] = table[Int(unit)] }
    }
    guard hasSurrogates else { return units }
    var index = 0
    while index + 1 < length {
      let high = units[index]
      let low = units[index + 1]
      if high & 0xFC00 == 0xD800 && low & 0xFC00 == 0xDC00 {
        let value = 0x10000 + (UInt32(high) - 0xD800) << 10 + (UInt32(low) - 0xDC00)
        if let scalar = Unicode.Scalar(value) {
          let folded = caseFold(scalar).value - 0x10000
          units[index] = unichar(0xD800 + (folded >> 10))
          units[index + 1] = unichar(0xDC00 + (folded & 0x3FF))
        }
        index += 2
      } else {
        index += 1
      }
    }
    return units
  }

  /// Where the query occurs in the text. Matches do not overlap.
  static func findMatches(in text: NSString, query: String) -> [Int] {
    let queryText = query as NSString
    let length = queryText.length
    guard length > 0, text.length >= length else { return [] }

    let foldedQuery = folded(queryText)
    // The query's accented letters, case-folded, which the text must match
    // as written rather than folded.
    var exact: [(offset: Int, unit: unichar)] = []
    for index in 0..<length {
      let unit = queryText.character(at: index)
      let caseFolded = caseFold(unit)
      if unit & 0xF800 != 0xD800 && foldedQuery[index] != caseFolded {
        exact.append((index, commaBelow(caseFolded)))
      }
    }

    let foldedText = folded(text)
    var matches: [Int] = []
    let first = foldedQuery[0]
    let last = foldedText.count - length
    var from = 0
    foldedText.withUnsafeBufferPointer { haystack in
      foldedQuery.withUnsafeBufferPointer { needle in
        while from <= last {
          if haystack[from] != first {
            from += 1
            continue
          }
          var matched = true
          for offset in 1..<length where haystack[from + offset] != needle[offset] {
            matched = false
            break
          }
          if matched {
            matched = exact.allSatisfy { commaBelow(caseFold(text.character(at: from + $0.offset))) == $0.unit }
          }
          if matched {
            matches.append(from)
            from += length
          } else {
            from += 1
          }
        }
      }
    }
    return matches
  }
}
