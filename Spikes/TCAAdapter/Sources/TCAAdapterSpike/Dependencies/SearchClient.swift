import ComposableArchitecture
import Foundation

/// A search client whose behaviour can be replaced by a controlled implementation in tests.
public struct SearchClient: Sendable {
  public var search: @Sendable (_ query: String) async throws -> [String]

  public init(search: @escaping @Sendable (_ query: String) async throws -> [String]) {
    self.search = search
  }
}

extension SearchClient: DependencyKey {
  public static let liveValue = SearchClient { query in
    ["\(query)-result"]
  }

  public static let testValue = SearchClient { query in
    ["\(query)-result"]
  }
}

extension DependencyValues {
  public var searchClient: SearchClient {
    get { self[SearchClient.self] }
    set { self[SearchClient.self] = newValue }
  }
}

/// A `SearchClient` whose requests park until the test resumes them, so that completion order can be
/// chosen explicitly instead of relying on real time.
///
/// The continuation bookkeeping is cancellation-safe: a cancellation that arrives before the
/// continuation is registered is remembered (`cancelRequested`) and applied when the operation
/// registers it. This is the "safe continuation management under completion/cancellation races"
/// requirement from CONCEPT.md §9.
public final class ControlledSearchClient: Sendable {
  private struct State {
    var nextID: UInt64 = 0
    var order: [UInt64] = []
    var queries: [UInt64: String] = [:]
    var continuations: [UInt64: CheckedContinuation<[String], any Error>] = [:]
    var cancelRequested: Set<UInt64> = []
    var started: [String] = []
    var resumed: [String] = []
    var cancelled: [String] = []
    var waitTokens: [UInt64: UInt64] = [:]
  }

  private let state = LockedBox(State())
  private let tracker: EffectTracker?
  /// When `false`, cancellation is ignored, which reproduces a dependency that does not cooperate
  /// with task cancellation (a `withCheckedContinuation` that is never resumed).
  private let isCancellationAware: Bool

  public init(tracker: EffectTracker? = nil, isCancellationAware: Bool = true) {
    self.tracker = tracker
    self.isCancellationAware = isCancellationAware
  }

  public var client: SearchClient {
    SearchClient { [self] query in try await self.search(query) }
  }

  public func search(_ query: String) async throws -> [String] {
    let requestID = self.state.withLock { state -> UInt64 in
      state.nextID &+= 1
      state.queries[state.nextID] = query
      state.order.append(state.nextID)
      state.started.append(query)
      return state.nextID
    }
    let waitToken = self.tracker?.beginControlledWait("search(\(query))")
    // The wait is ended when this call actually returns to the effect, i.e. *after* the parked
    // `await` has been consumed. Ending it at resume time would let `settle` observe a "balanced"
    // state while the effect has not processed the resumed value yet.
    defer {
      if let waitToken {
        self.tracker?.endResume(waitToken)
        self.tracker?.endControlledWait(waitToken)
        self.state.withLock { state in
          if state.waitTokens[requestID] == waitToken {
            state.waitTokens.removeValue(forKey: requestID)
          }
        }
      }
    }

    return try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { continuation in
        let alreadyCancelled = self.state.withLock { state -> Bool in
          if state.cancelRequested.remove(requestID) != nil
            || (Task.isCancelled && self.isCancellationAware)
          {
            state.cancelled.append(query)
            return true
          }
          state.continuations[requestID] = continuation
          if let waitToken { state.waitTokens[requestID] = waitToken }
          return false
        }
        if alreadyCancelled {
          if let waitToken { self.tracker?.beginResume(waitToken) }
          continuation.resume(throwing: CancellationError())
        }
      }
    } onCancel: {
      guard self.isCancellationAware else { return }
      let pending = self.state.withLock {
        state -> (CheckedContinuation<[String], any Error>?, UInt64?) in
        state.cancelled.append(query)
        let continuation = state.continuations.removeValue(forKey: requestID)
        if continuation == nil { state.cancelRequested.insert(requestID) }
        return (continuation, state.waitTokens[requestID])
      }
      if let token = pending.1 { self.tracker?.beginResume(token) }
      pending.0?.resume(throwing: CancellationError())
    }
  }

  // MARK: - External control
  /// Queries that have been requested but not yet resumed, in request order.
  public var pendingQueries: [String] {
    self.state.withLock { state in
      state.order.compactMap { state.continuations[$0] != nil ? state.queries[$0] : nil }
    }
  }

  public var startedQueries: [String] { self.state.withLock { $0.started } }
  public var resumedQueries: [String] { self.state.withLock { $0.resumed } }
  public var cancelledQueries: [String] { self.state.withLock { $0.cancelled } }

  /// Resumes the oldest pending request for `query`.
  @discardableResult
  public func resume(_ query: String, with results: [String]) -> Bool {
    self.resume(query, result: .success(results))
  }

  @discardableResult
  public func fail(_ query: String, with error: any Error) -> Bool {
    self.resume(query, result: .failure(error))
  }

  private func resume(_ query: String, result: Result<[String], any Error>) -> Bool {
    let pair = self.state.withLock {
      state -> (UInt64, CheckedContinuation<[String], any Error>)? in
      guard
        let requestID = state.order.first(where: {
          state.queries[$0] == query && state.continuations[$0] != nil
        }),
        let continuation = state.continuations.removeValue(forKey: requestID)
      else { return nil }
      state.resumed.append(query)
      return (state.waitTokens[requestID] ?? 0, continuation)
    }
    guard let (token, continuation) = pair else { return false }
    if token != 0 { self.tracker?.beginResume(token) }
    continuation.resume(with: result)
    return true
  }

  /// Resumes every pending request with a cancellation error, so tests cannot hang.
  public func cancelAll() {
    let pending = self.state.withLock {
      state -> [(UInt64, CheckedContinuation<[String], any Error>)] in
      var items: [(UInt64, CheckedContinuation<[String], any Error>)] = []
      for requestID in state.order {
        guard let continuation = state.continuations.removeValue(forKey: requestID) else {
          continue
        }
        state.cancelled.append(state.queries[requestID] ?? "")
        items.append((state.waitTokens[requestID] ?? 0, continuation))
      }
      state.cancelRequested.removeAll()
      return items
    }
    for (token, continuation) in pending {
      if token != 0 { self.tracker?.beginResume(token) }
      continuation.resume(throwing: CancellationError())
    }
  }
}
