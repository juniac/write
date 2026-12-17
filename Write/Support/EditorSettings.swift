import AppKit
import Observation

/// The writing preferences every window shares: the text size, the font, and
/// the system's light or dark appearance. Each is remembered for the next
/// launch.
@Observable
final class EditorSettings {
  static let shared = EditorSettings()
  /// Posted after the font, the text size, or the theme changed.
  static let didChange = Notification.Name("EditorSettingsDidChange")

  /// The user's own text size. Browser-sized steps, with a wider range for
  /// small and large displays.
  static let textScaleSteps: [Double] = [0.5, 0.67, 0.75, 0.9, 1.0, 1.1, 1.25, 1.5, 1.75, 2.0, 2.5, 3.0]
  static let defaultFontName = "IBM Plex Mono"
  /// Posted after the column's width or side padding changed. The text
  /// keeps its styling, so nothing is restyled for it.
  static let columnDidChange = Notification.Name("EditorSettingsColumnDidChange")
  static let defaultSidePaddingPoints = 24.0
  static let sidePaddingRangePoints = 0.0...240.0
  /// How far one press of More or Less Side Padding moves it.
  static let sidePaddingStepPoints = 8.0
  static let fontSizeRangePoints = 10.0...60.0
  private static let textScaleKey = "text.zoom"
  private static let fontKey = "editor.font"
  private static let fallbackFontKey = "editor.fallbackFont"
  private static let fullWidthKey = "editor.fullWidth"
  private static let sidePaddingKey = "editor.sidePadding"

  private(set) var textScale: Double
  private(set) var fontName: String
  /// The font for characters the writing font lacks, such as Hangul. Empty
  /// leaves the choice to macOS.
  private(set) var fallbackFontName: String
  /// The column fills the window instead of stopping at a readable width.
  private(set) var isFullWidth: Bool
  /// The least room between the column and either edge of the window.
  private(set) var sidePaddingPoints: Double
  private(set) var theme: Theme
  @ObservationIgnored private var appearanceObservation: NSKeyValueObservation?

  private init() {
    textScale = EditorSettings.storedTextScale()
    let savedFont = UserDefaults.standard.string(forKey: EditorSettings.fontKey) ?? ""
    fontName = EditorSettings.installedFontNames.contains(savedFont) ? savedFont : EditorSettings.defaultFontName
    let savedFallback = UserDefaults.standard.string(forKey: EditorSettings.fallbackFontKey) ?? ""
    fallbackFontName = EditorSettings.installedFontNames.contains(savedFallback) ? savedFallback : ""
    isFullWidth = UserDefaults.standard.bool(forKey: EditorSettings.fullWidthKey)
    let savedPadding = UserDefaults.standard.object(forKey: EditorSettings.sidePaddingKey) as? Double
    sidePaddingPoints = EditorSettings.clamped(
      savedPadding ?? EditorSettings.defaultSidePaddingPoints, to: EditorSettings.sidePaddingRangePoints)
    theme = Theme(isDark: EditorSettings.systemIsDark)
    appearanceObservation = NSApp?.observe(\.effectiveAppearance) { [weak self] _, _ in
      Task { @MainActor in self?.followSystemAppearance() }
    }
  }

  private static var systemIsDark: Bool {
    NSApp?.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
  }

  private func followSystemAppearance() {
    let updated = Theme(isDark: EditorSettings.systemIsDark)
    guard updated != theme else { return }
    theme = updated
    NotificationCenter.default.post(name: EditorSettings.didChange, object: self)
  }

  /// A value a crash truncated, or one that is not a size, falls back to the
  /// default rather than clamp to the smallest.
  static func storedTextScale() -> Double {
    let stored = UserDefaults.standard.double(forKey: textScaleKey)
    guard stored.isFinite, stored > 0 else { return 1.0 }
    return min(max(stored, textScaleSteps[0]), textScaleSteps[textScaleSteps.count - 1])
  }

  /// The neighbouring rung, starting from whichever rung the scale sits
  /// closest to; the ends of the ladder hold.
  static func steppedTextScale(from scale: Double, direction: Int) -> Double {
    var closest = 0
    for (index, step) in textScaleSteps.enumerated()
    where abs(step - scale) < abs(textScaleSteps[closest] - scale) {
      closest = index
    }
    return textScaleSteps[min(max(closest + direction, 0), textScaleSteps.count - 1)]
  }

