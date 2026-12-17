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

  @Test func opensTheLicensesFromTheAppMenu() async throws {
    func licensesWindow() -> NSWindow? { NSApp.windows.first { $0.isVisible && $0.title == L10n.licenses } }
    #expect(licensesWindow() == nil)
    let menu = try #require(NSApp.mainMenu?.items.first?.submenu)
    menu.performActionForItem(at: try #require(menu.items.firstIndex { $0.title == L10n.licenses }))
    for _ in 0..<50 where licensesWindow() == nil { try await Task.sleep(for: .milliseconds(20)) }
    try #require(licensesWindow()).close()
  }
}
