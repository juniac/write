import AppKit
import Observation

/// One window's document: its text, the file behind it, and what keeps the
/// two in step: auto-save, crash recovery, and the watch for changes made
/// outside Write.
@Observable
final class Document: NSObject, NSTextStorageDelegate {
  private static let lastSaveDirectoryKey = "file.lastSaveDirectory"
  private static let headingLine = try! NSRegularExpression(
    pattern: "^#{1,6}[ \\t]+(.*?)(?:[ \\t]+#+)?[ \\t]*$")

  private(set) var fileURL: URL?
  private(set) var isModified = false
  private(set) var status = ""
  private(set) var wordCount = 0

  /// The text, styled in place. The editor lays out this storage.
  let storage = NSTextStorage()
  let styler: MarkdownStyler

  /// The whole text was replaced by a load, so the editor drops its undo
  /// history and starts at the top.
  @ObservationIgnored var onTextReplaced: (() -> Void)?
  @ObservationIgnored var onTitleChanged: (() -> Void)?
  @ObservationIgnored var onSaveSucceeded: (() -> Void)?
  @ObservationIgnored var onSaveFailed: (() -> Void)?
  @ObservationIgnored var onSavePanelRequested: ((URL) -> Void)?
  /// The file changed or was removed outside Write: whether it was removed,
  /// and whether the text here has unsaved changes.
  @ObservationIgnored var onExternalChange: ((_ deleted: Bool, _ locallyModified: Bool) -> Void)?

  @ObservationIgnored private var isLoading = false
  @ObservationIgnored private var known = KnownContents()
  @ObservationIgnored private var hasKnownFileContents = false
  @ObservationIgnored private var isAutoSaveSuspended = false
  @ObservationIgnored private var isAutoSaveHeld = false
  @ObservationIgnored private var isCountingWords = false
  @ObservationIgnored private var isWordCountStale = false
  @ObservationIgnored private let recovery = RecoverySlot()
  @ObservationIgnored private let watcher = FileWatcher()
  @ObservationIgnored private let wordCountDelay = Debouncer(.milliseconds(250))
  @ObservationIgnored private let recoveryDelay = Debouncer(.milliseconds(750))
  @ObservationIgnored private let autoSaveDelay = Debouncer(.milliseconds(500))
  @ObservationIgnored private let savedTextCheckDelay = Debouncer(.milliseconds(250))
  /// A piece of a few tens of milliseconds at most, so a key waits no
  /// longer than that for the piece being checked.
  private static let settlePieceUnits = 10_000
  /// Goes up with each whole restyle, which ends the checking after the one before.
  @ObservationIgnored private var settlePass = 0
  /// Up to this length the text is compared with the saved text at each
  /// edit; a longer text waits for a pause.
  private static let promptComparisonLimitUnits = 200_000
  /// Tools that replace a file by removing it and writing it again leave it
  /// briefly missing, so the burst settles before deciding what happened.
  @ObservationIgnored private let fileCheckDelay = Debouncer(.milliseconds(100))

  override init() {
    styler = MarkdownStyler(settings: .shared)
    super.init()
    TextStorageTuning.skipGlyphInfoFixing(in: storage)
    storage.delegate = self
    wordCountDelay.action = { [weak self] in self?.countWordsInBackground() }
    recoveryDelay.action = { [weak self] in self?.writeRecovery() }
    autoSaveDelay.action = { [weak self] in self?.autoSave() }
    savedTextCheckDelay.action = { [weak self] in self?.checkSavedText() }
    fileCheckDelay.action = { [weak self] in self?.checkWatchedFile() }
    watcher.onChange = { [weak self] in self?.fileCheckDelay.start() }
  }

  var text: NSString { storage.mutableString }

  var fileName: String {
    guard let name = fileURL?.lastPathComponent, !name.isEmpty else { return L10n.untitled + ".md" }
    return name
  }

  /// A blank window nobody has written in, which a file opened from Finder
  /// may take over.
  var isUntouched: Bool { fileURL == nil && !isModified && storage.length == 0 }

  // MARK: - State

