import AppKit

/// The writing area: plain text in a centred column, styled as Markdown.
/// TextKit lays out only what is looked at, so a long document opens and
/// scrolls without laying out all of it.
final class EditorTextView: NSTextView, NSTextViewDelegate {
  private static let spaceBelowText: CGFloat = 220
  /// How far the code panel reaches past the column on either side, so the
  /// text does not touch its edges.
  private static let panelReach: CGFloat = 10
  private static let panelRadius: CGFloat = 6
  private static let columnCharacters: CGFloat = 65

  let document: Document
  /// The view scrolled, resized or reflowed, so other positions are in it.
  var onViewChanged: (() -> Void)?
  /// The writer changed the text, not a pass of styling or a load.
  var onEdited: (() -> Void)?

  private let editorLayoutManager = EditorLayoutManager()
  private let editorUndoManager = UndoManager()
  private var containerOrigin = NSPoint.zero
  private var hoveredLink: String?
  private var showsHand = false
  /// Touchpad scrolling toward a text size step, banked until it adds up to one.
  private var zoomNotches = 0.0
  private var searchHighlights: [SearchHighlight] = []
  private var highlightedRange: NSRange?
  private var observers: [NSObjectProtocol] = []

  init(document: Document) {
    self.document = document
    let container = NSTextContainer(size: NSSize(width: 600, height: CGFloat.greatestFiniteMagnitude))
    container.lineFragmentPadding = 0
    container.widthTracksTextView = false
    editorLayoutManager.addTextContainer(container)
    document.storage.addLayoutManager(editorLayoutManager)
    super.init(frame: .zero, textContainer: container)

    delegate = self
    isRichText = false
    allowsUndo = true
    usesFontPanel = false
    usesFindBar = false
    importsGraphics = false
    smartInsertDeleteEnabled = false
    isAutomaticQuoteSubstitutionEnabled = false
    isAutomaticDashSubstitutionEnabled = false
    isAutomaticTextReplacementEnabled = false
    isAutomaticSpellingCorrectionEnabled = false
    isAutomaticLinkDetectionEnabled = false
    isAutomaticDataDetectionEnabled = false
    isAutomaticTextCompletionEnabled = false
    isContinuousSpellCheckingEnabled = false
    isGrammarCheckingEnabled = false
    isVerticallyResizable = true
    isHorizontallyResizable = false
    autoresizingMask = [.width]
    minSize = .zero
    maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)

    document.onTextReplaced = { [weak self] in self?.textWasReplaced() }
    observers.append(NotificationCenter.default.addObserver(
      forName: EditorSettings.didChange, object: nil, queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated { self?.restyleDelay.start() }
    })
    restyleDelay.action = { [weak self] in self?.applySettings(restyle: true) }
    observers.append(NotificationCenter.default.addObserver(
      forName: EditorSettings.columnDidChange, object: nil, queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated {
        self?.placeColumn()
        self?.onViewChanged?()
      }
    })
    applySettings(restyle: false)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  isolated deinit {
    observers.forEach(NotificationCenter.default.removeObserver)
  }

  /// Follows the scroll view: its size places the column, and its scrolling
  /// changes what is in view.
  func attach(to scrollView: NSScrollView) {
    scrollView.postsFrameChangedNotifications = true
    scrollView.contentView.postsBoundsChangedNotifications = true
    let center = NotificationCenter.default
    observers.append(center.addObserver(
      forName: NSView.frameDidChangeNotification, object: scrollView, queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated {
        self?.placeColumn()
        self?.onViewChanged?()
      }
    })
    observers.append(center.addObserver(
      forName: NSView.boundsDidChangeNotification, object: scrollView.contentView, queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated {
        self?.forgetHoveredLink()
        self?.onViewChanged?()
      }
    })
    placeColumn()
  }

  // MARK: - Appearance

  private var theme: Theme { document.styler.theme }

  /// A restyle covers the whole document. Held text size keys and a dragged
  /// size control change the settings in bursts, and each burst is one restyle.
  private let restyleDelay = Debouncer(.milliseconds(30))

