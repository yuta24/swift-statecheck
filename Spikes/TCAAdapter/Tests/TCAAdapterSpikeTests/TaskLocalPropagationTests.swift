import Combine
import ComposableArchitecture
import Foundation
import Testing

@testable import TCAAdapterSpike

private enum ExternalSend {
  @TaskLocal static var label: String?
}

private struct PropagationFeature: Reducer {
  @ObservableState
  struct State: Equatable {
    var observations: [Observation] = []
  }

  struct Observation: Equatable, Sendable {
    let label: String
    let context: [String]
  }

  enum Action: Sendable {
    case simple, parent, child, merge, concatenate, mixedMerge, mixedConcatenate
    case cancellable(UUID), cancel(UUID)
    case observed(Observation)
  }

  @Dependency(\.searchClient) var client

  var body: some ReducerOf<Self> {
    Reduce { state, action in
      switch action {
      case .simple: return sample("simple")
      case .parent:
        return .run { [client] send in
          let context = try await client.search("parent")
          await send(.observed(.init(label: "parent", context: context)))
          await send(.child)
        }
      case .child: return sample("child")
      case .merge: return .merge(sample("merge-1"), sample("merge-2"))
      case .concatenate: return .concatenate(sample("concat-1"), sample("concat-2"))
      case .mixedMerge: return .merge(.send(.child), sample("mixed-merge"))
      case .mixedConcatenate: return .concatenate(.send(.child), sample("mixed-concat"))
      case let .cancellable(id): return sample("cancellable").cancellable(id: id)
      case let .cancel(id): return .concatenate(.cancel(id: id), sample("after-cancel"))
      case let .observed(value):
        state.observations.append(value)
        return .none
      }
    }
  }

  private func sample(_ label: String) -> Effect<Action> {
    .run { [client] send in
      let context = try await client.search(label)
      await send(.observed(.init(label: label, context: context)))
    }
  }
}

@Suite("TCA TaskLocal propagation")
@MainActor
struct TaskLocalPropagationTests {
  private let probe = SearchClient { _ in
    let id = await EffectTaskLocal.scope?.id.rawValue
    return [ExternalSend.label ?? "nil", id.map(String.init) ?? "nil"]
  }

  @Test func storeSendContextReachesDependencies() async {
    await checkStoreSendContext()
  }

  @Test(.enabled(
    if: ProcessInfo.processInfo.environment["STATECHECK_RUN_ISOLATED_EXECUTOR_TEST"] == "1",
    "プロセス全体の executor を変更するため、レポート記載の単独実行コマンドを使用する"
  ))
  func storeSendContextReachesDependenciesWithBothExecutorSettings() async {
    let previous = uncheckedUseMainSerialExecutor
    defer { uncheckedUseMainSerialExecutor = previous }
    for serial in [false, true] {
      uncheckedUseMainSerialExecutor = serial
      await checkStoreSendContext()
    }
  }

  private func checkStoreSendContext() async {
    let store = Store(initialState: PropagationFeature.State()) { PropagationFeature() }
    withDependencies: { $0.searchClient = probe }
    let id = UUID()
    let inputs: [(PropagationFeature.Action, String, [String], Bool)] = [
      (.simple, "first", ["simple"], true),
      (.parent, "parent-input", ["parent", "child"], true),
      (.merge, "merge-input", ["merge-1", "merge-2"], false),
      (.concatenate, "concat-input", ["concat-1", "concat-2"], true),
      (.mixedMerge, "mixed-merge-input", ["child", "mixed-merge"], false),
      (.mixedConcatenate, "mixed-concat-input", ["child", "mixed-concat"], false),
      (.cancellable(id), "cancellable-input", ["cancellable"], true),
      (.cancel(id), "cancel-input", ["after-cancel"], true),
    ]
    for (action, label, expected, ordered) in inputs {
      let start = store.state.observations.count
      let task = ExternalSend.$label.withValue(label) { store.send(action) }
      #expect(ExternalSend.label == nil)
      await task.finish()
      let observations = store.state.observations.dropFirst(start)
      let labels = observations.map(\.label)
      #expect((ordered ? labels : labels.sorted()) == expected)
      #expect(observations.allSatisfy { $0.context == [label, "nil"] })
    }
    await store.send(.simple).finish()
    #expect(store.state.observations.last?.context == ["nil", "nil"])
  }

  @Test(arguments: [Route.publisher, .bufferedRun])
  fileprivate func subscriptionContextSeparatesParentChildAndBranches(_ route: Route) async throws {
    var nextID: UInt64 = 0
    let store = Store(initialState: PropagationFeature.State()) {
      TaskLocalReducer(base: PropagationFeature()) { effect, _ in
        nextID += 1
        let scope = EffectTaskScope(id: EffectID(rawValue: nextID))
        return route.wrap(effect, scope: scope)
      }
    } withDependencies: { $0.searchClient = probe }

    await ExternalSend.$label.withValue("outer") { store.send(.parent) }.finish()
    let parent = try #require(store.state.observations.first)
    let child = try #require(store.state.observations.last)
    #expect([parent.label, child.label] == ["parent", "child"])
    #expect(parent.context == ["outer", "1"])
    #expect(child.context == ["outer", "3"])

    await store.send(.merge).finish()
    let branches = store.state.observations.suffix(2)
    #expect(Set(branches.map(\.label)) == ["merge-1", "merge-2"])
    #expect(branches.allSatisfy { $0.context == ["nil", "5"] })
  }
}