  private func setFileURL(_ url: URL?) {
    guard fileURL != url else { return }
    fileURL = url
    if let url { RecentFiles.shared.note(url) }
    onTitleChanged?()
  }

  private func setModified(_ modified: Bool) {
    guard isModified != modified else { return }
    isModified = modified
    onTitleChanged?()
  }

  func setStatus(_ text: String) {
    if status != text { status = text }
  }

  private func forgetKnownFileContents() {
    hasKnownFileContents = false
    known = KnownContents()
  }

  // MARK: - Text

  /// Restyles what an edit touched while the storage still processes it.
  /// The storage has already picked fallback fonts by now and the restyle
  /// overwrites them, so characters the editor font lacks, such as Hangul,
  /// get theirs again here. Restyling earlier, before the storage fixes
  /// attributes, widens the edit to the whole line and the caret jumps to
  /// its end.
  func textStorage(
    _ textStorage: NSTextStorage, didProcessEditing editedMask: NSTextStorageEditActions, range editedRange: NSRange,
    changeInLength delta: Int
  ) {
    guard editedMask.contains(.editedCharacters), !isLoading else { return }
    textStorage.fixFontAttribute(in: styler.restyle(textStorage, editedRange: editedRange))
  }

  private func replaceText(_ text: String) {
    isLoading = true
    storage.beginEditing()
    storage.replaceCharacters(in: NSRange(location: 0, length: storage.length), with: text)
    styler.restyleAll(storage)
    storage.endEditing()
    settleAttributes()
    isLoading = false
    savedTextCheckDelay.stop()
    wordCountDelay.stop()
    countWordsInBackground()
    onTextReplaced?()
  }

  /// The font, text size, or theme changed.
  func restyle() {
    styler.configure(settings: .shared)
    isLoading = true
    styler.restyleAll(storage)
    settleAttributes()
    isLoading = false
  }

  /// The storage checks fonts lazily, from the first unchecked character to
  /// wherever it is asked about. Left alone after a whole restyle, every
  /// keystroke would recheck from the edit down to the view, so the whole
  /// text is checked once here and an edit then only checks its own lines.
  /// Checking is most of what opening a long document costs, so the start,
  /// which is in view, is checked now and the rest a piece at a time between
  /// the writer's keys.
  private func settleAttributes() {
    settlePass += 1
    settleAttributes(from: 0, pass: settlePass)
  }

  private func settleAttributes(from start: Int, pass: Int) {
    guard pass == settlePass, start < storage.length else { return }
    let end = min(start + Document.settlePieceUnits, storage.length)
    storage.ensureAttributesAreFixed(in: NSRange(location: start, length: end - start))
    DispatchQueue.main.async { [weak self] in self?.settleAttributes(from: end, pass: pass) }
  }

  /// The writer changed the text. Lengths differ for almost every edit,
  /// which settles whether it still matches the file without reading it all.
  /// An edit that keeps the length, as typing over a selection does, needs
  /// the whole text read, and a long text is read once the typing pauses.
  func editorTextChanged() {
    guard !isLoading else { return }
    wordCountDelay.start()
    savedTextCheckDelay.stop()
    let mayMatch = isBaselineKnown && storage.length == known.textLength
    if mayMatch && storage.length <= Document.promptComparisonLimitUnits && matchesKnownText() {
      markSaved()
    } else {
      setModified(true)
      // The dot in the close button shows unsaved changes.
      setStatus("")
      recoveryDelay.start()
      scheduleAutoSave()
      if mayMatch && storage.length > Document.promptComparisonLimitUnits { savedTextCheckDelay.start() }
    }
  }

  /// An empty baseline means a pristine untitled document, but only when
  /// there is no file behind it. Once there is one, an unknown baseline is
  /// unknown rather than empty, and emptying the editor is a change like
  /// any other.
  private var isBaselineKnown: Bool { hasKnownFileContents || fileURL == nil }

  private func markSaved() {
    setModified(false)
    clearRecovery()
    setStatus(hasKnownFileContents ? L10n.saved : "")
  }

