import Foundation

/// A match in view, for the editor to highlight.
nonisolated struct SearchHighlight: Equatable, Sendable {
  var start: Int
  var end: Int
  var isCurrent: Bool
}

/// The matches of a search: where each starts, which one is current, and
/// which fall in view. A one-letter query can match hundreds of thousands of
/// times in a long document, so each question here is a search, not a walk.
nonisolated struct SearchMatches: Sendable {
  private(set) var starts: [Int] = []
  private(set) var queryLength = 0
  private(set) var currentIndex = -1

  var count: Int { starts.count }
  var currentStart: Int { currentIndex < 0 ? -1 : starts[currentIndex] }

  /// New results for the query. `selectFirst` makes the first match current;
  /// otherwise the current match is the first at or after where the current
  /// one was, so an edit moves the matches along without moving the writer.
  mutating func update(starts: [Int], queryLength: Int, selectFirst: Bool) {
    let previous = max(0, currentStart)
    self.starts = starts
    self.queryLength = queryLength
    currentIndex = selectFirst ? (starts.isEmpty ? -1 : 0) : atOrAfterWrapping(previous)
  }

  /// Steps to the next or previous match, round from either end.
  mutating func step(_ direction: Int) {
    guard !starts.isEmpty else { return }
    currentIndex = (currentIndex + direction + starts.count) % starts.count
  }

  mutating func setCurrent(atOrAfter position: Int) {
    currentIndex = atOrAfterWrapping(position)
  }

  /// The index of the first match starting at or past the position, or
  /// `count` when there is none.
  func firstIndex(atOrAfter position: Int) -> Int {
    var low = 0
    var high = starts.count
    while low < high {
      let middle = (low + high) / 2
      if starts[middle] < position { low = middle + 1 } else { high = middle }
    }
    return low
  }

  private func atOrAfterWrapping(_ position: Int) -> Int {
    guard !starts.isEmpty else { return -1 }
    let index = firstIndex(atOrAfter: position)
    return index < starts.count ? index : 0
  }

  /// The matches overlapping [first, last], at most `limit` of them.
  func highlights(from first: Int, through last: Int, limit: Int = 2000) -> [SearchHighlight] {
    var highlights: [SearchHighlight] = []
    var index = firstIndex(atOrAfter: first - queryLength + 1)
    while index < starts.count && starts[index] <= last && highlights.count < limit {
      highlights.append(SearchHighlight(start: starts[index], end: starts[index] + queryLength, isCurrent: index == currentIndex))
      index += 1
    }
    return highlights
  }

  /// "N of M", or nothing while there is no query.
  var countText: String {
    queryLength == 0 ? "" : L10n.matchCount(currentIndex + 1, of: starts.count)
  }
}
