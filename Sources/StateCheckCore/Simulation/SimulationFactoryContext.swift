@MainActor
package final class SimulationIsolationHandle {
    package let trialID: UInt64
    private let notify: @MainActor @Sendable (UInt64) -> Void

    package init(trialID: UInt64, notify: @escaping @MainActor @Sendable (UInt64) -> Void) {
        self.trialID = trialID
        self.notify = notify
    }

    package func reportLateDependencyAfterTearDown() {
        notify(trialID)
    }
}

@MainActor
package enum SimulationFactoryContext {
    @MainActor
    private final class Access {
        var handle: SimulationIsolationHandle?

        init(_ handle: SimulationIsolationHandle?) {
            self.handle = handle
        }
    }

    @TaskLocal private static var access: Access?

    package static func captureIsolationHandle() -> SimulationIsolationHandle? {
        access?.handle
    }

    package static func withIsolationHandle<System>(
        _ handle: SimulationIsolationHandle?,
        operation: @MainActor () async throws -> System
    ) async rethrows -> System {
        let slot = Access(handle)
        // Tasks created inside the factory may still hold the slot after the binding unwinds.
        defer { slot.handle = nil }
        return try await $access.withValue(slot) { try await operation() }
    }
}