  private func checkSavedText() {
    if isModified && isBaselineKnown && matchesKnownText() { markSaved() }
  }

  private func matchesKnownText() -> Bool {
    storage.length == known.textLength && TextFile.digestOfText(text) == known.textDigest
  }

  /// Counting a long document takes a while, so it runs off the main thread
  /// and typing never waits for it. Edits made while counting are counted
  /// again rather than shown late.
  private func countWordsInBackground() {
    guard !isCountingWords else {
      isWordCountStale = true
      return
    }
    isCountingWords = true
    let snapshot = String(storage.string)
    Task { [weak self] in
      let count = await Task.detached(priority: .utility) { WordCounter.count(snapshot) }.value
      guard let self else { return }
      self.isCountingWords = false
      if self.isWordCountStale {
        self.isWordCountStale = false
        self.countWordsInBackground()
      } else if self.wordCount != count {
        self.wordCount = count
      }
    }
  }

  // MARK: - Opening

  func open(_ url: URL) { load(url, reloading: false) }

  func reloadFromDisk() {
    if let fileURL { load(fileURL, reloading: true) }
  }

  private func load(_ url: URL, reloading: Bool) {
    guard url.isFileURL else {
      setStatus(L10n.onlyLocalFilesOpen)
      return
    }
    guard let loaded = try? TextFile.read(url) else {
      setStatus(L10n.couldNotOpen(url.lastPathComponent))
      return
    }
    replaceText(loaded.text)
    clearRecovery()
    known = loaded.known
    hasKnownFileContents = true
    isAutoSaveSuspended = false
    setFileURL(url)
    watchCurrentFile()
    setModified(false)
    if loaded.savesUnchanged {
      setStatus(reloading ? L10n.reloaded : L10n.opened)
    } else {
      // Saving writes UTF-8 with plain line endings, which would change
      // bytes this file holds. Leave that to an explicit save.
      suspendAutoSave()
      setStatus(reloading ? L10n.reloadedAutoSaveOff : L10n.openedAutoSaveOff)
    }
  }

  /// A file named on the command line need not exist yet: `Write new.md`
  /// starts a blank document that the first save writes to that path.
  func openOrStartFile(_ requestedURL: URL) {
    let url = requestedURL.standardizedFileURL
    if isModified {
      // A recovered draft fills this window; opening over it would lose it.
      setStatus(L10n.recoveredNotOpened(url.lastPathComponent))
      return
    }
    let manager = FileManager.default
    if manager.fileExists(atPath: url.path) || !manager.fileExists(atPath: url.deletingLastPathComponent().path) {
      open(url)
      return
    }
    replaceText("")
    clearRecovery()
    // Nothing has been read, so no text counts as saved, and auto-save holds
    // off until an explicit save creates the file.
    forgetKnownFileContents()
    setFileURL(url)
    watchCurrentFile()
    setModified(false)
    setStatus(L10n.newFile)
  }

  // MARK: - Saving

  func save() {
    if let fileURL { saveTo(fileURL) } else { requestSavePanel() }
  }

  func requestSavePanel() {
    onSavePanelRequested?(suggestedSaveURL())
  }

  func saveAs(_ url: URL) { saveTo(url) }

  private func saveTo(_ url: URL) {
    guard url.isFileURL else {
      setStatus(L10n.onlyLocalFilesSave)
      onSaveFailed?()
      return
    }
    // The save replaces the file. Stop watching the old one first, so our
    // own write is not taken for an outside one.
    watcher.stop()
    fileCheckDelay.stop()
    do {
      known = try TextFile.write(text, to: url)
    } catch {
      watchCurrentFile()
      let cannotCreate = (error as? CocoaError)?.code == .fileWriteNoPermission
      setStatus(cannotCreate ? L10n.couldNotSave(url.lastPathComponent) : L10n.couldNotWrite(url.lastPathComponent))
      onSaveFailed?()
      return
    }
    hasKnownFileContents = true
    isAutoSaveSuspended = false
    autoSaveDelay.stop()
    setFileURL(url)
    watchCurrentFile()
    UserDefaults.standard.set(url.deletingLastPathComponent().path, forKey: Document.lastSaveDirectoryKey)
    setModified(false)
    setStatus(L10n.saved)
    clearRecovery()
    onSaveSucceeded?()
  }

