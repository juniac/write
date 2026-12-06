import AppKit

/// The page's colours, which follow the system appearance.
struct Theme: Equatable {
  let isDark: Bool
  let background: NSColor
  let foreground: NSColor
  let accent: NSColor
  let selection: NSColor
  /// Code sits on a panel a shade of the page towards the text. Mixing,
  /// unlike lightening, still moves on a pure black background.
  let codeBackground: NSColor
  /// Markdown markers recede behind the text.
  let marker: NSColor
  /// Quieter than the text, but meant to be read, unlike the markers.
  let quote: NSColor
  /// The status line and the placeholder.
  let muted: NSColor
  let searchMatch: NSColor
  let currentSearchMatch: NSColor

  init(isDark: Bool) {
    self.isDark = isDark
    background = Theme.color(isDark ? 0x101010 : 0xFFFFFF)
    foreground = Theme.color(isDark ? 0xEEEEEE : 0x222324)
    accent = Theme.color(isDark ? 0x5584AA : 0x2077B2)
    selection = Theme.color(isDark ? 0x186A9A : 0x2077B2)
    codeBackground = background.blended(withFraction: 0.06, of: foreground) ?? background
    marker = Theme.color(isDark ? 0x4F525A : 0xAEB1B5)
    quote = Theme.color(isDark ? 0x909191 : 0x6B6E72)
    muted = Theme.color(isDark ? 0x909191 : 0xAEB1B5)
    searchMatch = Theme.color(isDark ? 0x725B18 : 0xFFE58A)
    currentSearchMatch = Theme.color(isDark ? 0xB36B20 : 0xFFAD42)
  }

  private static func color(_ hex: Int) -> NSColor {
    NSColor(
      srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
      blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
  }
}
