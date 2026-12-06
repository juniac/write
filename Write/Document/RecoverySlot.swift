import Foundation

/// Where one window keeps its unsaved draft. Each window holds a numbered
/// slot by a lock for as long as it is open, so a draft whose window is gone,
/// as after a crash, is one nobody holds.
final class RecoverySlot {
  private static let slotCount = 100

  /// Drafts live under Application Support/oeoe/write, clear of any
  /// other app called Write. Tests point this elsewhere.
  nonisolated(unsafe) static var directory: URL = {
    let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    return support.appendingPathComponent("oeoe/write", isDirectory: true)
  }()

  let draftURL: URL
  private let lock: Int32

  private static func base(_ slot: Int) -> URL { directory.appendingPathComponent("recovery-\(slot)") }

  /// The lock goes with the process, so one a crash left behind is free.
  private static func tryLock(_ slot: Int) -> Int32? {
    let descriptor = open(base(slot).appendingPathExtension("lock").path, O_RDWR | O_CREAT, 0o644)
    guard descriptor >= 0 else { return nil }
    guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
      close(descriptor)
      return nil
    }
    return descriptor
  }

  /// Claims an orphaned draft before taking an empty slot, so a crash in a
  /// second window is still recovered even if the first one exited normally.
  init?() {
    try? FileManager.default.createDirectory(at: RecoverySlot.directory, withIntermediateDirectories: true)
    for wantsDraft in [true, false] {
      for slot in 0..<RecoverySlot.slotCount {
        let draft = RecoverySlot.base(slot).appendingPathExtension("json")
        guard FileManager.default.fileExists(atPath: draft.path) == wantsDraft,
          let descriptor = RecoverySlot.tryLock(slot)
        else { continue }
        draftURL = draft
        lock = descriptor
        return
      }
    }
    return nil
  }

  deinit {
    flock(lock, LOCK_UN)
    close(lock)
  }

  /// Drafts left by windows that did not close that no window has taken yet.
  static func unclaimedDraftCount() -> Int {
    var drafts = 0
    for slot in 0..<slotCount
    where FileManager.default.fileExists(atPath: base(slot).appendingPathExtension("json").path) {
      if let descriptor = tryLock(slot) {
        drafts += 1
        flock(descriptor, LOCK_UN)
        close(descriptor)
      }
    }
    return drafts
  }

  func write(fileURL: URL?, text: String) {
    let draft: [String: String] = ["fileUrl": fileURL?.absoluteString ?? "", "text": text]
    guard let data = try? JSONSerialization.data(withJSONObject: draft) else { return }
    try? data.write(to: draftURL, options: .atomic)
  }

  /// The draft's file and text, or nil when there is none. One that cannot
  /// be read now cannot be read at any launch, so it is removed.
  func read() -> (fileURL: URL?, text: String)? {
    guard let data = try? Data(contentsOf: draftURL) else { return nil }
    guard let draft = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      let text = draft["text"] as? String
    else {
      clear()
      return nil
    }
    let fileURL = (draft["fileUrl"] as? String).flatMap { $0.isEmpty ? nil : URL(string: $0) }
    return (fileURL, text)
  }

  func clear() {
    try? FileManager.default.removeItem(at: draftURL)
  }
}