  private func suggestedSaveURL() -> URL {
    if let fileURL, fileURL.isFileURL { return fileURL }
    let saved = UserDefaults.standard.string(forKey: Document.lastSaveDirectoryKey) ?? ""
    var isDirectory: ObjCBool = false
    let directory = !saved.isEmpty && FileManager.default.fileExists(atPath: saved, isDirectory: &isDirectory)
      && isDirectory.boolValue
      ? URL(fileURLWithPath: saved, isDirectory: true) : FileManager.default.homeDirectoryForCurrentUser
    return directory.appendingPathComponent(Document.suggestedFileName(for: storage.string))
  }

  /// The first line, made safe for a file name, or "Untitled".
  nonisolated static func suggestedFileName(for text: String) -> String {
    let firstLine = text.prefix { !$0.isNewline }.trimmingCharacters(in: .whitespaces)
    let safe = String(firstLine.unicodeScalars.map { scalar -> Character in
      scalar == "/" || scalar.value < 0x20 || scalar.value == 0x7F ? "-" : Character(scalar)
    })
    var name = String(safe.prefix(120)).trimmingCharacters(in: .whitespaces)
    if name.isEmpty || name == "." || name == ".." { name = L10n.untitled }
    if !name.lowercased().hasSuffix(".md") { name += ".md" }
    return name
  }

  // MARK: - Auto-save

  /// Only documents with a file name are auto-saved. Untitled drafts are
  /// left to an explicit save, so auto-save never opens a file panel or
  /// creates a file the writer did not name; crash recovery still covers them.
  private func scheduleAutoSave() {
    if fileURL?.isFileURL == true && !isAutoSaveSuspended && !isAutoSaveHeld { autoSaveDelay.start() }
  }

  /// Nothing is auto-saved while the writer decides whether to keep the text.
  func holdAutoSave(_ held: Bool) {
    isAutoSaveHeld = held
    if held {
      autoSaveDelay.stop()
    } else if isModified {
      scheduleAutoSave()
    }
  }

  /// Held until the writer reloads, keeps their version, or saves explicitly.
  private func suspendAutoSave() {
    autoSaveDelay.stop()
    isAutoSaveSuspended = true
  }

  private func autoSave() {
    guard isModified, let fileURL, fileURL.isFileURL, !isAutoSaveSuspended, !isAutoSaveHeld else { return }
    // Never write over a version we have not seen. The watcher normally
    // catches outside edits first, but it can miss some or fire late, so the
    // file itself is checked right before it is replaced.
    let exists = FileManager.default.fileExists(atPath: fileURL.path)
    guard hasKnownFileContents else {
      // A removed file, a new one not yet saved, or a recovered draft whose
      // file was gone waits for an explicit save rather than being created.
      suspendAutoSave()
      if exists { onExternalChange?(false, isModified) }
      return
    }
    guard TextFile.diskMatches(fileURL, known: known) else {
      reportExternalChange(deleted: !exists)
      return
    }
    saveTo(fileURL)
  }

  // MARK: - Outside changes

  private func watchCurrentFile() {
    fileCheckDelay.stop()
    if let fileURL, fileURL.isFileURL { watcher.watch(fileURL) } else { watcher.stop() }
  }

  private func checkWatchedFile() {
    guard let fileURL else { return }
    // A save that replaces the file drops it from the watch, so watch again
    // either way. Our own save is not an outside edit.
    let wasMissing = watcher.isFileMissing
    watchCurrentFile()
    if hasKnownFileContents && TextFile.diskMatches(fileURL, known: known) { return }
    // A file that was already missing has been reported, or was never there.
    // One that turns up again is an outside edit like any other.
    if watcher.isFileMissing && wasMissing { return }
    reportExternalChange(deleted: watcher.isFileMissing)
  }