  private func applySettings(restyle: Bool) {
    if restyle { document.restyle() }
    let theme = theme
    backgroundColor = theme.background
    insertionPointColor = theme.foreground
    selectedTextAttributes = [.backgroundColor: theme.selection, .foregroundColor: theme.foreground]
    typingAttributes = document.styler.baseAttributes
    enclosingScrollView?.backgroundColor = theme.background
    placeColumn()
    applySearchHighlights()
    needsDisplay = true
  }

  /// About 65 characters, narrowing with the window but never past its
  /// padded edges. A full-width column takes all the room between them.
  static func columnWidth(
    averageCharacterWidth: CGFloat, windowWidth: CGFloat, sidePadding: CGFloat = 24, isFullWidth: Bool = false
  ) -> CGFloat {
    let widest = max(0, windowWidth - 2 * sidePadding)
    if isFullWidth { return widest }
    return min((averageCharacterWidth * columnCharacters).rounded(),
               min(max(360, windowWidth - (averageCharacterWidth * 20).rounded()), widest))
  }

  override var textContainerOrigin: NSPoint { containerOrigin }

  /// The space around the column is the view's, not the text's. Wrapping at
  /// a fixed width lays the text out again only when the column changes; a
  /// wider window just moves it.
  private func placeColumn() {
    guard let container = textContainer else { return }
    let viewWidth = enclosingScrollView?.contentSize.width ?? bounds.width
    let windowHeight = window?.frame.height ?? enclosingScrollView?.frame.height ?? bounds.height
    let padding = CGFloat(EditorSettings.shared.sidePaddingPoints)
    let column = EditorTextView.columnWidth(
      averageCharacterWidth: document.styler.characterWidth, windowWidth: viewWidth, sidePadding: padding,
      isFullWidth: EditorSettings.shared.isFullWidth)
    let left = max(0, padding + ((viewWidth - 2 * padding - column) / 2).rounded())
    let top = max(42, (0.05 * windowHeight).rounded())
    if container.size.width != column {
      container.size = NSSize(width: column, height: CGFloat.greatestFiniteMagnitude)
    }
    let origin = NSPoint(x: left, y: top)
    let inset = NSSize(width: left, height: ((top + EditorTextView.spaceBelowText) / 2).rounded())
    guard origin != containerOrigin || inset != textContainerInset else { return }
    containerOrigin = origin
    // The inset is split evenly above and below; the origin moves the text
    // up, which leaves the rest of the room below it.
    textContainerInset = inset
    needsDisplay = true
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    placeColumn()
  }

  /// Fenced code sits on one panel, not a box behind each line's text.
  /// Neighbouring code lines make one shape across the column and a little
  /// past it, with rounded ends where the code starts and stops.
  override func drawBackground(in rect: NSRect) {
    super.drawBackground(in: rect)
    let storage = document.storage
    guard let container = textContainer, storage.length > 0 else { return }
    let origin = containerOrigin
    let glyphs = editorLayoutManager.glyphRange(
      forBoundingRect: rect.offsetBy(dx: -origin.x, dy: -origin.y), in: container)
    guard glyphs.length > 0 else { return }
    let shown = editorLayoutManager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
    let everything = NSRange(location: 0, length: storage.length)
    let radius = EditorTextView.panelRadius
    theme.codeBackground.setFill()
    storage.enumerateAttribute(.codeBlock, in: shown) { value, range, _ in
      guard value != nil else { return }
      var block = NSRange()
      _ = storage.attribute(.codeBlock, at: range.location, longestEffectiveRange: &block, in: everything)
      let lines = editorLayoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
      guard lines.length > 0 else { return }
      let top = editorLayoutManager.lineFragmentRect(forGlyphAt: lines.location, effectiveRange: nil).minY
      let bottom = editorLayoutManager.lineFragmentRect(forGlyphAt: NSMaxRange(lines) - 1, effectiveRange: nil).maxY
      let area = NSRect(
        x: origin.x - EditorTextView.panelReach, y: origin.y + top,
        width: container.size.width + 2 * EditorTextView.panelReach, height: bottom - top)
      // Only the block's own ends are round; a part of it that merely leaves
      // the drawn region is cut square.
      var shape = area
      if range.location != block.location {
        shape.origin.y -= radius
        shape.size.height += radius
      }
      if NSMaxRange(range) != NSMaxRange(block) { shape.size.height += radius }
      NSGraphicsContext.saveGraphicsState()
      NSBezierPath(rect: area).addClip()
      NSBezierPath(roundedRect: shape, xRadius: radius, yRadius: radius).fill()
      NSGraphicsContext.restoreGraphicsState()
    }
  }

