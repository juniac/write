import Foundation
import Testing

@testable import Write

struct SearchTests {
  @Test func foldsCaseAndLatinDiacritics() {
    #expect(SearchFolding.findMatches(in: "Țară și TARA" as NSString, query: "tara") == [0, 8])
    #expect(SearchFolding.findMatches(in: "tara țară" as NSString, query: "țară") == [5])
    #expect(SearchFolding.findMatches(in: "şcoală școală" as NSString, query: "școală") == [0, 7])
    #expect(SearchFolding.findMatches(in: "и й" as NSString, query: "и") == [0])
    #expect(SearchFolding.findMatches(in: "a\u{00A0}b" as NSString, query: "a b") == [0])
    #expect(SearchFolding.findMatches(in: "aaaa" as NSString, query: "aa") == [0, 2])
    #expect(SearchFolding.findMatches(in: "abc" as NSString, query: "").isEmpty)
  }

  @Test func stepsThroughMatchesAndKeepsItsPlace() {
    var matches = SearchMatches()
    matches.update(starts: [2, 10, 20], queryLength: 3, selectFirst: true)
    #expect(matches.currentStart == 2)
    matches.step(-1)
    #expect(matches.currentStart == 20)
    matches.step(1)
    matches.step(1)
    #expect(matches.currentStart == 10)
    // An edit moves the matches along without moving the writer.
    matches.update(starts: [2, 12, 22], queryLength: 3, selectFirst: false)
    #expect(matches.currentStart == 12)
    #expect(matches.highlights(from: 11, through: 13) == [SearchHighlight(start: 12, end: 15, isCurrent: true)])
    #expect(matches.highlights(from: 4, through: 100, limit: 1).count == 1)
  }
}

struct TextTests {
  @Test func countsWords() {
    #expect(WordCounter.count("Hello, world! It's well-known.") == 4)
    #expect(WordCounter.count("漢字とカナ") == 5)
    #expect(WordCounter.count("word 漢字 word") == 4)
    #expect(WordCounter.count("。、「」 --- ") == 0)
  }

  @Test func recognisesLinks() {
    #expect(Links.normalizedURL("  https://example.com/a \nmore") == "https://example.com/a")
    #expect(Links.normalizedURL("www.example.com") == "https://www.example.com")
    #expect(Links.normalizedURL("mailto:a@b.c") == "mailto:a@b.c")
    #expect(Links.normalizedURL("just words") == nil)
    #expect(Links.normalizedURL("file:///etc/passwd") == nil)
    #expect(Links.normalizedURL("https://") == nil)
  }

  @Test func suggestsAFileNameFromTheFirstLine() {
    #expect(Document.suggestedFileName(for: "  My/Title \nbody") == "My-Title.md")
    #expect(Document.suggestedFileName(for: "notes.MD") == "notes.MD")
    #expect(Document.suggestedFileName(for: "\n") == "Untitled.md")
  }

  @Test func slugsHeadingsAsGitHubDoes() {
    #expect(Document.headingSlug(" Hello, World! ") == "hello-world")
    #expect(Document.headingSlug("snake_case & kebab-case") == "snake_case--kebab-case")
  }

  @Test func rendersMarkdownAsHTML() {
    let rendered = MarkdownRenderer.render("# Title\n\nSome **bold** and a [link](https://a.b).\n\n- one\n- two\n")
    #expect(rendered.html.contains("<h1>Title</h1>"))
    #expect(rendered.html.contains("<strong>bold</strong>"))
    #expect(rendered.html.contains("<a href=\"https://a.b\">link</a>"))
    #expect(rendered.html.contains("<ul>"))
    #expect(rendered.html.contains("<li>one</li>"))
    #expect(rendered.plainText.hasPrefix("Title\nSome bold and a link."))
  }

  @Test func answersInTheTerminal() {
    #expect(CommandLineOptions.output(for: ["Write", "--version"], version: "1.2") == "Write 1.2\n")
    #expect(CommandLineOptions.output(for: ["Write", "-h"], version: "1.2") == CommandLineOptions.usage)
    #expect(CommandLineOptions.output(for: ["Write", "notes.md"], version: "1.2") == nil)
    #expect(CommandLineOptions.file(in: ["Write", "/tmp/notes.md"])?.path == "/tmp/notes.md")
    #expect(CommandLineOptions.file(in: ["Write", "-NSDocumentRevisionsDebugMode", "YES"]) == nil)
  }
}

