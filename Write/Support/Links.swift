import AppKit

nonisolated enum Links {
  private static let scheme = try! NSRegularExpression(pattern: "^[A-Za-z][A-Za-z0-9+.-]*:")

  /// The web or mail address a piece of copied text is, or nil.
  static func normalizedURL(_ clipboardText: String) -> String? {
    var candidate = clipboardText.trimmingCharacters(in: .whitespacesAndNewlines)
    if let lineBreak = candidate.firstIndex(where: \.isNewline) {
      candidate = candidate[..<lineBreak].trimmingCharacters(in: .whitespacesAndNewlines)
    }
    guard !candidate.isEmpty else { return nil }
    if candidate.lowercased().hasPrefix("www.") { candidate = "https://" + candidate }
    guard scheme.firstMatch(in: candidate, range: NSRange(location: 0, length: (candidate as NSString).length)) != nil,
      let url = URL(string: candidate), let urlScheme = url.scheme?.lowercased()
    else { return nil }
    let isWeb = urlScheme == "http" || urlScheme == "https" || urlScheme == "ftp"
    if isWeb && (url.host ?? "").isEmpty { return nil }
    if !isWeb && urlScheme != "mailto" { return nil }
    return url.absoluteString
  }

  /// The link a paste carries, if it is one.
  @MainActor static func url(from pasteboard: NSPasteboard) -> String? {
    if let urls = pasteboard.readObjects(forClasses: [NSURL.self]) as? [URL] {
      for url in urls {
        if let normalized = normalizedURL(url.absoluteString) { return normalized }
      }
    }
    return pasteboard.string(forType: .string).flatMap(normalizedURL)
  }
}