  /// Whatever is on disk now, it is not what was last read, so the baseline
  /// is unknown until the writer picks a version. A deletion counts: the old
  /// text is not saved anywhere either.
  private func reportExternalChange(deleted: Bool) {
    forgetKnownFileContents()
    suspendAutoSave()
    onExternalChange?(deleted, isModified)
  }

  /// Keeps the text here over an edited file. That is a deliberate choice
  /// to overwrite it, so auto-save may resume, unless saving would change
  /// the file's encoding or line endings. A removed file stays removed until
  /// the writer saves it again.
  func keepExternalVersion() {
    if let fileURL, let loaded = try? TextFile.read(fileURL) {
      known = loaded.known
      hasKnownFileContents = true
      isAutoSaveSuspended = !loaded.savesUnchanged
    } else {
      forgetKnownFileContents()
    }
    setModified(true)
    recoveryDelay.start()
    scheduleAutoSave()
    watchCurrentFile()
    setStatus(L10n.keptYourVersion)
  }

  // MARK: - Recovery

  private func writeRecovery() {
    guard isModified else { return }
    recovery?.write(fileURL: fileURL, text: storage.string)
  }

  private func clearRecovery() {
    recoveryDelay.stop()
    recovery?.clear()
  }

  /// Discarded changes must never reach the file, even if the open or close
  /// that follows fails and leaves them in the editor. Opening a file or an
  /// explicit save lifts this.
  func discardRecovery() {
    clearRecovery()
    suspendAutoSave()
  }

  /// Brings back the draft this window's slot holds, if a window that did
  /// not close left one.
  func restoreRecovery() {
    guard let draft = recovery?.read() else { return }
    replaceText(draft.text)
    if let url = draft.fileURL, url.isFileURL, let loaded = try? TextFile.read(url) {
      known = loaded.known
      hasKnownFileContents = true
    } else {
      forgetKnownFileContents()
    }
    setFileURL(draft.fileURL)
    // The file may have moved on since this draft was written, and the draft
    // alone cannot tell. Leave overwriting it to an explicit save.
    isAutoSaveSuspended = draft.fileURL?.isFileURL == true
    watchCurrentFile()
    setModified(true)
    setStatus(L10n.recoveredUnsavedChanges)
  }

  // MARK: - Reading the Markdown

  private func paragraph(at position: Int) -> (range: NSRange, line: NSString) {
    let text = text
    let location = min(max(position, 0), text.length)
    let range = text.paragraphRange(for: NSRange(location: location, length: 0))
    let end = MarkdownEdits.lineEnd(text, location)
    return (range, text.substring(with: NSRange(location: range.location, length: end - range.location)) as NSString)
  }

  func isInsideFence(_ position: Int) -> Bool { styler.isInsideFence(position, in: storage) }

  /// The destination of the link at the position. Fenced code is literal,
  /// so nothing in it is a link.
  func linkURL(at position: Int) -> String? {
    guard !styler.isFencedCode(position, in: storage) else { return nil }
    let (range, line) = paragraph(at: position)
    return MarkdownSyntax.linkURL(in: line, at: position - range.location)
  }

  /// The emphasis span of the marker's kind that the caret sits in or
  /// against, so a toggle with nothing selected can act on it.
  func emphasisSpan(at position: Int, marker: String) -> EmphasisSpan? {
    guard !styler.isFencedCode(position, in: storage) else { return nil }
    let (range, line) = paragraph(at: position)
    let kind: InlineKind = marker == "**" ? .bold : marker == "~~" ? .strikethrough : .italic
    let offset = position - range.location
    let markup = MarkdownSyntax.inlineMarkup(line)
    for item in markup where item.kind == kind && offset >= item.opening.start && offset <= item.closing.end {
      // The visible text ends before the chain of nested emphasis closing
      // with it, as the italic "*" inside "***word***".
      var textEnd = item.content.end
      var moved = true
      while moved {
        moved = false
        for nested in markup
        where nested.closing.start >= item.content.start && nested.closing.length > 0 && nested.closing.end == textEnd {
          textEnd = nested.closing.start
          moved = true
        }
      }
      let base = range.location
      return EmphasisSpan(
        start: base + item.opening.start, end: base + item.closing.end, contentStart: base + item.content.start,
        contentEnd: base + item.content.end, textEnd: base + textEnd)
    }
    return nil
  }

