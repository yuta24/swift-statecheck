import Foundation

/// Minimal mutex wrapper for sharing mutable state across concurrency domains.
///
/// `Synchronization.Mutex` is macOS 15+, but this package targets macOS 14, and `ConcurrencyExtras`
/// is not a declared dependency of this target (it is only a transitive dependency of TCA, so it
/// cannot be imported). Hence this small helper.
final class LockedBox<Value>: @unchecked Sendable {
  private let lock = NSLock()
  private var value: Value

  init(_ value: Value) {
    self.value = value
  }

  func withLock<R>(_ body: (inout Value) throws -> R) rethrows -> R {
    self.lock.lock()
    defer { self.lock.unlock() }
    return try body(&self.value)
  }

  var current: Value { self.withLock { $0 } }
}

/// A one-shot resumable continuation that tolerates the "resume before install" and
/// "resume twice" races.
final class OneShotWaiter: @unchecked Sendable {
  private let lock = NSLock()
  private var continuation: CheckedContinuation<Void, Never>?
  private var isResumed = false

  func install(_ continuation: CheckedContinuation<Void, Never>) {
    self.lock.lock()
    if self.isResumed {
      self.lock.unlock()
      continuation.resume()
      return
    }
    self.continuation = continuation
    self.lock.unlock()
  }

  func resume() {
    self.lock.lock()
    if self.isResumed {
      self.lock.unlock()
      return
    }
    self.isResumed = true
    let continuation = self.continuation
    self.continuation = nil
    self.lock.unlock()
    continuation?.resume()
  }

  var resumed: Bool {
    self.lock.lock()
    defer { self.lock.unlock() }
    return self.isResumed
  }
}