struct TextFileTests {
  private func temporaryFile() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".md")
  }

  @Test func writesAndReadsBackTheSameText() throws {
    let url = temporaryFile()
    defer { try? FileManager.default.removeItem(at: url) }
    let text = String(repeating: "línea with 😀 emoji\n", count: 4000)
    let written = try TextFile.write(text as NSString, to: url)
    let loaded = try TextFile.read(url)
    #expect(loaded.text == text)
    #expect(loaded.savesUnchanged)
    #expect(loaded.known == written)
    #expect(TextFile.diskMatches(url, known: written))
    #expect(TextFile.digestOfText(text as NSString) == written.textDigest)
    try Data("changed".utf8).write(to: url)
    #expect(!TextFile.diskMatches(url, known: written))
  }

  @Test func keepsAutoSaveOffAFileSavingWouldChange() throws {
    let url = temporaryFile()
    defer { try? FileManager.default.removeItem(at: url) }
    try Data([0xEF, 0xBB, 0xBF] + Array("one\r\ntwo\r\n".utf8)).write(to: url)
    let loaded = try TextFile.read(url)
    #expect(loaded.text == "one\ntwo\n")
    #expect(!loaded.savesUnchanged)
    #expect(TextFile.diskMatches(url, known: loaded.known))
    #expect(loaded.known.textDigest == TextFile.digestOfText("one\ntwo\n" as NSString))
  }
}

struct ShortcutTests {
  private func store() -> ShortcutStore {
    let suite = "write.tests." + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defaults.removePersistentDomain(forName: suite)
    return ShortcutStore(defaults: defaults)
  }

  @Test func savesAndReadsShortcuts() {
    for shortcut in [Shortcut("s", [.command, .shift]), Shortcut("+", .command), Shortcut("return", []), Shortcut("f5", [])] {
      #expect(Shortcut(storageString: shortcut.storageString) == shortcut)
    }
    #expect(Shortcut("s", [.command, .shift]).displayString == "⇧⌘S")
    #expect(Shortcut("return", .command).displayString == "⌘↩")
  }

  @Test func movesAKeyFromTheCommandThatHadIt() {
    let store = store()
    #expect(store.setShortcut(Shortcut("s", .command), for: .bold))
    #expect(store.shortcut(for: .bold) == Shortcut("s", .command))
    #expect(store.shortcut(for: .save) == nil)
    store.restoreDefaults()
    #expect(store.shortcut(for: .save) == Shortcut("s", .command))
    #expect(store.shortcut(for: .bold) == Shortcut("b", .command))
  }

  @Test func refusesKeysThatTypeTextOrBelongToMacOS() {
    let store = store()
    #expect(!store.setShortcut(Shortcut("a", []), for: .bold))
    #expect(!store.setShortcut(Shortcut("a", .shift), for: .bold))
    #expect(!store.setShortcut(Shortcut(",", .command), for: .bold))
    #expect(!store.setShortcut(Shortcut("q", .command), for: .bold))
    #expect(!store.setShortcut(Shortcut("return", []), for: .bold))
    #expect(store.setShortcut(Shortcut("f5", []), for: .bold))
    #expect(store.setShortcut(Shortcut("return", .option), for: .lineBreak))
    #expect(store.setShortcut(nil, for: .save))
  }

  @Test func remembersOnlyWhatDiffersFromTheDefaults() {
    let suite = "write.tests." + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let first = ShortcutStore(defaults: defaults)
    first.setShortcut(Shortcut("j", .command), for: .bold)
    first.setShortcut(nil, for: .zoom)
    first.setShortcut(nil, for: .save)
    let second = ShortcutStore(defaults: defaults)
    #expect(second.shortcut(for: .bold) == Shortcut("j", .command))
    #expect(second.shortcut(for: .save) == nil)
    #expect(defaults.string(forKey: "shortcut.zoom") == nil)
  }
}

struct LocalizationTests {
  private func string(_ key: String, in language: String) -> String? {
    guard let path = Bundle.main.path(forResource: language, ofType: "lproj"), let bundle = Bundle(path: path)
    else { return nil }
    return bundle.localizedString(forKey: key, value: "?", table: nil)
  }

  @Test func shipsEveryCatalog() {
    #expect(string("Save", in: "ko") == "저장")
    #expect(string("Could not open %@.", in: "ko") == "%@을(를) 열 수 없습니다.")
    #expect(string("Return Key", in: "de") == "Zeilenschaltertaste")
    #expect(string("Save", in: "es-MX") == "Guardar")
    #expect(string("Shortcuts", in: "es-MX") == "Atajos")
    #expect(string("Save", in: "zh-Hans") != nil)
    #expect(string("Save", in: "nb") != nil)
    #expect(Bundle.main.localizations.count >= 51)
  }
}

struct LicenseTests {
  @Test(arguments: License.allCases) func shipsInTheApp(license: License) {
    #expect(license.text?.contains("Copyright") == true)
  }
}
