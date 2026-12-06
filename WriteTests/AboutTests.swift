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
}
