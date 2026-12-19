import AppKit
import Testing
@testable import Write

@MainActor
struct AboutTests {
  @Test func showsMacNativeAboveTheVersion() throws {
    let item = try #require(NSApp.mainMenu?.items.first?.submenu?.items.first)
    _ = NSApp.sendAction(try #require(item.action), to: item.target, from: item)
    let labels = NSApp.windows.flatMap { $0.contentView?.subviews.first?.subviews ?? [] }
      .compactMap { ($0 as? NSTextField)?.stringValue }
    let name = try #require(labels.firstIndex { $0.hasSuffix("\nmac-native") })
    #expect(labels[name + 1].contains(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"))
    NSApp.windows.filter { $0.contentView?.subviews.first is NSStackView }.forEach { $0.close() }
  }

  @Test func listsRecentFilesUnderOpen() async throws {
    let file = URL(fileURLWithPath: "/notes/" + UUID().uuidString + ".md")
    RecentFiles.shared.note(file)
    let fileMenu = try #require(NSApp.mainMenu?.items.first { $0.title == L10n.file }?.submenu)
    func recentMenu() -> NSMenu? {
      // SwiftUI brings a menu up to date when it is about to open.
      fileMenu.delegate?.menuNeedsUpdate?(fileMenu)
      fileMenu.delegate?.menuWillOpen?(fileMenu)
      let index = fileMenu.items.firstIndex { $0.title == L10n.open } ?? -2
      let item = fileMenu.items.indices.contains(index + 1) ? fileMenu.items[index + 1] : nil
      // SwiftUI fills a submenu when it is about to open.
      if let submenu = item?.submenu {
        submenu.delegate?.menuNeedsUpdate?(submenu)
        submenu.delegate?.menuWillOpen?(submenu)
      }
      return item?.title == L10n.openRecent ? item?.submenu : nil
    }
    // Other tests open files meanwhile, so the file need not stay first.
    func listsTheFile() -> Bool { recentMenu()?.items.contains { $0.title == file.lastPathComponent } == true }
    for _ in 0..<50 where !listsTheFile() { try await Task.sleep(for: .milliseconds(20)) }
    #expect(listsTheFile(), "\(recentMenu()?.items.map(\.title) ?? [])")
    #expect(recentMenu()?.items.last?.title == L10n.clearMenu)
  }

  @Test func opensTheLicensesFromTheAppMenu() async throws {
    func licensesWindow() -> NSWindow? { NSApp.windows.first { $0.isVisible && $0.title == L10n.licenses } }
    #expect(licensesWindow() == nil)
    let menu = try #require(NSApp.mainMenu?.items.first?.submenu)
    menu.performActionForItem(at: try #require(menu.items.firstIndex { $0.title == L10n.licenses }))
    for _ in 0..<50 where licensesWindow() == nil { try await Task.sleep(for: .milliseconds(20)) }
    try #require(licensesWindow()).close()
  }
}
