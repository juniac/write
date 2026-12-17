import AppKit
import Testing

@testable import Write

struct MarkdownSyntaxTests {
  private func kinds(_ text: String) -> [InlineKind] {
    MarkdownSyntax.inlineMarkup(text as NSString).map(\.kind)
  }

  @Test func readsEmphasisAndLinks() {
    let markup = MarkdownSyntax.inlineMarkup("a **bold** and *it* ~~gone~~ [text](https://x.y)" as NSString)
    #expect(markup.map(\.kind) == [.bold, .italic, .strikethrough, .link])
    #expect(markup[0].content == Span(start: 4, length: 4))
    #expect(markup[0].opening == Span(start: 2, length: 2))
    #expect(markup[3].destination == Span(start: 36, length: 11))
  }

  @Test func readsBoldItalicAsBoth() {
    let markup = MarkdownSyntax.inlineMarkup("***word***" as NSString)
    #expect(markup.map(\.kind) == [.bold, .italic])
    #expect(markup[1].content == Span(start: 3, length: 4))
  }

  @Test func leavesIdentifiersCodeAndRulesAlone() {
    #expect(kinds("snake_case_name stays").isEmpty)
    #expect(kinds("`a * b * c` and 2 * 3 * 4").isEmpty)
    #expect(kinds("***").isEmpty)
    #expect(kinds("\\*literal\\*").isEmpty)
    #expect(kinds("**bold with `code` inside**") == [.bold])
  }

  @Test func readsFences() {
    #expect(MarkdownSyntax.openingFenceLength("```swift" as NSString) == 3)
    #expect(MarkdownSyntax.openingFenceLength("~~~~" as NSString) == 4)
    #expect(MarkdownSyntax.openingFenceLength("```code```" as NSString) == 0)
    #expect(MarkdownSyntax.openingFenceLength("    ```" as NSString) == 0)
    #expect(MarkdownSyntax.closesFence("````" as NSString, openingLength: 3, tildes: false))
    #expect(!MarkdownSyntax.closesFence("```" as NSString, openingLength: 4, tildes: false))
    #expect(!MarkdownSyntax.closesFence("~~~" as NSString, openingLength: 3, tildes: false))
  }

  @Test func measuresHangingIndents() {
    #expect(MarkdownSyntax.hangingIndentLength("## Title" as NSString) == 3)
    #expect(MarkdownSyntax.hangingIndentLength("- [ ] task" as NSString) == 6)
    #expect(MarkdownSyntax.hangingIndentLength("> 1. quoted" as NSString) == 5)
    #expect(MarkdownSyntax.hangingIndentLength("plain" as NSString) == 0)
  }

  @Test func findsALinkOnlyUnderItsText() {
    let line = "see [the docs](https://example.com/a\\(b\\)) now" as NSString
    #expect(MarkdownSyntax.linkURL(in: line, at: 6) == "https://example.com/a(b)")
    #expect(MarkdownSyntax.linkURL(in: line, at: 1) == nil)
    #expect(MarkdownSyntax.linkURL(in: line, at: 20) == nil)
  }
}

struct MarkdownEditsTests {
  /// Applies the edit and marks the selection with brackets, or the caret
  /// with a bar.
  private func applied(_ edit: TextEdit, to text: String) -> String {
    let result = NSMutableString(string: text)
    result.replaceCharacters(in: edit.range, with: edit.replacement)
    if edit.selection.length == 0 {
      result.insert("|", at: edit.selection.location)
    } else {
      result.insert("]", at: NSMaxRange(edit.selection))
      result.insert("[", at: edit.selection.location)
    }
    return result as String
  }

  private func caret(_ position: Int) -> NSRange { NSRange(location: position, length: 0) }

  @Test func deletesWholeLines() {
    #expect(applied(MarkdownEdits.deleteLines("one\ntwo\nthree" as NSString, selection: caret(5)), to: "one\ntwo\nthree") == "one\n|three")
    #expect(applied(MarkdownEdits.deleteLines("one\ntwo" as NSString, selection: caret(6)), to: "one\ntwo") == "one|")
    #expect(applied(MarkdownEdits.deleteLines("one" as NSString, selection: caret(1)), to: "one") == "|")
  }

