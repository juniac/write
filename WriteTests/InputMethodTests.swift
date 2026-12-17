import AppKit
import Testing
@testable import Write

@MainActor
struct InputMethodTests {
  /// Hangul arrives as marked text that is replaced syllable by syllable.
  @Test func composesHangul() {
    let document = Document()
    let view = EditorTextView(document: document)
    let none = NSRange(location: NSNotFound, length: 0)
    view.insertText("a ", replacementRange: none)
    for step in ["ㅎ", "하", "한"] {
      view.setMarkedText(step, selectedRange: NSRange(location: 1, length: 0), replacementRange: none)
      #expect(view.hasMarkedText())
      #expect(document.storage.string == "a " + step)
    }
    view.insertText("한", replacementRange: none)
    view.setMarkedText("ㄱ", selectedRange: NSRange(location: 1, length: 0), replacementRange: none)
    view.insertText("글", replacementRange: none)
    #expect(!view.hasMarkedText())
    #expect(document.storage.string == "a 한글")
    document.storage.ensureAttributesAreFixed(in: NSRange(location: 0, length: 4))
    let font = document.storage.attribute(.font, at: 2, effectiveRange: nil) as? NSFont
    #expect(font.map { CTFontGetGlyphsForCharacters($0, [0xD55C], UnsafeMutablePointer<CGGlyph>.allocate(capacity: 1), 1) } == true)
  }

  /// Restyling a line must not move the caret off the edit.
  @Test func editsInTheMiddleOfALine() {
    let document = Document()
    let view = EditorTextView(document: document)
    let none = NSRange(location: NSNotFound, length: 0)
    view.insertText("one two", replacementRange: none)
    view.insertNewline(nil)
    view.insertText("three", replacementRange: none)
    view.setSelectedRange(NSRange(location: 3, length: 0))
    view.insertText("X", replacementRange: none)
    #expect(document.storage.string == "oneX two\nthree")
    #expect(view.selectedRange() == NSRange(location: 4, length: 0))
    view.insertText("Y", replacementRange: none)
    #expect(document.storage.string == "oneXY two\nthree")
    view.deleteBackward(nil)
    view.deleteBackward(nil)
    #expect(document.storage.string == "one two\nthree")
    #expect(view.selectedRange() == NSRange(location: 3, length: 0))
  }