  /// Where the first line would be, in the writing font.
  override func draw(_ dirtyRect: NSRect) {
    super.draw(dirtyRect)
    guard document.storage.length == 0, window?.firstResponder !== self else { return }
    let styler = document.styler
    let font = styler.regularFont
    let natural = editorLayoutManager.defaultLineHeight(for: font)
    ("# " + L10n.startWriting as NSString).draw(
      at: NSPoint(x: containerOrigin.x, y: containerOrigin.y + ((styler.lineHeight - natural) / 2).rounded()),
      withAttributes: [.font: font, .foregroundColor: theme.muted])
  }

  override func becomeFirstResponder() -> Bool {
    needsDisplay = true
    return super.becomeFirstResponder()
  }

  override func resignFirstResponder() -> Bool {
    needsDisplay = true
    return super.resignFirstResponder()
  }

  // MARK: - Editing

  func undoManager(for view: NSTextView) -> UndoManager? { editorUndoManager }

  /// Applies one edit as one undo step and leaves the selection it asks for.
  func apply(_ edit: TextEdit) {
    defer { if edit.selection.length > 0 { ensureCaretVisible() } }
    if edit.replacement.isEmpty && edit.range.length == 0 {
      setSelectedRange(edit.selection)
      return
    }
    breakUndoCoalescing()
    guard shouldChangeText(in: edit.range, replacementString: edit.replacement) else { return }
    document.storage.replaceCharacters(in: edit.range, with: edit.replacement)
    didChangeText()
    setSelectedRange(edit.selection)
  }

  private func textWasReplaced() {
    editorUndoManager.removeAllActions()
    setSelectedRange(NSRange(location: 0, length: 0))
    scroll(.zero)
    needsDisplay = true
  }

  func textDidChange(_ notification: Notification) {
    document.editorTextChanged()
    forgetHoveredLink()
    onEdited?()
  }

  func textViewDidChangeSelection(_ notification: Notification) {
    guard !hasMarkedText() else { return }
    let selection = selectedRange()
    document.styler.moveCaret(to: NSMaxRange(selection), in: document.storage)
    // Only the caret is followed. The text view scrolls for a selection the
    // writer extends, at the end that moves, and Select All stays in place.
    if selection.length == 0 { ensureCaretVisible() }
  }

  /// Bold, italic or strikethrough on or off at the caret or selection.
  func toggleWrap(_ marker: String) {
    window?.makeFirstResponder(self)
    let selection = selectedRange()
    apply(MarkdownEdits.toggleWrap(
      document.text, selection: selection, marker: marker,
      span: document.emphasisSpan(at: NSMaxRange(selection), marker: marker)))
  }

  /// Inside fenced code "#" is the code's own, so the line is left alone.
  func toggleHeading(level: Int) {
    window?.makeFirstResponder(self)
    let selection = selectedRange()
    guard !document.isInsideFence(selection.location) else { return }
    apply(MarkdownEdits.toggleHeading(document.text, selection: selection, level: level))
  }

  /// Links the selection, or a placeholder, to the URL on the clipboard.
  func insertLink() {
    window?.makeFirstResponder(self)
    apply(MarkdownEdits.insertLink(
      document.text, selection: selectedRange(), clipboardURL: Links.url(from: .general) ?? "",
      placeholder: L10n.linkText))
  }

  /// A URL pasted over selected text links that text. Copied web content
  /// comes in as Markdown, except inside fenced code; anything else goes in
  /// as plain text.
  override func paste(_ sender: Any?) { paste(convertingHTML: true) }

