import Foundation

nonisolated enum WordCounter {
  private static let cjk = "[\\p{Han}\\p{Hiragana}\\p{Katakana}]"
  private static let letter = "[[\\p{L}\\p{N}]--\(cjk)]"
  /// Unspaced Han and kana characters count one each, and stay boundaries
  /// between the space-delimited words around them. Only letters and numbers
  /// count, so 。 、 「 and the CJK radicals are not words.
  private static let word = try! NSRegularExpression(
    pattern: "[\(cjk)&&[\\p{L}\\p{N}]]|\(letter)+(?:['-]\(letter)+)*")

  static func count(_ text: String) -> Int {
    word.numberOfMatches(in: text, range: NSRange(location: 0, length: (text as NSString).length))
  }
}
