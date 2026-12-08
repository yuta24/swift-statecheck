import StateCheckCore
@testable import StateCheckSimulationProbe
import Testing

@Suite(.timeLimit(.minutes(1))) @MainActor
struct SimulationFactoryContextTests {
    private enum FactoryError: Error { case refused }

    @MainActor
    private final class Receiver {
        var trials: [UInt64] = []
    }

    private struct Runtime {
        let handle: SimulationIsolationHandle?

        @MainActor init() {
            handle = SimulationFactoryContext.captureIsolationHandle()
        }

        @MainActor func reportLateDependency() {
            handle?.reportLateDependencyAfterTearDown()
        }
    }

    @Test func aCapturedHandleNotifiesOnlyItsOriginalOwner() async {
        let first = Receiver()
        let second = Receiver()
        let firstHandle = SimulationIsolationHandle(trialID: 42) { first.trials.append($0) }
        let secondHandle = SimulationIsolationHandle(trialID: 42) { second.trials.append($0) }

        #expect(Runtime().handle == nil)
        let firstRuntime = await SimulationFactoryContext.withIsolationHandle(firstHandle) {
            let runtime = Runtime()
            #expect(runtime.handle === firstHandle)
            return runtime
        }
        #expect(Runtime().handle == nil)
        await SimulationFactoryContext.withIsolationHandle(secondHandle) {
            let secondRuntime = Runtime()
            #expect(secondRuntime.handle === secondHandle)
            firstRuntime.reportLateDependency()
            #expect(first.trials == [42])
            #expect(second.trials.isEmpty)
            secondRuntime.reportLateDependency()
        }
        #expect(first.trials == [42])
        #expect(second.trials == [42])
    }

    enum FactoryExit: CaseIterable {
        case returned, threw, cancelled
    }

    @Test(arguments: FactoryExit.allCases)
    func tasksInheritingTheScopeCannotCaptureAfterFactoryExit(exit: FactoryExit) async {
        let handle = SimulationIsolationHandle(trialID: 1) { _ in Issue.record("Unexpected notification") }
        let childCanExit = Gate()
        let childHasStarted = Gate()
        let child = await Task { @MainActor in
            var child: Task<SimulationIsolationHandle?, Never>?
            do {
                try await SimulationFactoryContext.withIsolationHandle(handle) {
                    child = Task { @MainActor in
                        #expect(Runtime().handle === handle)
                        childHasStarted.open()
                        await childCanExit.wait()
                        return Runtime().handle
                    }
                    await childHasStarted.wait()
                    switch exit {
                    case .returned:
                        return
                    case .threw:
                        throw FactoryError.refused
                    case .cancelled:
                        withUnsafeCurrentTask { $0?.cancel() }
                        try Task.checkCancellation()
                    }
                }
                #expect(exit == .returned)
            } catch is FactoryError {
                #expect(exit == .threw)
            } catch is CancellationError {
                #expect(exit == .cancelled)
                #expect(Task.isCancelled)
            } catch {
                Issue.record("Unexpected error: \(error)")
            }
            #expect(Runtime().handle == nil)
            return child
        }.value

        childCanExit.open()
        #expect(child != nil)
        #expect(await child?.value == nil)
    }

    @Test func replayMasksTheOuterHandleAndRestoresItWhenDone() async throws {
        let handle = SimulationIsolationHandle(trialID: 1) { _ in Issue.record("Unexpected notification") }
        let specification = Specification<ProbeSystem.State, ProbeSystem.Action> {}
        let trace = Trace<ProbeSystem.Action>(steps: [])

        try await SimulationFactoryContext.withIsolationHandle(handle) {
            let result = try await replay(simulationTrace: trace, specification: specification) {
                #expect(Runtime().handle == nil)
                return ProbeSystem()
            }
            #expect(result.verdict == .passed)
            #expect(Runtime().handle === handle)
        }
        #expect(Runtime().handle == nil)
    }

    @Test func invalidReplayNeverCallsItsFactoryInAnOuterScope() async throws {
        let handle = SimulationIsolationHandle(trialID: 1) { _ in Issue.record("Unexpected notification") }
        let specification = Specification<ProbeSystem.State, ProbeSystem.Action> {}
        var step = TraceStep(action: ProbeSystem.Action.start(input: 7))
        step.kind = .advanceTime
        var calls = 0
        try await SimulationFactoryContext.withIsolationHandle(handle) {
            let result = try await replay(simulationTrace: Trace(steps: [step]), specification: specification) {
                calls += 1
                return ProbeSystem()
            }
            #expect(result.stopReason == .invalidTrace)
            #expect(calls == 0)
            #expect(Runtime().handle === handle)
        }
        #expect(Runtime().handle == nil)
    }

    @MainActor
    private final class Gate {
        private var waiter: CheckedContinuation<Void, Never>?
        private var isOpen = false

        func wait() async {
            guard !isOpen else { return }
            await withCheckedContinuation { waiter = $0 }
        }

        func open() {
            isOpen = true
            waiter?.resume()
            waiter = nil
        }
    }
}