  /// Paste and Match Style keeps the plain text exactly as copied.
  override func pasteAsPlainText(_ sender: Any?) { paste(convertingHTML: false) }

  private func paste(convertingHTML: Bool) {
    let pasteboard = NSPasteboard.general
    let selection = selectedRange()
    let converted = convertingHTML && !document.isInsideFence(NSMaxRange(selection))
      ? pasteboard.string(forType: .html).flatMap(MarkdownFromHTML.convert) : nil
    let edit = MarkdownEdits.pasteURLAsLink(document.text, selection: selection, url: Links.url(from: pasteboard) ?? "")
      ?? MarkdownEdits.pastePlainText(
        document.text, selection: selection, pasted: converted ?? pasteboard.string(forType: .string) ?? "")
    if let edit { apply(edit) }
  }

  // MARK: - Keys

  /// The editor commands in Settings: selecting, moving, copying, and
  /// deleting a line, and the Return Key commands, which are a line break, a paragraph break, and a rule. Inside
  /// fenced code a rule is only a line break.
  private func runTypingCommand(_ event: NSEvent) -> Bool {
    guard !hasMarkedText(), let command = ShortcutStore.shared.typingCommand(for: event) else { return false }
    let selection = selectedRange()
    let insideFence = document.isInsideFence(NSMaxRange(selection))
    switch command {
    case .selectLineUp, .selectLineDown:
      let lines = MarkdownEdits.extendedLineSelection(document.text, selection: selection, up: command == .selectLineUp)
      setSelectedRange(lines)
      // The line just added is what to look at.
      let addedEnd = command == .selectLineUp ? lines.location : NSMaxRange(lines)
      scrollRangeToVisible(NSRange(location: addedEnd, length: 0))
    case .moveLineUp, .moveLineDown:
      // At the edge of the text the key still does nothing else.
      if let edit = MarkdownEdits.moveLines(document.text, selection: selection, up: command == .moveLineUp) {
        apply(edit)
      }
    case .copyLineUp, .copyLineDown:
      apply(MarkdownEdits.copyLines(document.text, selection: selection, up: command == .copyLineUp))
    case .deleteLine:
      apply(MarkdownEdits.deleteLines(document.text, selection: selection))
    case .paragraphBreak:
      apply(MarkdownEdits.paragraphReturn(document.text, selection: selection, insideFence: insideFence))
    case .horizontalRule where !insideFence:
      apply(MarkdownEdits.thematicBreak(document.text, selection: selection))
    default:
      apply(MarkdownEdits.lineReturn(document.text, selection: selection, insideFence: insideFence))
    }
    return true
  }

  override func keyDown(with event: NSEvent) {
    if runTypingCommand(event) { return }
    super.keyDown(with: event)
  }