  @Test func extendsTheSelectionByLines() {
    func extended(_ text: String, _ selection: NSRange, up: Bool) -> String {
      let range = MarkdownEdits.extendedLineSelection(text as NSString, selection: selection, up: up)
      return applied(TextEdit(range: caret(0), replacement: "", selection: range), to: text)
    }
    let text = "one\ntwo\nthree"
    #expect(extended(text, caret(5), up: false) == "one\n[two\n]three")
    #expect(extended(text, caret(5), up: true) == "one\n[two\n]three")
    #expect(extended(text, NSRange(location: 4, length: 4), up: false) == "one\n[two\nthree]")
    #expect(extended(text, NSRange(location: 4, length: 4), up: true) == "[one\ntwo\n]three")
    #expect(extended(text, NSRange(location: 2, length: 3), up: false) == "[one\ntwo\n]three")
    #expect(extended(text, NSRange(location: 0, length: 13), up: true) == "[one\ntwo\nthree]")
    #expect(extended(text, NSRange(location: 0, length: 13), up: false) == "[one\ntwo\nthree]")
    #expect(extended("one\n", caret(4), up: true) == "[one\n]")
    #expect(extended("", caret(0), up: false) == "|")
  }

  @Test func movesLines() {
    func moved(_ text: String, _ selection: NSRange, up: Bool) -> String? {
      MarkdownEdits.moveLines(text as NSString, selection: selection, up: up).map { applied($0, to: text) }
    }
    #expect(moved("one\ntwo\nthree", caret(5), up: true) == "t|wo\none\nthree")
    #expect(moved("one\ntwo\nthree", caret(5), up: false) == "one\nthree\nt|wo")
    #expect(moved("one\ntwo\nthree", caret(13), up: true) == "one\nthree|\ntwo")
    #expect(moved("one\ntwo\nthree", NSRange(location: 1, length: 4), up: false) == "three\no[ne\nt]wo")
    #expect(moved("one\ntwo", NSRange(location: 0, length: 4), up: false) == "two\n[one]")
    #expect(moved("one\n", caret(1), up: false) == "\no|ne")
    #expect(moved("one\n", caret(4), up: true) == "|\none")
    #expect(moved("a\r\nb", caret(0), up: false) == "b\r\n|a")
    #expect(moved("one\ntwo", caret(1), up: true) == nil)
    #expect(moved("one\ntwo", caret(5), up: false) == nil)
    #expect(moved("", caret(0), up: true) == nil)
  }

  @Test func copiesLines() {
    func copied(_ text: String, _ selection: NSRange, up: Bool) -> String {
      applied(MarkdownEdits.copyLines(text as NSString, selection: selection, up: up), to: text)
    }
    #expect(copied("one\ntwo", caret(1), up: false) == "one\no|ne\ntwo")
    #expect(copied("one\ntwo", caret(1), up: true) == "o|ne\none\ntwo")
    #expect(copied("one\ntwo", caret(5), up: false) == "one\ntwo\nt|wo")
    #expect(copied("one\ntwo", caret(5), up: true) == "one\nt|wo\ntwo")
    #expect(copied("one\ntwo\n", NSRange(location: 1, length: 4), up: false) == "one\ntwo\no[ne\nt]wo\n")
    #expect(copied("", caret(0), up: false) == "\n|")
  }

  @Test func togglesHeadings() {
    func toggled(_ text: String, _ selection: NSRange, level: Int) -> String {
      applied(MarkdownEdits.toggleHeading(text as NSString, selection: selection, level: level), to: text)
    }
    #expect(toggled("one\ntwo", caret(5), level: 1) == "one\n# t|wo")
    #expect(toggled("# title", caret(4), level: 2) == "## ti|tle")
    #expect(toggled("## title", caret(1), level: 2) == "|title")
    #expect(toggled("", caret(0), level: 3) == "### |")
    #expect(toggled("#tag", caret(4), level: 1) == "# #tag|")
    #expect(toggled("a word", NSRange(location: 2, length: 4), level: 1) == "# a [word]")
  }

