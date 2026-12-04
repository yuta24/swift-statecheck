import ComposableArchitecture
import Foundation

@MainActor
final class TaskLocalBoundary {
  enum Ownership {
    case opaque
    case verifiedLeaf
    // The caller has reviewed the entire operation and its dependencies for task creation.
    case auditedSequentialLeaf
  }

  enum Problem: Error, Equatable {
    case missingScope
    case taskIdentityUnavailable(EffectID)
    case unverifiedTask(EffectID)
    case inheritedScope(EffectID)
    case overlappingWait(EffectID)
    case subscriptionCancelled(EffectID)
    case budgetExceeded
    case observerCancelled
  }

  enum Result: Equatable {
    case quiescent
    case blockedOnControlled([EffectID])
    case notQuiescent(Problem, running: [EffectID])
  }

  struct Request: Equatable {
    fileprivate let token: UUID
    let effect: EffectID
    let query: String
  }

  private struct Wait {
    let request: Request
    let continuation: CheckedContinuation<[String], any Error>
  }

  private struct Entry {
    let scope: EffectTaskScope
    let ownership: Ownership
    var wait: UUID?
  }

  private var nextEffect: UInt64 = 0
  private var active: [EffectID: Entry] = [:]
  private var waits: [UUID: Wait] = [:]
  private var observers: [UUID: AsyncStream<Void>.Continuation] = [:]
  private var problem: Problem?
  private(set) var cancelledEffects: Set<EffectID> = []

  var pending: [Request] {
    waits.values.map(\.request).sorted { $0.effect.rawValue < $1.effect.rawValue }
  }

  var client: SearchClient {
    SearchClient { [self] query in try await request(query) }
  }

  func track<Action>(
    _ effect: Effect<Action>, ownership: Ownership = .opaque
  ) -> Effect<Action> {
    nextEffect += 1
    let id = EffectID(rawValue: nextEffect)
    let scope = EffectTaskScope(id: id)
    active[id] = Entry(scope: scope, ownership: ownership)
    changed()
    return .publisher {
      ScopedEffectPublisher(effect: effect, scope: scope)
        .receive(on: UIScheduler.shared)
        .handleEvents(
          receiveCompletion: { [weak self] _ in
            MainActor.assumeIsolated { self?.end(id) }
          },
          receiveCancel: { [weak self] in
            // Store cancels its subscription on the MainActor.
            MainActor.assumeIsolated { self?.subscriptionCancelled(id) }
          }
        )
    }
  }

  /// The adapter calls this before sending a cancellation action or cancelling a StoreTask.
  func recordCancellation(of id: EffectID) {
    guard active[id] != nil else { return }
    cancelledEffects.insert(id)
    changed()
  }

  @discardableResult
  func resume(_ request: Request, with results: [String]) -> Bool {
    guard !cancelledEffects.contains(request.effect),
      let wait = takeWait(request.token)
    else { return false }
    wait.continuation.resume(returning: results)
    return true
  }

  func settle(budget: Duration = .seconds(2)) async -> Result {
    if let result = settled { return result }
    let clock = ContinuousClock()
    let deadline = clock.now.advanced(by: budget)
    guard clock.now < deadline else { return diagnosis(.budgetExceeded) }

    let id = UUID()
    let (stream, continuation) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
    observers[id] = continuation
    let timer = Task {
      do {
        try await clock.sleep(until: deadline)
        continuation.finish()
      } catch is CancellationError {
        return
      }
    }
    defer {
      timer.cancel()
      observers[id] = nil
    }
    for await _ in stream {
      if Task.isCancelled { break }
      if let result = settled { return result }
      if clock.now >= deadline { break }
    }
    return diagnosis(Task.isCancelled ? .observerCancelled : .budgetExceeded)
  }

  private var running: [EffectID] {
    active.keys.filter { active[$0]?.wait == nil || cancelledEffects.contains($0) }
      .sorted { $0.rawValue < $1.rawValue }
  }

  private var settled: Result? {
    if let problem { return diagnosis(problem) }
    if active.isEmpty { return .quiescent }
    guard running.isEmpty else { return nil }
    return .blockedOnControlled(pending.map(\.effect))
  }

  private func diagnosis(_ problem: Problem) -> Result {
    .notQuiescent(problem, running: running)
  }

  private func request(_ query: String) async throws -> [String] {
    let id = try waitOwner()
    let token = UUID()
    return try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { continuation in
        if Task.isCancelled || cancelledEffects.contains(id) {
          continuation.resume(throwing: CancellationError())
        } else {
          active[id]?.wait = token
          waits[token] = Wait(
            request: Request(token: token, effect: id, query: query), continuation: continuation
          )
          changed()
        }
      }
    } onCancel: {
      Task { @MainActor in self.cancelWait(token) }
    }
  }

  private func waitOwner() throws -> EffectID {
    guard let scope = EffectTaskLocal.scope, let entry = active[scope.id], entry.scope === scope
    else { throw reject(.missingScope) }
    let id = scope.id
    switch entry.ownership {
    case .opaque:
      throw reject(.unverifiedTask(id))
    case .verifiedLeaf:
      guard #available(macOS 15, iOS 18, *) else {
        throw reject(.taskIdentityUnavailable(id))
      }
      guard let isOwner = scope.isOwner else { throw reject(.unverifiedTask(id)) }
      guard isOwner() else { throw reject(.inheritedScope(id)) }
    case .auditedSequentialLeaf:
      break
    }
    guard entry.wait == nil else { throw reject(.overlappingWait(id)) }
    return id
  }

  @discardableResult
  private func reject(_ issue: Problem) -> Problem {
    if problem == nil {
      problem = issue
      changed()
    }
    return issue
  }

  private func end(_ id: EffectID) {
    active[id] = nil
    changed()
  }

  private func subscriptionCancelled(_ id: EffectID) {
    guard active[id] != nil else { return }
    recordCancellation(of: id)
    reject(.subscriptionCancelled(id))
  }

  private func cancelWait(_ token: UUID) {
    guard let wait = takeWait(token) else { return }
    recordCancellation(of: wait.request.effect)
    wait.continuation.resume(throwing: CancellationError())
  }

  private func takeWait(_ token: UUID) -> Wait? {
    guard let wait = waits.removeValue(forKey: token) else { return nil }
    // The segment is running before its continuation can run or send a new action.
    active[wait.request.effect]?.wait = nil
    changed()
    return wait
  }

  private func changed() {
    for observer in observers.values { observer.yield(()) }
  }
}
