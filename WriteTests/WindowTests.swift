import AppKit
import Testing
@testable import Write

@MainActor
struct WindowTests {
  /// A window's place is kept when it moves, and the next first window
  /// opens there.
  @Test func reopensWhereTheLastWindowWas() {
    let manager = WindowManager.shared
    let keptFrame = UserDefaults.standard.string(forKey: "window.frame")
    let keptZoomed = UserDefaults.standard.object(forKey: "window.zoomed")
    defer {
      UserDefaults.standard.set(keptFrame, forKey: "window.frame")
      UserDefaults.standard.set(keptZoomed, forKey: "window.zoomed")
    }
    let first = manager.newWindow()
    let screen = first.window.screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
    let place = NSRect(x: screen.minX + 60, y: screen.minY + 40, width: 800, height: 600)
    first.window.setFrame(place, display: false)
    #expect(UserDefaults.standard.string(forKey: "window.frame") == NSStringFromRect(place))
    first.window.close()
    let second = manager.newWindow()
    #expect(second.window.frame == place)
    second.window.close()
  }
}
