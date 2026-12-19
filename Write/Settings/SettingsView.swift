import AppKit
import SwiftUI

/// Write's Settings window, laid out as a macOS settings window: a toolbar
/// of panes at the top, each pane a grouped form below.
struct SettingsView: View {
  var body: some View {
    TabView {
      GeneralPane()
        .tabItem {
          Label(L10n.general, systemImage: "gearshape")
        }
      AppearancePane()
        .tabItem {
          Label(L10n.appearance, systemImage: "textformat.size")
        }
      ShortcutsPane()
        .tabItem {
          Label(L10n.shortcuts, systemImage: "keyboard")
        }
      UpdatesPane()
        .tabItem {
          Label(L10n.updates, systemImage: "arrow.triangle.2.circlepath")
        }
    }
    .frame(width: 520, height: 440)
  }
}

/// What is not about the look of the text.
struct GeneralPane: View {
  private let recent = RecentFiles.shared

  var body: some View {
    Form {
      LabeledContent(L10n.recentItems) {
        Text("\(recent.limit)").monospacedDigit()
        Stepper(
          L10n.recentItems, value: Binding(get: { recent.limit }, set: { recent.setLimit($0) }),
          in: RecentFiles.limitRange
        )
        .labelsHidden()
      }
    }
    .formStyle(.grouped)
  }
}

/// How the editor looks: its fonts, and how much of the window the text
/// column takes.
struct AppearancePane: View {
  private let settings = EditorSettings.shared

  var body: some View {
    Form {
      Section {
        LabeledContent(L10n.font) {
          Button(settings.fontName) {
            FontPanelChooser.shared.choose(startingFrom: settings.font(bold: false, italic: false), includesSize: true) {
              settings.setFont(named: $0.familyName ?? "")
              settings.setFontPointSize($0.pointSize)
            }
          }
        }
        LabeledContent(L10n.fontSize) {
          Text("\(Int(settings.fontPointSize)) pt").monospacedDigit()
          Stepper(
            L10n.fontSize,
            value: Binding(get: { Double(settings.fontPointSize) }, set: { settings.setFontPointSize($0) }),
            in: EditorSettings.fontSizeRangePoints
          )
          .labelsHidden()
        }
        LabeledContent(L10n.fallbackFont) {
          if !settings.fallbackFontName.isEmpty {
            Button(L10n.automatic, systemImage: "xmark.circle.fill") { settings.setFallbackFont(named: "") }
              .labelStyle(.iconOnly)
              .buttonStyle(.plain)
              .foregroundStyle(.secondary)
          }
          Button(settings.fallbackFontName.isEmpty ? L10n.automatic : settings.fallbackFontName) {
            let current = NSFont(name: settings.fallbackFontName, size: settings.fontPointSize)
              ?? NSFontManager.shared.font(
                withFamily: settings.fallbackFontName, traits: [], weight: 5, size: settings.fontPointSize)
              ?? settings.font(bold: false, italic: false)
            FontPanelChooser.shared.choose(startingFrom: current, includesSize: false) {
              settings.setFallbackFont(named: $0.familyName ?? "")
            }
          }
        }
      }
      Section {
        Toggle(L10n.fullWidth, isOn: Binding(get: { settings.isFullWidth }, set: { settings.setFullWidth($0) }))
        LabeledContent(L10n.sidePadding) {
          Slider(
            value: Binding(get: { settings.sidePaddingPoints }, set: { settings.setSidePadding(points: $0) }),
            in: EditorSettings.sidePaddingRangePoints, step: 4)
          Text("\(Int(settings.sidePaddingPoints)) pt").monospacedDigit().frame(width: 52, alignment: .trailing)
        }
      }
    }
    .formStyle(.grouped)
  }
}

/// Shows the system font panel and hands back what the writer picks in it.
/// The panel sends its choice to one target at a time, so one chooser
/// serves both font rows and the row opened last gets the answer.
final class FontPanelChooser: NSObject, NSFontChanging {
  static let shared = FontPanelChooser()

  private var currentFont = NSFont.systemFont(ofSize: 0)
  private var includesSize = true
  private var onChoice: ((NSFont) -> Void)?

  func choose(startingFrom font: NSFont, includesSize: Bool, onChoice: @escaping (NSFont) -> Void) {
    currentFont = font
    self.includesSize = includesSize
    self.onChoice = onChoice
    let manager = NSFontManager.shared
    manager.target = self
    manager.setSelectedFont(font, isMultiple: false)
    manager.orderFrontFontPanel(nil)
  }

  func changeFont(_ sender: NSFontManager?) {
    guard let sender else { return }
    currentFont = sender.convert(currentFont)
    onChoice?(currentFont)
  }

  /// Only the family matters, and for the writing font its size; the
  /// Markdown decides bold and italic.
  func validModesForFontPanel(_ fontPanel: NSFontPanel) -> NSFontPanel.ModeMask {
    includesSize ? [.collection, .face, .size] : [.collection, .face]
  }
}

/// Every command with the key that runs it, grouped as the menus group them.
struct ShortcutsPane: View {
  private let store = ShortcutStore.shared

  var body: some View {
    Form {
      ForEach(Command.Section.allCases, id: \.self) { section in
        Section(section.title) {
          ForEach(section.commands, id: \.self) { command in
            HStack {
              Text(command.title)
              Spacer()
              ShortcutRecorder(command: command)
            }
          }
        }
      }
      Section {
        HStack {
          Spacer()
          Button(L10n.restoreDefaults) { store.restoreDefaults() }
        }
      }
    }
    .formStyle(.grouped)
  }
}

/// Whether Write looks for new versions, and installs them, by itself. Also
/// the way to the licenses, which every copy has to carry, so the pane stays
/// in a build that cannot update.
struct UpdatesPane: View {
  private let updater = AppUpdater.shared

  var body: some View {
    Form {
      if updater.isAvailable {
        Section {
          Toggle(
            L10n.checkAutomatically,
            isOn: Binding(get: { updater.checksAutomatically }, set: { updater.setChecksAutomatically($0) }))
          Toggle(
            L10n.installAutomatically,
            isOn: Binding(get: { updater.installsAutomatically }, set: { updater.setInstallsAutomatically($0) }))
            .disabled(!updater.checksAutomatically)
        }
        Section {
          HStack {
            Spacer()
            Button(L10n.checkForUpdates) { updater.checkForUpdates() }
              .disabled(!updater.canCheckForUpdates)
          }
        }
      }
      Section {
        HStack {
          Spacer()
          LicensesButton()
        }
      }
    }
    .formStyle(.grouped)
  }
}
