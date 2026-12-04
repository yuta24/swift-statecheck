import Combine
import ComposableArchitecture

@MainActor
final class EffectTaskScope {
  let id: EffectID
  var isOwner: (@MainActor () -> Bool)?

  init(id: EffectID) {
    self.id = id
  }
}

enum EffectTaskLocal {
  @TaskLocal static var scope: EffectTaskScope?

  /// Construct a leaf effect whose operation can prove which task owns its waits.
  static func run<Action>(
    _ operation: @escaping @MainActor @Sendable (Send<Action>) async throws -> Void
  ) -> Effect<Action> {
    .run { send in
      try await withOwner { try await operation(send) }
    }
  }

  @MainActor
  private static func withOwner(_ operation: () async throws -> Void) async rethrows {
    guard let scope, #available(macOS 15, iOS 18, *) else {
      try await operation()
      return
    }
    try await withUnsafeCurrentTask { owner in
      // Keep the comparison inside the lifetime of the asynchronous task borrow.
      scope.isOwner = { withUnsafeCurrentTask { $0 == owner } }
      defer { scope.isOwner = nil }
      try await operation()
    }
  }
}

/// Bind the context at subscription, when TCA's public publisher creates the effect task.
/// A Deferred publisher alone would end the binding before subscribing to its output.
struct ScopedEffectPublisher<Action>: Publisher {
  typealias Output = Action
  typealias Failure = Never

  let effect: Effect<Action>
  let scope: EffectTaskScope

  func receive(subscriber: some Subscriber<Action, Never>) {
    EffectTaskLocal.$scope.withValue(scope) {
      _EffectPublisher(effect).subscribe(subscriber)
    }
  }
}

struct TaskLocalReducer<Base: Reducer>: Reducer where Base.Action: Sendable {
  typealias State = Base.State
  typealias Action = Base.Action
  typealias Body = Never

  let base: Base
  let wrap: @MainActor (Effect<Action>, Action) -> Effect<Action>

  func _reduce(into state: inout State, action: Action) -> Effect<Action> {
    let effect = base._reduce(into: &state, action: action)
    let wrap = self.wrap
    return MainActor.assumeIsolated { wrap(effect, action) }
  }
}