  /// GitHub's anchor for a heading: lower case, spaces as hyphens, and no
  /// punctuation but hyphens and underscores.
  nonisolated static func headingSlug(_ shown: String) -> String {
    var slug = ""
    for scalar in shown.trimmingCharacters(in: .whitespaces).lowercased().unicodeScalars {
      if CharacterSet.alphanumerics.contains(scalar) || CharacterSet.nonBaseCharacters.contains(scalar)
        || scalar == "-" || scalar == "_" {
        slug.unicodeScalars.append(scalar)
      } else if scalar == " " {
        slug += "-"
      }
    }
    return slug
  }

  private nonisolated static func lettersAndDigits(_ text: String) -> String {
    String(String.UnicodeScalarView(text.unicodeScalars.filter(CharacterSet.alphanumerics.contains)))
  }

  /// The heading a "#fragment" link names, by GitHub's anchor, numbered from
  /// a repeat's second; failing that, by the same letters and digits, as
  /// tools that keep the punctuation write it. Nil when there is none.
  func headingPosition(_ fragment: String) -> Int? {
    let wanted = (fragment.removingPercentEncoding ?? fragment).lowercased()
    if wanted.isEmpty { return 0 }
    let wantedLetters = Document.lettersAndDigits(wanted)
    var seen: [String: Int] = [:]
    var sameLetters: Int?
    var found: Int?
    let text = text
    text.enumerateSubstrings(in: NSRange(location: 0, length: text.length), options: .byParagraphs) {
      line, range, _, stop in
      guard let line, line.hasPrefix("#"), !self.styler.isFencedCode(range.location, in: self.storage),
        let match = Document.headingLine.firstMatch(in: line, range: NSRange(location: 0, length: range.length))
      else { return }
      let shown = MarkdownSyntax.shownText((line as NSString).substring(with: match.range(at: 1)) as NSString)
      let slug = Document.headingSlug(shown)
      let repeated = seen[slug, default: 0]
      seen[slug] = repeated + 1
      if (repeated > 0 ? "\(slug)-\(repeated)" : slug) == wanted {
        found = range.location
        stop.pointee = true
      } else if sameLetters == nil, !wantedLetters.isEmpty,
        Document.lettersAndDigits(shown.lowercased()) == wantedLetters {
        sameLetters = range.location
      }
    }
    return found ?? sameLetters
  }

  /// Follows a link's destination: the position of the heading it names
  /// here, or nil once the system has it or the status says why not.
  func followLink(_ destination: String) -> Int? {
    if destination.hasPrefix("#") {
      let position = headingPosition(String(destination.dropFirst()))
      if position == nil { setStatus(L10n.noHeading(destination)) }
      return position
    }
    guard var url = URL(string: destination) else { return nil }
    if url.scheme == nil {
      guard let fileURL, let resolved = URL(string: destination, relativeTo: fileURL) else {
        setStatus(L10n.saveToFollowLinks)
        return nil
      }
      url = resolved.absoluteURL
    }
    NSWorkspace.shared.open(url)
    return nil
  }

  func searchMatches(_ query: String) -> [Int] {
    query.isEmpty ? [] : SearchFolding.findMatches(in: text, query: query)
  }

  // MARK: - Export

  /// Copies the whole document as the Markdown it is.
  func copyAll() {
    let pasteboard = NSPasteboard.general
    pasteboard.clearContents()
    pasteboard.setString(storage.string, forType: .string)
    setStatus(L10n.copied)
  }

  /// Copies the rendered document as HTML, with plain text as a fallback.
  func copyAsHTML() {
    let rendered = MarkdownRenderer.render(storage.string)
    let pasteboard = NSPasteboard.general
    pasteboard.clearContents()
    pasteboard.setString(rendered.html, forType: .html)
    pasteboard.setString(rendered.plainText, forType: .string)
    setStatus(L10n.copiedAsHTML)
  }
}
