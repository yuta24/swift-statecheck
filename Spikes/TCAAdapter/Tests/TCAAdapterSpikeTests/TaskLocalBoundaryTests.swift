import ComposableArchitecture
import Foundation
import Testing

@testable import TCAAdapterSpike

@Suite("TCA TaskLocal observation boundary")
@MainActor
struct TaskLocalBoundaryTests {
  @ObservableState
  struct State: Equatable {}

  enum Action: Sendable {
    case parallel, uncontrolled, cancellable(UUID), cancel(UUID)
  }

  @Test func duplicateWaitsFoolTheCountButAnInheritedScopeIsRejected() async throws {
    guard #available(macOS 15, iOS 18, *) else { return }

    let tracker = EffectTracker()
    let left = TaskLocalTestGate()
    let right = TaskLocalTestGate()
    let legacyUncontrolled = TaskLocalTestGate()
    let legacy = Store(initialState: State()) {
      TrackedReducer(fixture(uncontrolled: legacyUncontrolled), tracker: tracker)
    } withDependencies: {
      $0.searchClient = SearchClient { query in
        let wait = tracker.beginControlledWait(query)
        defer { tracker.endControlledWait(wait) }
        await (query == "left" ? left : right).park()
        return []
      }
    }
    let legacyPairTask = legacy.send(.parallel)
    let legacyUncontrolledTask = legacy.send(.uncontrolled)
    await left.started.wait()
    await right.started.wait()
    await legacyUncontrolled.started.wait()
    #expect(tracker.snapshot().inFlight.count == 2)
    #expect(tracker.snapshot().controlledWaits.count == 2)
    #expect(await tracker.settle(timeout: .zero).isBlockedOnControlled)
    left.release()
    right.release()
    legacyUncontrolled.release()
    await legacyPairTask.finish()
    await legacyUncontrolledTask.finish()

    let boundary = TaskLocalBoundary()
    let strictUncontrolled = TaskLocalTestGate()
    let strict = Store(initialState: State()) {
      TaskLocalReducer(base: fixture(uncontrolled: strictUncontrolled)) { effect, action in
        switch action {
        case .parallel: return boundary.track(effect, ownership: .verifiedLeaf)
        default: return boundary.track(effect)
        }
      }
    } withDependencies: { $0.searchClient = boundary.client }
    let strictPairTask = strict.send(.parallel)
    let strictUncontrolledTask = strict.send(.uncontrolled)
    await strictUncontrolled.started.wait()
    await strictPairTask.finish()
    let pairID = EffectID(rawValue: 1)
    let uncontrolledID = EffectID(rawValue: 2)
    #expect(await boundary.settle(budget: .zero)
      == .notQuiescent(.inheritedScope(pairID), running: [uncontrolledID]))
    #expect(boundary.pending.isEmpty)
    strictUncontrolled.release()
    await strictUncontrolledTask.finish()
    #expect(await boundary.settle(budget: .zero) == .notQuiescent(.inheritedScope(pairID), running: []))
  }

  @Test func anOpaqueEffectCannotProveThatItsTaskOwnsAWait() async {
    let boundary = TaskLocalBoundary()
    let store = Store(initialState: State()) {
      TaskLocalReducer(base: fixture(uncontrolled: TaskLocalTestGate())) { effect, _ in
        boundary.track(effect)
      }
    } withDependencies: { $0.searchClient = boundary.client }
    // The fixture's parallel operation catches the errors from its two child tasks.
    await store.send(.parallel).finish()
    let id = EffectID(rawValue: 1)
    #expect(await boundary.settle(budget: .zero) == .notQuiescent(.unverifiedTask(id), running: []))
  }

  @Test func explicitIDCancellationLeavesTheBoundaryBeforeItResumes() async throws {
    guard #available(macOS 15, iOS 18, *) else { return }
    let boundary = TaskLocalBoundary()
    let store = Store(initialState: State()) {
      TaskLocalReducer(base: fixture(uncontrolled: TaskLocalTestGate())) { effect, action in
        switch action {
        case .cancellable: return boundary.track(effect, ownership: .verifiedLeaf)
        default: return boundary.track(effect)
        }
      }
    } withDependencies: { $0.searchClient = boundary.client }
    let cancelID = UUID()
    let task = store.send(.cancellable(cancelID))
    let id = EffectID(rawValue: 1)
    #expect(await boundary.settle() == .blockedOnControlled([id]))
    let request = try #require(boundary.pending.first)

    boundary.recordCancellation(of: id)
    #expect(boundary.cancelledEffects == [id])
    #expect(await boundary.settle(budget: .zero) == .notQuiescent(.budgetExceeded, running: [id]))
    #expect(!boundary.resume(request, with: ["too late"]))
    await store.send(.cancel(cancelID)).finish()
    await task.finish()
    #expect(await boundary.settle(budget: .zero) == .quiescent)
    #expect(boundary.pending.isEmpty)
  }

  @Test func storeTaskCancellationDoesNotProveTheOperationExited() async {
    let boundary = TaskLocalBoundary()
    let gate = TaskLocalTestGate()
    let store = Store(initialState: State()) {
      TaskLocalReducer(base: fixture(uncontrolled: gate)) { effect, _ in boundary.track(effect) }
    }
    let task = store.send(.uncontrolled)
    await gate.started.wait()
    let id = EffectID(rawValue: 1)
    boundary.recordCancellation(of: id)
    task.cancel()
    await task.finish()
    await gate.cancelled.wait()
    #expect(!gate.hasExited)
    #expect(boundary.cancelledEffects == [id])
    #expect(await boundary.settle(budget: .zero)
      == .notQuiescent(.subscriptionCancelled(id), running: [id]))
    gate.release()
    await gate.exited.wait()
  }

  @Test(arguments: [["A", "B"], ["B", "A"]])
  func existingSearchFindsTheStaleOverwrite(_ order: [String]) async throws {
    for mode in [SearchFeature.Mode.buggyStaleResponse, .guarded] {
      let boundary = TaskLocalBoundary()
      let store = Store(initialState: SearchFeature.State()) {
        TaskLocalReducer(base: SearchFeature(mode: mode)) { effect, action in
          switch action {
          case .searchQueryChanged:
            // SearchFeature's unchanged .run performs one sequential search in its own task.
            return boundary.track(effect, ownership: .auditedSequentialLeaf)
          case .searchResponse:
            return boundary.track(effect)
          }
        }
      } withDependencies: { $0.searchClient = boundary.client }

      let a = store.send(.searchQueryChanged("A"))
      let aID = EffectID(rawValue: 1)
      #expect(await boundary.settle() == .blockedOnControlled([aID]))
      let b = store.send(.searchQueryChanged("B"))
      let bID = EffectID(rawValue: 2)
      #expect(await boundary.settle() == .blockedOnControlled([aID, bID]))
      #expect(boundary.pending.map(\.query) == ["A", "B"])

      let first = try #require(boundary.pending.first { $0.query == order[0] })
      let last = try #require(boundary.pending.first { $0.query == order[1] })
      #expect(boundary.resume(first, with: [first.query]))
      #expect(await boundary.settle(budget: .zero)
        == .notQuiescent(.budgetExceeded, running: [first.effect]))
      #expect(await boundary.settle() == .blockedOnControlled([last.effect]))
      let intermediateViolation = !SearchFeature.consistentResultsInvariant.check(store.state)
      #expect(intermediateViolation == (mode == .buggyStaleResponse && first.query == "A"))

      #expect(boundary.resume(last, with: [last.query]))
      #expect(await boundary.settle() == .quiescent)
      #expect(!boundary.resume(first, with: ["duplicate"]))
      let violates = !SearchFeature.consistentResultsInvariant.check(store.state)
      #expect(violates == (mode == .buggyStaleResponse && order == ["B", "A"]))
      await a.finish()
      await b.finish()
    }
  }

  private func fixture(uncontrolled: TaskLocalTestGate) -> some Reducer<State, Action> {
    Reduce { state, action in
      @Dependency(\.searchClient) var client
      let searchClient = client
      switch action {
      case .parallel:
        return EffectTaskLocal.run { _ in
          async let left = try? searchClient.search("left")
          async let right = try? searchClient.search("right")
          _ = await (left, right)
        }
      case .uncontrolled:
        return .run { _ in await uncontrolled.park() }
      case let .cancellable(id):
        return EffectTaskLocal.run { _ in
          _ = try await searchClient.search("cancellable")
        }.cancellable(id: id)
      case let .cancel(id):
        return .cancel(id: id)
      }
    }
  }
}
