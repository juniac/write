import SwiftUI

/// The license of Write and of everything shipped inside it.
nonisolated enum License: String, CaseIterable {
  case write = "Write"
  case plexMono = "IBM Plex Mono"
  case sparkle = "Sparkle"

  var text: String? {
    let file = switch self {
    case .write: Bundle.main.url(forResource: "LICENSE", withExtension: nil)
    case .plexMono: Bundle.main.url(forResource: "OFL", withExtension: "txt")
    case .sparkle: Bundle.main.url(forResource: "Sparkle-LICENSE", withExtension: "txt")
    }
    return file.flatMap { try? String(contentsOf: $0, encoding: .utf8) }
  }
}

/// Opens the licenses window, from the app menu and from Settings.
struct LicensesButton: View {
  @Environment(\.openWindow) private var openWindow

  var body: some View {
    Button(L10n.licenses) { openWindow(id: LicensesView.windowID) }
  }
}

struct LicensesView: View {
  static let windowID = "licenses"

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 12) {
        ForEach(License.allCases, id: \.self) { license in
          Text(verbatim: license.rawValue).font(.headline)
          Text(verbatim: license.text ?? "").font(.caption).textSelection(.enabled)
            .padding(.bottom, 12)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding()
    }
    .frame(minWidth: 480, minHeight: 320)
  }
}