  @Test func returnBreaksTheLineAndCarriesListsOn() {
    #expect(applied(MarkdownEdits.lineReturn("one" as NSString, selection: caret(3), insideFence: false), to: "one") == "one\n|")
    #expect(applied(MarkdownEdits.lineReturn("- one" as NSString, selection: caret(5), insideFence: false), to: "- one") == "- one\n- |")
    #expect(applied(MarkdownEdits.lineReturn("9. nine" as NSString, selection: caret(7), insideFence: false), to: "9. nine") == "9. nine\n10. |")
    #expect(applied(MarkdownEdits.lineReturn("> quote" as NSString, selection: caret(7), insideFence: false), to: "> quote") == "> quote\n> |")
    #expect(applied(MarkdownEdits.lineReturn("- one\n- " as NSString, selection: caret(8), insideFence: false), to: "- one\n- ") == "- one\n\n|")
    #expect(applied(MarkdownEdits.lineReturn("- one" as NSString, selection: caret(5), insideFence: true), to: "- one") == "- one\n|")
  }

  @Test func commandReturnEndsTheParagraph() {
    #expect(applied(MarkdownEdits.paragraphReturn("one" as NSString, selection: caret(3), insideFence: false), to: "one") == "one\n\n|")
    #expect(applied(MarkdownEdits.paragraphReturn("one\n" as NSString, selection: caret(4), insideFence: false), to: "one\n") == "one\n\n|")
    #expect(applied(MarkdownEdits.paragraphReturn("one two" as NSString, selection: caret(3), insideFence: false), to: "one two") == "one\n\n| two")
  }

  @Test func shiftReturnDrawsARuleClearOfTheTextAbove() {
    #expect(applied(MarkdownEdits.thematicBreak("one" as NSString, selection: caret(3)), to: "one") == "one\n\n---\n|")
    #expect(applied(MarkdownEdits.thematicBreak("one\n" as NSString, selection: caret(4)), to: "one\n") == "one\n\n---\n|")
  }

  @Test func backspaceTakesAWholeParagraphBreak() {
    let joined = MarkdownEdits.deleteParagraphBreakBehind("one\n\ntwo" as NSString, selection: caret(5))
    #expect(joined.map { applied($0, to: "one\n\ntwo") } == "one|two")
    #expect(MarkdownEdits.deleteParagraphBreakBehind("one\n\n" as NSString, selection: caret(5)) == nil)
    #expect(MarkdownEdits.deleteParagraphBreakBehind("one\ntwo" as NSString, selection: caret(4)) == nil)
  }

  @Test func togglesEmphasis() {
    let text = "a word here" as NSString
    let wrapped = MarkdownEdits.toggleWrap(text, selection: NSRange(location: 2, length: 4), marker: "**", span: nil)
    #expect(applied(wrapped, to: text as String) == "a **[word]** here")
    let bold = "a **word** here" as NSString
    let unwrapped = MarkdownEdits.toggleWrap(bold, selection: NSRange(location: 4, length: 4), marker: "**", span: nil)
    #expect(applied(unwrapped, to: bold as String) == "a [word] here")
    let whole = MarkdownEdits.toggleWrap(bold, selection: NSRange(location: 2, length: 8), marker: "**", span: nil)
    #expect(applied(whole, to: bold as String) == "a [word] here")
    // The "*" of "**bold**" is not taken for italic.
    let italic = MarkdownEdits.toggleWrap(bold, selection: NSRange(location: 4, length: 4), marker: "*", span: nil)
    #expect(applied(italic, to: bold as String) == "a ***[word]*** here")
  }

  @Test func togglesTheSpanAroundTheCaret() {
    let text = "a **word** here" as NSString
    let span = EmphasisSpan(start: 2, end: 10, contentStart: 4, contentEnd: 8, textEnd: 8)
    #expect(applied(MarkdownEdits.toggleWrap(text, selection: caret(6), marker: "**", span: span), to: text as String) == "a wo|rd here")
    #expect(MarkdownEdits.toggleWrap(text, selection: caret(8), marker: "**", span: span).selection == caret(10))
    #expect(MarkdownEdits.toggleWrap(text, selection: caret(10), marker: "**", span: span).selection == caret(8))
  }

  @Test func insertsAndPastesLinks() {
    let empty = MarkdownEdits.insertLink("" as NSString, selection: caret(0), clipboardURL: "", placeholder: "link text")
    #expect(applied(empty, to: "") == "[[link text]](https://)")
    let text = "see docs now" as NSString
    let selection = NSRange(location: 4, length: 4)
    #expect(applied(MarkdownEdits.insertLink(text, selection: selection, clipboardURL: "", placeholder: "x"), to: text as String) == "see [docs]([https://]) now")
    #expect(applied(MarkdownEdits.insertLink(text, selection: selection, clipboardURL: "https://a.b", placeholder: "x"), to: text as String) == "see [docs](https://a.b)| now")
    let pasted = MarkdownEdits.pasteURLAsLink(text, selection: NSRange(location: 3, length: 6), url: "https://a.b/(c)")
    #expect(pasted.map { applied($0, to: text as String) } == "see [docs](https://a.b/\\(c\\)) |now")
    #expect(MarkdownEdits.pasteURLAsLink(text, selection: caret(4), url: "https://a.b") == nil)
  }