  /// Keys held with Command or Control come here first, before the menus.
  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    if window?.firstResponder === self, !event.modifierFlags.isDisjoint(with: [.command, .control]),
      runTypingCommand(event) {
      return true
    }
    return super.performKeyEquivalent(with: event)
  }

  /// A Return no command took is still a plain line break, never a line
  /// separator.
  private func insertLineReturn() {
    let selection = selectedRange()
    apply(MarkdownEdits.lineReturn(
      document.text, selection: selection, insideFence: document.isInsideFence(NSMaxRange(selection))))
  }

  override func insertNewline(_ sender: Any?) { insertLineReturn() }
  override func insertLineBreak(_ sender: Any?) { insertLineReturn() }
  override func insertNewlineIgnoringFieldEditor(_ sender: Any?) { insertLineReturn() }

  private func nestListItems(outdent: Bool) -> Bool {
    guard let edit = MarkdownEdits.nestListItems(
      document.text, selection: selectedRange(), outdent: outdent,
      insideFence: { self.document.isInsideFence($0) })
    else { return false }
    apply(edit)
    return true
  }

  override func insertTab(_ sender: Any?) {
    if !nestListItems(outdent: false) { super.insertTab(sender) }
  }

  override func insertBacktab(_ sender: Any?) {
    _ = nestListItems(outdent: true)
  }

  override func deleteBackward(_ sender: Any?) {
    if let edit = MarkdownEdits.deleteParagraphBreakBehind(document.text, selection: selectedRange()) {
      apply(edit)
    } else {
      super.deleteBackward(sender)
    }
  }

  override func scrollPageDown(_ sender: Any?) { movePage(1, extendingSelection: false) }
  override func scrollPageUp(_ sender: Any?) { movePage(-1, extendingSelection: false) }
  override func pageDown(_ sender: Any?) { movePage(1, extendingSelection: false) }
  override func pageUp(_ sender: Any?) { movePage(-1, extendingSelection: false) }
  override func pageDownAndModifySelection(_ sender: Any?) { movePage(1, extendingSelection: true) }
  override func pageUpAndModifySelection(_ sender: Any?) { movePage(-1, extendingSelection: true) }

  /// Page Up and Page Down move the caret by the view less two lines.
  private func movePage(_ direction: Int, extendingSelection: Bool) {
    let lineSize = EditorSettings.shared.fontPointSize
    let step = max(lineSize, visibleRect.height - 2 * lineSize)
    let selection = selectedRange()
    let caret = caretRect(at: direction > 0 ? NSMaxRange(selection) : selection.location)
    let target = NSPoint(x: caret.minX, y: max(0, caret.midY + CGFloat(direction) * step))
    let position = characterIndexForInsertion(at: target)
    if extendingSelection {
      let anchor = direction > 0 ? selection.location : NSMaxRange(selection)
      setSelectedRange(NSRange(location: min(anchor, position), length: abs(position - anchor)))
    } else {
      setSelectedRange(NSRange(location: position, length: 0))
    }
    scrollRangeToVisible(NSRange(location: position, length: 0))
  }

  // MARK: - The view

  /// Where the caret at a position is drawn, in the view's coordinates.
  private func caretRect(at position: Int) -> NSRect {
    guard let window else { return .zero }
    let screenRect = firstRect(forCharacterRange: NSRange(location: position, length: 0), actualRange: nil)
    return convert(window.convertFromScreen(screenRect), from: nil)
  }

  /// Keeps two lines of room between the caret and the edges of the view,
  /// so writing past the bottom scrolls the page along with the text.
  func ensureCaretVisible() {
    let caret = caretRect(at: NSMaxRange(selectedRange()))
    guard !caret.isEmpty || caret.origin != .zero else { return }
    let margin = 2 * EditorSettings.shared.fontPointSize
    scrollToVisible(NSRect(x: visibleRect.minX, y: caret.minY - margin, width: 1, height: caret.height + 2 * margin))
  }

  /// The characters in view.
  var visibleCharacterRange: NSRange {
    guard let container = textContainer else { return NSRange() }
    let visible = visibleRect.offsetBy(dx: -containerOrigin.x, dy: -containerOrigin.y)
    let glyphs = editorLayoutManager.glyphRange(forBoundingRect: visible, in: container)
    return editorLayoutManager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
  }

  /// The caret at the heading, and the heading near the top of the view, as
  /// a browser shows an anchor.
  func showHeading(at position: Int) {
    setSelectedRange(NSRange(location: position, length: 0))
    let caret = caretRect(at: position)
    scroll(NSPoint(x: 0, y: max(0, caret.minY - 2 * EditorSettings.shared.fontPointSize)))
  }

  func setSearchHighlights(_ highlights: [SearchHighlight]) {
    searchHighlights = highlights
    applySearchHighlights()
  }

  /// Search matches are drawn over the text without touching it, so they
  /// cost no layout.
  private func applySearchHighlights() {
    let length = document.storage.length
    if let old = highlightedRange, old.location < length {
      editorLayoutManager.removeTemporaryAttribute(
        .backgroundColor, forCharacterRange: NSRange(location: old.location, length: min(old.length, length - old.location)))
    }
    highlightedRange = nil
    guard let first = searchHighlights.first, let last = searchHighlights.last else { return }
    let theme = theme
    for highlight in searchHighlights where highlight.end <= length {
      editorLayoutManager.addTemporaryAttribute(
        .backgroundColor, value: highlight.isCurrent ? theme.currentSearchMatch : theme.searchMatch,
        forCharacterRange: NSRange(location: highlight.start, length: highlight.end - highlight.start))
    }
    highlightedRange = NSRange(location: first.start, length: max(0, last.end - first.start))
  }

  // MARK: - Links

  /// The link under a point of the view, or nil. Only a character the point
  /// is inside counts, as the nearest one can be past the end of a line.
  func link(at point: NSPoint) -> String? {
    guard let container = textContainer, document.storage.length > 0 else { return nil }
    let location = NSPoint(x: point.x - containerOrigin.x, y: point.y - containerOrigin.y)
    let glyph = editorLayoutManager.glyphIndex(for: location, in: container, fractionOfDistanceThroughGlyph: nil)
    let box = editorLayoutManager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container)
    guard box.contains(location) else { return nil }
    return document.linkURL(at: editorLayoutManager.characterIndexForGlyph(at: glyph))
  }

  /// ⌘-click follows a link; a plain click puts the caret in it, to edit it.
  override func mouseDown(with event: NSEvent) {
    if event.modifierFlags.contains(.command), let url = link(at: convert(event.locationInWindow, from: nil)) {
      if let heading = document.followLink(url) { showHeading(at: heading) }
      return
    }
    super.mouseDown(with: event)
  }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    for area in trackingAreas where area.owner === self && area.userInfo?["WriteHover"] != nil {
      removeTrackingArea(area)
    }
    addTrackingArea(NSTrackingArea(
      rect: .zero, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self,
      userInfo: ["WriteHover": true]))
  }

  override func mouseMoved(with event: NSEvent) {
    super.mouseMoved(with: event)
    updateHover(at: convert(event.locationInWindow, from: nil), modifiers: event.modifierFlags)
  }

  override func flagsChanged(with event: NSEvent) {
    super.flagsChanged(with: event)
    guard let window else { return }
    updateHover(at: convert(window.mouseLocationOutsideOfEventStream, from: nil), modifiers: event.modifierFlags)
  }

  /// Hold ⌘ over a link and the pointer turns into a hand; the link's
  /// tooltip shows where it goes.
  private func updateHover(at point: NSPoint, modifiers: NSEvent.ModifierFlags) {
    let url = visibleRect.contains(point) ? link(at: point) : nil
    let wantsHand = url != nil && modifiers.contains(.command)
    if wantsHand {
      NSCursor.pointingHand.set()
    } else if showsHand {
      NSCursor.iBeam.set()
    }
    showsHand = wantsHand
    guard url != hoveredLink else { return }
    hoveredLink = url
    toolTip = url.map { $0 + "\n⌘-click to follow" }
  }

  /// A link that scrolls or is edited away from the pointer is no longer under it.
  private func forgetHoveredLink() {
    guard hoveredLink != nil else { return }
    hoveredLink = nil
    toolTip = nil
  }

  // MARK: - Text size

  /// ⌘-scroll changes the text size, as in a browser. A wheel notch is a
  /// whole step, but a touchpad trickles in points, so the fractions are
  /// banked until a whole step is scrolled.
  override func scrollWheel(with event: NSEvent) {
    guard event.modifierFlags.contains(.command) else {
      super.scrollWheel(with: event)
      return
    }
    let notches = event.hasPreciseScrollingDeltas
      ? Double(event.scrollingDeltaY) / 50 : Double(event.scrollingDeltaY).clamped(to: -1...1)
    if zoomNotches * notches < 0 { zoomNotches = 0 }
    zoomNotches += notches
    while zoomNotches >= 1 {
      EditorSettings.shared.increaseTextSize()
      zoomNotches -= 1
    }
    while zoomNotches <= -1 {
      EditorSettings.shared.decreaseTextSize()
      zoomNotches += 1
    }
  }
}

private extension Double {
  func clamped(to range: ClosedRange<Double>) -> Double { min(max(self, range.lowerBound), range.upperBound) }
}
