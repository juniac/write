import Foundation

/// Runs an action once, a moment after the last call to `start`.
final class Debouncer {
  private let delay: Duration
  private var task: Task<Void, Never>?
  var action: (() -> Void)?

  init(_ delay: Duration) { self.delay = delay }

  var isActive: Bool { task != nil }

  func start() {
    task?.cancel()
    task = Task { [weak self, delay] in
      try? await Task.sleep(for: delay)
      guard !Task.isCancelled, let self else { return }
      self.task = nil
      self.action?()
    }
  }

  func stop() {
    task?.cancel()
    task = nil
  }
}