  func increaseTextSize() { setTextScale(EditorSettings.steppedTextScale(from: textScale, direction: 1)) }
  func decreaseTextSize() { setTextScale(EditorSettings.steppedTextScale(from: textScale, direction: -1)) }
  func resetTextSize() { setTextScale(1.0) }

  private func setTextScale(_ scale: Double) {
    guard abs(scale - textScale) > 0.0001 else { return }
    textScale = scale
    UserDefaults.standard.set(scale, forKey: EditorSettings.textScaleKey)
    NotificationCenter.default.post(name: EditorSettings.didChange, object: self)
  }

  /// The monospaced fonts Write offers, by the names View › Font shows. Each
  /// comes with macOS or with Write, but one this Mac lacks is left out
  /// rather than offered and then missing.
  static let availableFontNames: [String] = ["IBM Plex Mono", "Menlo", "Monaco", "PT Mono", "SF Mono"]
    .filter { $0 == "SF Mono" || NSFontManager.shared.availableMembers(ofFontFamily: $0) != nil }

  /// Every font family on this Mac, for Settings. Families macOS keeps for
  /// itself start with a period.
  static let installedFontNames: [String] =
    (NSFontManager.shared.availableFontFamilies.filter { !$0.hasPrefix(".") } + ["SF Mono"]).sorted()

  private static func clamped(_ value: Double, to range: ClosedRange<Double>) -> Double {
    value.isFinite ? min(max(value, range.lowerBound), range.upperBound) : range.lowerBound
  }

  /// The size in points; Bigger and Smaller step on from it.
  func setFontPointSize(_ pointSize: Double) {
    setTextScale(EditorSettings.clamped(pointSize, to: EditorSettings.fontSizeRangePoints) / 20)
  }

  /// An empty name goes back to the fallback macOS picks.
  func setFallbackFont(named name: String) {
    guard name.isEmpty || EditorSettings.installedFontNames.contains(name), name != fallbackFontName else { return }
    fallbackFontName = name
    UserDefaults.standard.set(name, forKey: EditorSettings.fallbackFontKey)
    NotificationCenter.default.post(name: EditorSettings.didChange, object: self)
  }

  func setFullWidth(_ fullWidth: Bool) {
    guard fullWidth != isFullWidth else { return }
    isFullWidth = fullWidth
    UserDefaults.standard.set(fullWidth, forKey: EditorSettings.fullWidthKey)
    NotificationCenter.default.post(name: EditorSettings.columnDidChange, object: self)
  }

  func setSidePadding(points: Double) {
    let padding = EditorSettings.clamped(points, to: EditorSettings.sidePaddingRangePoints).rounded()
    guard padding != sidePaddingPoints else { return }
    sidePaddingPoints = padding
    UserDefaults.standard.set(padding, forKey: EditorSettings.sidePaddingKey)
    NotificationCenter.default.post(name: EditorSettings.columnDidChange, object: self)
  }

  func increaseSidePadding() { setSidePadding(points: sidePaddingPoints + EditorSettings.sidePaddingStepPoints) }
  func decreaseSidePadding() { setSidePadding(points: sidePaddingPoints - EditorSettings.sidePaddingStepPoints) }

  func setFont(named name: String) {
    guard EditorSettings.installedFontNames.contains(name), name != fontName else { return }
    fontName = name
    UserDefaults.standard.set(name, forKey: EditorSettings.fontKey)
    NotificationCenter.default.post(name: EditorSettings.didChange, object: self)
  }

  var fontPointSize: CGFloat { max(1, (20 * textScale).rounded()) }

  /// The writing font in one of its four faces. "SF Mono" is the system's
  /// own monospaced font, which goes by no family name.
  func font(bold: Bool, italic: Bool) -> NSFont {
    let size = fontPointSize
    var font: NSFont
    if fontName == "SF Mono" {
      font = NSFont.monospacedSystemFont(ofSize: size, weight: bold ? .bold : .regular)
    } else {
      font = NSFontManager.shared.font(
        withFamily: fontName, traits: bold ? .boldFontMask : [], weight: bold ? 9 : 5, size: size)
        ?? NSFont.monospacedSystemFont(ofSize: size, weight: bold ? .bold : .regular)
    }
    if italic { font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask) }
    guard !fallbackFontName.isEmpty else { return font }
    // The text system asks the font's own list first for a character the
    // font lacks, and only then picks one itself.
    let fallback = NSFontDescriptor(fontAttributes: [.family: fallbackFontName])
    return NSFont(descriptor: font.fontDescriptor.addingAttributes([.cascadeList: [fallback]]), size: size) ?? font
  }
}
