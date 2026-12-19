import AppKit
import Observation

/// Find, and find and replace, across the top of the window. The matches
/// follow the writer's edits without taking the caret; only the field and
/// the next and previous buttons select a match.
@Observable
final class FindBarModel {
  private(set) var isOpen = false
  private(set) var showsReplace = false
  private(set) var countText = ""
  /// Goes up each time the search field should take the keyboard.
  private(set) var focusRequest = 0
  var replacement = ""
  /// Searching a long document for each letter typed makes typing a word
  /// stall, so the search waits until the typing pauses.
  var query = "" {
    didSet { if query != oldValue { searchDelay.start() } }
  }

  @ObservationIgnored weak var editor: EditorTextView?
  @ObservationIgnored private var matches = SearchMatches()
  @ObservationIgnored private let searchDelay = Debouncer(.milliseconds(150))
  /// Writing with the bar open would otherwise search the whole document at
  /// each keystroke.
  @ObservationIgnored private let editDelay = Debouncer(.milliseconds(150))

  init() {
    searchDelay.action = { [weak self] in self?.search(selectingMatch: true) }
    editDelay.action = { [weak self] in self?.search(selectingMatch: false) }
  }

  private var queryLength: Int { (query as NSString).length }

  /// Shows the bar, with the replace row too when asked, and puts the writer
  /// in the search field.
  func open(withReplace: Bool) {
    isOpen = true
    if withReplace { showsReplace = true }
    // A search still waiting in an open bar lands on its first match.
    search(selectingMatch: searchDelay.isActive)
    focusRequest += 1
  }

  /// Hides the bar and its highlights and returns the writer to the text.
  func dismiss() {
    searchDelay.stop()
    editDelay.stop()
    guard let editor else { return }
    editor.window?.makeFirstResponder(editor)
    isOpen = false
    showsReplace = false
    editor.setSearchHighlights([])
    editor.setSelectedRange(NSRange(location: NSMaxRange(editor.selectedRange()), length: 0))
  }

  func step(_ direction: Int) {
    // A pending search lands on its first match, which is where the writer
    // meant to go, rather than one past it.
    if searchDelay.isActive {
      search(selectingMatch: true)
      return
    }
    flushSearch()
    guard matches.count > 0 else { return }
    matches.step(direction)
    showCurrent(selectingMatch: true)
  }

  /// Typing in the search field waits for a pause before searching, so
  /// anything that acts on the matches catches up with the field first.
  private func flushSearch() {
    if searchDelay.isActive {
      search(selectingMatch: true)
    } else if editDelay.isActive {
      search(selectingMatch: false)
    }
  }

  private func search(selectingMatch: Bool) {
    searchDelay.stop()
    editDelay.stop()
    guard let editor else { return }
    matches.update(starts: editor.document.searchMatches(query), queryLength: queryLength, selectFirst: selectingMatch)
    showCurrent(selectingMatch: selectingMatch)
  }

  private func showCurrent(selectingMatch: Bool) {
    let start = matches.currentStart
    if selectingMatch && start >= 0 {
      let match = NSRange(location: start, length: matches.queryLength)
      editor?.setSelectedRange(match)
      editor?.scrollRangeToVisible(match)
    }
    countText = matches.countText
    updateHighlights()
  }

  /// Only the matches in view are drawn: a short query in a long document
  /// can match hundreds of thousands of times.
  func updateHighlights() {
    guard let editor else { return }
    guard isOpen, matches.count > 0 else {
      editor.setSearchHighlights([])
      return
    }
    let visible = editor.visibleCharacterRange
    editor.setSearchHighlights(matches.highlights(from: visible.location, through: NSMaxRange(visible)))
  }

  /// The matches no longer fit the text, so their highlights go until the
  /// search that follows the edits.
  func documentChanged() {
    guard isOpen else { return }
    editor?.setSearchHighlights([])
    editDelay.start()
  }

  /// Carries on past what was just written, so a replacement the query also
  /// matches is not found again.
  func replaceCurrent() {
    flushSearch()
    let start = matches.currentStart
    guard let editor, start >= 0 else { return }
    let length = matches.queryLength
    editor.apply(MarkdownEdits.replace(editor.document.text, from: start, to: start + length, with: replacement))
    editDelay.stop()
    matches.update(starts: editor.document.searchMatches(query), queryLength: length, selectFirst: false)
    matches.setCurrent(atOrAfter: start + (replacement as NSString).length)
    showCurrent(selectingMatch: true)
  }

  /// One replacement over the span of every match, so a single undo takes
  /// them all back.
  func replaceAll() {
    flushSearch()
    guard let editor, matches.count > 0 else { return }
    let text = editor.document.text
    let length = matches.queryLength
    let all = matches.highlights(from: 0, through: text.length, limit: matches.count)
    guard let first = all.first?.start else { return }
    var replaced = ""
    var position = first
    for match in all {
      replaced += text.substring(with: NSRange(location: position, length: match.start - position)) + replacement
      position = match.start + length
    }
    editor.apply(MarkdownEdits.replace(text, from: first, to: position, with: replaced))
    search(selectingMatch: false)
  }
}