// The two wrapping routes are compared with the native Store in the same fixtures.
private enum Route: CaseIterable, Sendable {
  case native, publisher, bufferedRun

  @MainActor
  func wrap<Action: Sendable>(
    _ effect: Effect<Action>, scope: EffectTaskScope = .init(id: EffectID(rawValue: 1))
  ) -> Effect<Action> {
    switch self {
    case .native: return effect
    case .publisher: return .publisher { ScopedEffectPublisher(effect: effect, scope: scope) }
    case .bufferedRun:
      return .run { send in await forward(effect, scope: scope, send: send) }
    }
  }

  @MainActor
  private func forward<Action: Sendable>(
    _ effect: Effect<Action>, scope: EffectTaskScope, send: Send<Action>
  ) async {
    let (stream, continuation) = AsyncStream<Action>.makeStream()
    let subscription = EffectTaskLocal.$scope.withValue(scope) {
      _EffectPublisher(effect).sink(
        receiveCompletion: { _ in continuation.finish() },
        receiveValue: { continuation.yield($0) }
      )
    }
    defer { subscription.cancel() }
    for await action in stream { send(action) }
  }
}

@Suite("TCA TaskLocal wrapper semantics")
@MainActor
struct TaskLocalWrappingTests {
  @ObservableState
  struct State: Equatable {
    var values: [String] = []
  }

  enum Action: Sendable {
    case sequence, runSequence, begin(UUID), cancel(UUID), value(String)
  }

  private func store(_ route: Route, gate: TaskLocalTestGate = .init()) -> Store<State, Action> {
    let base = Reduce<State, Action> { state, action in
      switch action {
      case .sequence: return .concatenate(.send(.value("1")), .send(.value("2")))
      case .runSequence:
        return .concatenate(
          .run { await $0(.value("1")) },
          .run { await $0(.value("2")) }
        )
      case let .begin(id):
        return .run { send in
          await gate.park()
          await send(.value("late"))
        }.cancellable(id: id)
      case let .cancel(id): return .cancel(id: id)
      case let .value(value):
        state.values.append(value)
        return .none
      }
    }
    return Store(initialState: State()) {
      TaskLocalReducer(base: base) { effect, _ in route.wrap(effect) }
    }
  }

  @Test(arguments: Route.allCases)
  fileprivate func concatenateOrdering(_ route: Route) async {
    let sync = store(route)
    let task = sync.send(.sequence)
    sync.send(.value("external"))
    await task.finish()
    let expected = route == .bufferedRun ? ["external", "1", "2"] : ["1", "2", "external"]
    #expect(sync.state.values == expected)

    let async = store(route)
    await async.send(.runSequence).finish()
    #expect(async.state.values == ["1", "2"])
  }

  @Test func anExternalPublisherCompletionDoesNotCarryTheSubscriptionContext() async {
    let upstream = PassthroughSubject<Action, Never>()
    let base = Reduce<State, Action> { state, action in
      switch action {
      case .sequence:
        return .concatenate(
          .publisher { upstream },
          .run { send in
            let scope = EffectTaskLocal.scope == nil ? "nil" : "bound"
            await send(.value(scope))
          }
        )
      case let .value(value):
        state.values.append(value)
        return .none
      default:
        return .none
      }
    }
    let store = Store(initialState: State()) {
      TaskLocalReducer(base: base) { effect, _ in Route.publisher.wrap(effect) }
    }

    let task = store.send(.sequence)
    upstream.send(completion: .finished)
    await task.finish()
    #expect(store.state.values == ["nil"])
  }

  @Test(arguments: Route.allCases)
  fileprivate func cancelIDReachesTheOperation(_ route: Route) async {
    let gate = TaskLocalTestGate()
    let store = store(route, gate: gate)
    let id = UUID()
    let running = store.send(.begin(id))
    await gate.started.wait()
    await store.send(.cancel(id)).finish()
    await gate.cancelled.wait()
    gate.release()
    await running.finish()
    #expect(store.state.values.isEmpty)
  }

  @Test(arguments: Route.allCases)
  fileprivate func storeTaskCancellationAndFinish(_ route: Route) async {
    let gate = TaskLocalTestGate()
    let store = store(route, gate: gate)
    let running = store.send(.begin(UUID()))
    await gate.started.wait()
    running.cancel()
    await gate.cancelled.wait()

    if route != .native {
      await running.finish()
      #expect(!gate.hasExited)
    }
    gate.release()
    await running.finish()
    await gate.exited.wait()
    #expect(gate.hasExited)
    #expect(store.state.values.isEmpty)
  }
}

struct TaskLocalTestSignal: Sendable {
  private let stream: AsyncStream<Void>
  private let continuation: AsyncStream<Void>.Continuation

  init() {
    (stream, continuation) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(1))
  }

  func signal() {
    continuation.yield(())
    continuation.finish()
  }

  func wait() async {
    var iterator = stream.makeAsyncIterator()
    _ = await iterator.next()
  }
}

@MainActor
final class TaskLocalTestGate {
  let started = TaskLocalTestSignal()
  let cancelled = TaskLocalTestSignal()
  let exited = TaskLocalTestSignal()
  private(set) var hasExited = false
  private var continuation: CheckedContinuation<Void, Never>?

  func park() async {
    await withTaskCancellationHandler {
      await withCheckedContinuation { continuation in
        self.continuation = continuation
        started.signal()
      }
    } onCancel: { [cancelled] in
      cancelled.signal()
    }
    hasExited = true
    exited.signal()
  }

  func release() {
    let held = continuation
    continuation = nil
    held?.resume()
  }
}
