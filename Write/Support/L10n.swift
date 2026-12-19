import Foundation

/// Every string the interface shows, in one place, so each key can be checked
/// against `Localizable.xcstrings`.
nonisolated enum L10n {
  // Menus
  static var file: String { String(localized: "File") }
  static var edit: String { String(localized: "Edit") }
  static var view: String { String(localized: "View") }
  static var window: String { String(localized: "Window") }
  static var newWindow: String { String(localized: "New Window") }
  static var open: String { String(localized: "Open…") }
  static var openRecent: String { String(localized: "Open Recent") }
  static var clearMenu: String { String(localized: "Clear Menu") }
  static var save: String { String(localized: "Save") }
  static var saveAs: String { String(localized: "Save As…") }
  static var print: String { String(localized: "Print…") }
  static var closeWindow: String { String(localized: "Close Window") }
  static var undo: String { String(localized: "Undo") }
  static var redo: String { String(localized: "Redo") }
  static var cut: String { String(localized: "Cut") }
  static var copy: String { String(localized: "Copy") }
  static var paste: String { String(localized: "Paste") }
  static var selectAll: String { String(localized: "Select All") }
  static var copyAsHTML: String { String(localized: "Copy as HTML") }
  static var copyAll: String { String(localized: "Copy All") }
  static func pasteInto(_ app: String) -> String { String(localized: "Paste into \(app)") }
  static var find: String { String(localized: "Find") }
  static var findAndReplace: String { String(localized: "Find and Replace") }
  static var bold: String { String(localized: "Bold") }
  static var italic: String { String(localized: "Italic") }
  static var strikethrough: String { String(localized: "Strikethrough") }
  static var link: String { String(localized: "Link") }
  static func heading(_ level: Int) -> String { String(localized: "Heading \(level)") }
  static var bigger: String { String(localized: "Bigger") }
  static var smaller: String { String(localized: "Smaller") }
  static var actualSize: String { String(localized: "Actual Size") }
  static var font: String { String(localized: "Font") }
  static var enterFullScreen: String { String(localized: "Enter Full Screen") }
  static var exitFullScreen: String { String(localized: "Exit Full Screen") }
  static var minimize: String { String(localized: "Minimize") }
  static var zoom: String { String(localized: "Zoom") }

  // Settings
  static var shortcuts: String { String(localized: "Shortcuts") }
  static var restoreDefaults: String { String(localized: "Restore Defaults") }
  static var returnKey: String { String(localized: "Return Key") }
  static var lineBreak: String { String(localized: "Line Break") }
  static var paragraphBreak: String { String(localized: "Paragraph Break") }
  static var selectLineUp: String { String(localized: "Select Line Up") }
  static var selectLineDown: String { String(localized: "Select Line Down") }
  static var moveLineUp: String { String(localized: "Move Line Up") }
  static var moveLineDown: String { String(localized: "Move Line Down") }
  static var copyLineUp: String { String(localized: "Copy Line Up") }
  static var copyLineDown: String { String(localized: "Copy Line Down") }
  static var deleteLine: String { String(localized: "Delete Line") }
  static var horizontalRule: String { String(localized: "Horizontal Rule") }

  static var general: String { String(localized: "General") }
  static var recentItems: String { String(localized: "Recent Items") }
  static var updates: String { String(localized: "Updates") }
  static var checkForUpdates: String { String(localized: "Check for Updates…") }
  static var checkAutomatically: String { String(localized: "Check for updates automatically") }
  static var installAutomatically: String { String(localized: "Install updates automatically") }
  static var licenses: String { String(localized: "Licenses") }
  static var appearance: String { String(localized: "Appearance") }
  static var fullWidth: String { String(localized: "Full Width") }
  static var sidePadding: String { String(localized: "Side Padding") }
  static var moreSidePadding: String { String(localized: "More Side Padding") }
  static var lessSidePadding: String { String(localized: "Less Side Padding") }
  static var fontSize: String { String(localized: "Font Size") }
  static var fallbackFont: String { String(localized: "Fallback Font") }
  static var automatic: String { String(localized: "Automatic") }

  // Find bar
  static var replaceWith: String { String(localized: "Replace with") }
  static var replace: String { String(localized: "Replace") }
  static var all: String { String(localized: "All") }
  static var done: String { String(localized: "Done") }
  static var next: String { String(localized: "Next") }
  static var previous: String { String(localized: "Previous") }
  static func matchCount(_ current: Int, of total: Int) -> String {
    String(localized: "\(current) of \(total)")
  }

  // Editor
  static var startWriting: String { String(localized: "Start writing") }
  static var linkText: String { String(localized: "link text") }
  static func words(_ count: Int) -> String { String(localized: "\(count) Words") }

  // Document status
  static var untitled: String { String(localized: "Untitled") }
  static var saved: String { String(localized: "Saved") }
  static var opened: String { String(localized: "Opened") }
  static var reloaded: String { String(localized: "Reloaded") }
  static var newFile: String { String(localized: "New file") }
  static var keptYourVersion: String { String(localized: "Kept your version") }
  static var copiedAsHTML: String { String(localized: "Copied as HTML.") }
  static var copied: String { String(localized: "Copied.") }
  static func notInstalled(_ app: String) -> String { String(localized: "\(app) is not installed.") }
  static var recoveredUnsavedChanges: String { String(localized: "Recovered unsaved changes") }
  static var onlyLocalFilesOpen: String { String(localized: "Only local files can be opened.") }
  static var onlyLocalFilesSave: String { String(localized: "Only local files can be saved.") }
  static var saveToFollowLinks: String {
    String(localized: "Save the document to follow links beside it")
  }
  static var openedAutoSaveOff: String {
    String(localized: "Opened. Auto-save is off to keep its encoding and line endings.")
  }
  static var reloadedAutoSaveOff: String {
    String(localized: "Reloaded. Auto-save is off to keep its encoding and line endings.")
  }
  static func couldNotOpen(_ name: String) -> String { String(localized: "Could not open \(name).") }
  static func couldNotSave(_ name: String) -> String { String(localized: "Could not save \(name).") }
  static func couldNotWrite(_ name: String) -> String { String(localized: "Could not write \(name).") }
  static func noHeading(_ link: String) -> String {
    String(localized: "No heading \(link) in this document")
  }
  static func recoveredNotOpened(_ name: String) -> String {
    String(localized: "Recovered unsaved changes; \(name) was not opened.")
  }
  static func printTitle(_ name: String) -> String { String(localized: "Print \(name)") }

  // Panels and sheets
  static var openFile: String { String(localized: "Open File") }
  static var saveFile: String { String(localized: "Save File") }
  static var cancel: String { String(localized: "Cancel") }
  static var dontSave: String { String(localized: "Don't Save") }
  static var keepMine: String { String(localized: "Keep Mine") }
  static var reload: String { String(localized: "Reload") }
  static var fileChanged: String { String(localized: "File changed") }
  static var fileRemoved: String { String(localized: "File removed") }
  static var changedOutside: String { String(localized: "This file changed outside Write.") }
  static var changedOutsideDiscards: String {
    String(localized: "This file changed outside Write. Reloading will discard your changes.")
  }
  static var removedOutside: String {
    String(localized: "This file was removed outside Write. Keep your text as an unsaved document?")
  }
  static var changesWillBeLost: String {
    String(localized: "Your changes will be lost if you don't save them.")
  }
  static func saveChangesQuestion(_ name: String) -> String {
    String(localized: "Do you want to save the changes you made to “\(name)”?")
  }
}
