import Foundation

/// Watches one file for changes made outside Write. A missing file cannot be
/// watched, so its folder is watched instead to notice it coming back.
final class FileWatcher {
  private var source: DispatchSourceFileSystemObject?
  private(set) var isFileMissing = false
  var onChange: (() -> Void)?

  func watch(_ url: URL) {
    stop()
    let exists = FileManager.default.fileExists(atPath: url.path)
    isFileMissing = !exists
    let path = exists ? url.path : url.deletingLastPathComponent().path
    let descriptor = open(path, O_EVTONLY)
    guard descriptor >= 0 else { return }
    let source = DispatchSource.makeFileSystemObjectSource(
      fileDescriptor: descriptor, eventMask: [.write, .extend, .delete, .rename, .revoke], queue: .main)
    source.setEventHandler { [weak self] in
      MainActor.assumeIsolated { self?.onChange?() }
    }
    source.setCancelHandler { close(descriptor) }
    source.resume()
    self.source = source
  }

  func stop() {
    source?.cancel()
    source = nil
  }

  deinit { source?.cancel() }
}
