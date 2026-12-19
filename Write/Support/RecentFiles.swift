import Foundation
import Observation

/// The files opened or saved last, newest first, for File › Open Recent.
/// ponytail: Write keeps the list itself, so the menu follows it and the
/// count is Write's own setting. Go through NSDocumentController if the
/// files should also show in the Dock menu.
@Observable
final class RecentFiles {
  /// Under the tests the list stays in memory, clear of the writer's own.
  static let shared = RecentFiles(
    defaults: ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil ? .standard : nil)

  nonisolated static let limitRange = 5...30
  nonisolated static let defaultLimit = 10
  private static let filesKey = "recent.files"
  private static let limitKey = "recent.limit"

  private(set) var files: [URL]
  private(set) var limit: Int
  @ObservationIgnored private let defaults: UserDefaults?

  init(defaults: UserDefaults?) {
    self.defaults = defaults
    let saved = defaults?.object(forKey: RecentFiles.limitKey) as? Int ?? RecentFiles.defaultLimit
    let limit = min(max(saved, RecentFiles.limitRange.lowerBound), RecentFiles.limitRange.upperBound)
    self.limit = limit
    files = (defaults?.stringArray(forKey: RecentFiles.filesKey) ?? []).prefix(limit).map {
      URL(fileURLWithPath: $0)
    }
  }

  /// The name of each file, with its folder where two share a name.
  var titles: [String] {
    let names = files.map(\.lastPathComponent)
    return files.map { file in
      let name = file.lastPathComponent
      return names.filter { $0 == name }.count > 1
        ? name + " — " + file.deletingLastPathComponent().lastPathComponent : name
    }
  }

  func note(_ file: URL) {
    guard file.isFileURL else { return }
    // Resolved as the windows resolve files, so a link and its target are
    // one entry.
    let file = file.resolvingSymlinksInPath().standardizedFileURL
    store([file] + files.filter { $0 != file })
  }

  func clear() { store([]) }

  func setLimit(_ count: Int) {
    limit = min(max(count, RecentFiles.limitRange.lowerBound), RecentFiles.limitRange.upperBound)
    defaults?.set(limit, forKey: RecentFiles.limitKey)
    store(files)
  }

  private func store(_ updated: [URL]) {
    files = Array(updated.prefix(limit))
    defaults?.set(files.map(\.path), forKey: RecentFiles.filesKey)
  }
}