  @Test func deletesTheLineOnCommandDelete() throws {
    // The test host reads the writer's own settings, where the key may differ.
    guard ShortcutStore.shared.shortcut(for: .deleteLine) == Command.deleteLine.defaultShortcut else { return }
    let document = Document()
    let view = EditorTextView(document: document)
    view.insertText("one", replacementRange: NSRange(location: NSNotFound, length: 0))
    view.insertNewline(nil)
    view.insertText("two", replacementRange: NSRange(location: NSNotFound, length: 0))
    let press = try #require(NSEvent.keyEvent(
      with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: 0, context: nil,
      characters: "\u{7F}", charactersIgnoringModifiers: "\u{7F}", isARepeat: false, keyCode: 51))
    view.keyDown(with: press)
    #expect(document.storage.string == "one")
  }

  @Test func selectsLinesWithShiftCommandArrows() throws {
    let store = ShortcutStore.shared
    guard store.shortcut(for: .selectLineDown) == Command.selectLineDown.defaultShortcut else { return }
    let document = Document()
    let view = EditorTextView(document: document)
    let window = NSWindow(contentRect: .zero, styleMask: .titled, backing: .buffered, defer: true)
    window.contentView = view
    window.makeFirstResponder(view)
    view.insertText("one\ntwo\nthree", replacementRange: NSRange(location: NSNotFound, length: 0))
    view.setSelectedRange(NSRange(location: 1, length: 0))
    let arrow = String(UnicodeScalar(NSDownArrowFunctionKey)!)
    let press = try #require(NSEvent.keyEvent(
      with: .keyDown, location: .zero, modifierFlags: [.command, .shift, .function, .numericPad], timestamp: 0,
      windowNumber: 0, context: nil, characters: arrow, charactersIgnoringModifiers: arrow, isARepeat: false,
      keyCode: 125))
    #expect(view.performKeyEquivalent(with: press))
    #expect(view.selectedRange() == NSRange(location: 0, length: 4))
    #expect(view.performKeyEquivalent(with: press))
    #expect(view.selectedRange() == NSRange(location: 0, length: 8))
  }

  @Test(arguments: [
    (Command.moveLineUp, "two\none"), (.moveLineDown, "one\ntwo"),
    (.copyLineUp, "one\ntwo\ntwo"), (.copyLineDown, "one\ntwo\ntwo"),
  ])
  func movesAndCopiesTheLineWithTheArrowKeys(command: Command, expected: String) throws {
    guard ShortcutStore.shared.shortcut(for: command) == command.defaultShortcut else { return }
    let document = Document()
    let view = EditorTextView(document: document)
    let undoManager = try #require(view.undoManager(for: view))
    // Each event is an undo step in the app; here they share one event.
    undoManager.groupsByEvent = false
    undoManager.beginUndoGrouping()
    view.insertText("one\ntwo", replacementRange: NSRange(location: NSNotFound, length: 0))
    undoManager.endUndoGrouping()
    let isUp = command == .moveLineUp || command == .copyLineUp
    let isCopy = command == .copyLineUp || command == .copyLineDown
    let arrow = String(UnicodeScalar(isUp ? NSUpArrowFunctionKey : NSDownArrowFunctionKey)!)
    let press = try #require(NSEvent.keyEvent(
      with: .keyDown, location: .zero,
      modifierFlags: isCopy ? [.option, .shift, .function, .numericPad] : [.option, .function, .numericPad],
      timestamp: 0, windowNumber: 0, context: nil, characters: arrow, charactersIgnoringModifiers: arrow,
      isARepeat: false, keyCode: isUp ? 126 : 125))
    undoManager.beginUndoGrouping()
    view.keyDown(with: press)
    undoManager.endUndoGrouping()
    #expect(document.storage.string == expected)
    // Down from the last line changes nothing, so there is nothing to undo.
    if expected != "one\ntwo" { undoManager.undo() }
    #expect(document.storage.string == "one\ntwo")
  }
}

@MainActor
struct AppearanceTests {
  @Test func widensTheColumnToThePaddedWindow() {
    #expect(EditorTextView.columnWidth(averageCharacterWidth: 12, windowWidth: 1400) == 780)
    #expect(EditorTextView.columnWidth(averageCharacterWidth: 12, windowWidth: 1400, sidePadding: 40, isFullWidth: true) == 1320)
    #expect(EditorTextView.columnWidth(averageCharacterWidth: 12, windowWidth: 700, sidePadding: 100) == 460)
  }

  /// The chosen fallback font takes the characters the writing font lacks.
  @Test func usesTheChosenFallbackFont() throws {
    let settings = EditorSettings.shared
    let kept = settings.fallbackFontName
    defer { settings.setFallbackFont(named: kept) }
    let family = try #require(["AppleMyungjo", "Apple SD Gothic Neo"].first { $0 != kept && EditorSettings.installedFontNames.contains($0) })
    settings.setFallbackFont(named: family)
    let document = Document()
    let view = EditorTextView(document: document)
    view.insertText("a 한", replacementRange: NSRange(location: NSNotFound, length: 0))
    let font = document.storage.attribute(.font, at: 2, effectiveRange: nil) as? NSFont
    #expect(font?.familyName == family)
  }
}

@MainActor
struct FontPanelTests {
  /// The panel's pick itself cannot be made from a test; this checks that
  /// the chooser is the one the panel tells, and that it passes a font on.
  @Test func listensToTheFontPanel() throws {
    var chosen: NSFont?
    let start = try #require(NSFont(name: "Menlo", size: 14))
    FontPanelChooser.shared.choose(startingFrom: start, includesSize: true) { chosen = $0 }
    defer { NSFontPanel.shared.close() }
    #expect(NSFontManager.shared.target === FontPanelChooser.shared)
    #expect(NSFontPanel.shared.isVisible)
    FontPanelChooser.shared.changeFont(NSFontManager.shared)
    #expect(chosen?.familyName == "Menlo")
  }
}