  @Test func nestsAndLiftsListItems() {
    let text = "- one\n- two\n" as NSString
    let nested = MarkdownEdits.nestListItems(text, selection: caret(8), outdent: false) { _ in false }
    #expect(nested.map { applied($0, to: text as String) } == "- one\n    - |two\n")
    let deep = "- one\n    - two" as NSString
    let lifted = MarkdownEdits.nestListItems(deep, selection: caret(12), outdent: true) { _ in false }
    #expect(lifted.map { applied($0, to: deep as String) } == "- one\n- |two")
    #expect(MarkdownEdits.nestListItems("plain" as NSString, selection: caret(2), outdent: false) { _ in false } == nil)
    #expect(MarkdownEdits.nestListItems(text, selection: caret(8), outdent: false) { _ in true } == nil)
  }
}

struct MarkdownStylerTests {
  private func styled(_ text: String) -> (NSTextStorage, MarkdownStyler) {
    let storage = NSTextStorage(string: text)
    let styler = MarkdownStyler(settings: .shared)
    styler.restyleAll(storage)
    return (storage, styler)
  }

  @Test func hidesMarkersExceptAtTheCaret() {
    let (storage, styler) = styled("a **bold** word\nnext")
    #expect(storage.attribute(.hiddenMarker, at: 2, effectiveRange: nil) != nil)
    #expect(storage.attribute(.hiddenMarker, at: 5, effectiveRange: nil) == nil)
    styler.moveCaret(to: 5, in: storage)
    #expect(storage.attribute(.hiddenMarker, at: 2, effectiveRange: nil) == nil)
    styler.moveCaret(to: 18, in: storage)
    #expect(storage.attribute(.hiddenMarker, at: 8, effectiveRange: nil) != nil)
  }

  @Test func carriesFencesAcrossLinesAndEdits() {
    let (storage, styler) = styled("```\n**code**\n```\n**prose**\n")
    #expect(styler.isInsideFence(6, in: storage))
    #expect(storage.attribute(.hiddenMarker, at: 4, effectiveRange: nil) == nil)
    #expect(!styler.isInsideFence(18, in: storage))
    #expect(storage.attribute(.hiddenMarker, at: 17, effectiveRange: nil) != nil)
    #expect(styler.isFencedCode(13, in: storage))

    // Breaking the opening fence turns everything below back into prose.
    storage.beginEditing()
    storage.replaceCharacters(in: NSRange(location: 0, length: 1), with: "")
    styler.restyle(storage, editedRange: NSRange(location: 0, length: 0))
    storage.endEditing()
    #expect(!styler.isInsideFence(5, in: storage))
    #expect(storage.attribute(.hiddenMarker, at: 3, effectiveRange: nil) != nil)
  }
}

struct MarkdownFromHTMLTests {
  @Test func keepsHeadingsNestedListsAndEmphasis() {
    let html = """
      <meta charset='utf-8'><h1>1.0.2 Changelog</h1><h2>새 기능</h2>
      <ul><li>프로필 메뉴<ul><li>홈 화면의 <strong>아바타</strong>를 누르면 <code>side menu</code>가 열립니다.</li>
      <li><a href="https://example.com">타임라인</a> 화면</li></ul></li><li><p>소장</p></li></ul>
      <ol><li>one</li><li>two</li></ol><p>끝 <em>문단</em></p>
      """
    #expect(MarkdownFromHTML.convert(html) == """
      # 1.0.2 Changelog

      ## 새 기능

      - 프로필 메뉴
        - 홈 화면의 **아바타**를 누르면 `side menu`가 열립니다.
        - [타임라인](https://example.com) 화면
      - 소장

      1. one
      2. two

      끝 *문단*
      """)
  }

  @Test func leavesUnstructuredContentToThePlainText() {
    #expect(MarkdownFromHTML.convert("<div><span style=\"color: red\">let value = 1</span></div>") == nil)
  }
}
