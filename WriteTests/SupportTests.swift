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

@MainActor
struct RecentFilesTests {
  @Test func keepsTheNewestFilesUpToTheLimit() {
    let suite = "write.tests." + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let recent = RecentFiles(defaults: defaults)
    #expect(recent.limit == 10)
    for number in 1...12 { recent.note(URL(fileURLWithPath: "/notes/\(number).md")) }
    recent.note(URL(fileURLWithPath: "/notes/5.md"))
    #expect(recent.files.map(\.lastPathComponent) == ["5.md", "12.md", "11.md", "10.md", "9.md", "8.md", "7.md", "6.md", "4.md", "3.md"])
    recent.setLimit(2)
    #expect(recent.limit == 5)
    recent.setLimit(99)
    #expect(recent.limit == 30)
    recent.note(URL(fileURLWithPath: "/other/5.md"))
    #expect(Array(recent.titles.prefix(2)) == ["5.md — other", "5.md — notes"])
    let reopened = RecentFiles(defaults: defaults)
    #expect(reopened.files == recent.files && reopened.limit == 30 && reopened.files.count == 6)
    recent.clear()
    #expect(RecentFiles(defaults: defaults).files.isEmpty)
  }

  @Test func listsAFileADocumentOpens() throws {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".md")
    try "text".write(to: file, atomically: true, encoding: .utf8)
    defer { try? FileManager.default.removeItem(at: file) }
    Document().open(file)
    #expect(RecentFiles.shared.files.contains(file.resolvingSymlinksInPath().standardizedFileURL))
  }

  @Test func listsALinkAndItsTargetOnce() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let target = folder.appendingPathComponent("target.md")
    let link = folder.appendingPathComponent("link.md")
    try "text".write(to: target, atomically: true, encoding: .utf8)
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
    let recent = RecentFiles(defaults: nil)
    recent.note(target)
    recent.note(link)
    #expect(recent.files.map(\.lastPathComponent) == ["target.md"])
  }
}

@MainActor
struct SavedFileTests {
  private func temporaryFile() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".md")
  }

  @Test func seesAnOutsideWriteOfTheSameLength() throws {
    let file = temporaryFile()
    defer { try? FileManager.default.removeItem(at: file) }
    let known = try TextFile.write("first", to: file)
    #expect(known.stamp != nil)
    #expect(TextFile.diskMatches(file, known: known))
    #expect(TextFile.diskMatches(file, known: try TextFile.read(file).known))
    try "other".write(to: file, atomically: false, encoding: .utf8)
    #expect(!TextFile.diskMatches(file, known: known))
  }

  @Test func aLongTextTypedBackToTheSavedTextIsSavedAgain() async throws {
    let file = temporaryFile()
    defer { try? FileManager.default.removeItem(at: file) }
    try String(repeating: "word ", count: 50_000).write(to: file, atomically: true, encoding: .utf8)
    let document = Document()
    document.holdAutoSave(true)
    document.open(file)
    let first = NSRange(location: 0, length: 1)
    document.storage.replaceCharacters(in: first, with: "W")
    document.editorTextChanged()
    #expect(document.isModified)
    document.storage.replaceCharacters(in: first, with: "w")
    document.editorTextChanged()
    for _ in 0..<100 where document.isModified { try await Task.sleep(for: .milliseconds(20)) }
    #expect(!document.isModified)
  }

  @Test func aClearedDraftStaysCleared() throws {
    let slot = try #require(RecoverySlot())
    slot.write(fileURL: nil, text: "draft")
    #expect(slot.read()?.text == "draft")
    slot.write(fileURL: nil, text: "newer")
    slot.clear()
    #expect(slot.read() == nil)
    #expect(!FileManager.default.fileExists(atPath: slot.draftURL.path))
  }
}
