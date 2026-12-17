import Foundation
import Observation
import Sparkle

/// Keeps Write up to date through Sparkle, which checks the feed in
/// Info.plist, shows its own windows, and installs only what the matching
/// private key signed.
@Observable
final class AppUpdater {
  static let shared = AppUpdater()

  /// False in a build without a public key, which could trust no update.
  let isAvailable: Bool
  private(set) var canCheckForUpdates = false
  private(set) var checksAutomatically = false
  private(set) var installsAutomatically = false
  @ObservationIgnored private let controller: SPUStandardUpdaterController?
  @ObservationIgnored private var observations: [NSKeyValueObservation] = []

  private init() {
    let publicKey = Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String ?? ""
    isAvailable = !publicKey.isEmpty
    controller = publicKey.isEmpty
      ? nil : SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: nil, userDriverDelegate: nil)
    guard let updater = controller?.updater else { return }
    // Sparkle asks its own questions too, so its answers can change these
    // while Settings is open.
    observations = [
      \SPUUpdater.canCheckForUpdates, \.automaticallyChecksForUpdates, \.automaticallyDownloadsUpdates,
    ].map { property in
      updater.observe(property) { [weak self] _, _ in
        MainActor.assumeIsolated { self?.readState() }
      }
    }
    readState()
  }

  private func readState() {
    guard let updater = controller?.updater else { return }
    canCheckForUpdates = updater.canCheckForUpdates
    checksAutomatically = updater.automaticallyChecksForUpdates
    installsAutomatically = updater.automaticallyDownloadsUpdates
  }

  func start() { controller?.startUpdater() }
  func checkForUpdates() { controller?.checkForUpdates(nil) }
  func setChecksAutomatically(_ checks: Bool) { controller?.updater.automaticallyChecksForUpdates = checks }
  func setInstallsAutomatically(_ installs: Bool) { controller?.updater.automaticallyDownloadsUpdates = installs }
}
