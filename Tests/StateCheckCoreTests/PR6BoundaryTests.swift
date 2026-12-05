import StateCheckFixtures
import Testing
@testable import StateCheckCore

extension ExplorationTests {
    @Test func observationBudgetStopsWithoutReadingSlowState() async throws {
        let clock = PR6Clock()
        let audit = PR6Audit<Int>()
        let system = SlowSystem(slowAfter: 1, now: { clock.now }, sleep: { clock.advance(by: $0) })
        let spec = Specification<SlowState, SlowAction> {
            Invariant("observed") { state in
                audit.values.append(state.value)
                return true
            }
        }
        let result = try await explore(
            spec, actions: SlowSystem.generator,
            configuration: .init(runs: 2, maxSteps: 3, observationBudget: .init(wallClock: .seconds(5))),
            clock: clock.value
        ) {
            system
        }
        #expect(result.verdict == .notQuiescent(.init(code: .observationBudgetExceeded, detail: "slow system")))
        #expect(result.isTimingDependent)
        #expect(clock.now == .seconds(5))
        #expect(audit.values == [0])
        #expect(system.snapshotCount == 1)
        #expect(system.awaitCount == 2)
        #expect(system.tearDownEnds == [
            TrialEnd(reason: .notQuiescent, interruptedOperation: .awaitBoundary(stepCount: 1), lastObservedStepCount: 0),
        ])
        let trial = try #require(result.inconclusive)
        #expect(trial.lastObservedState == SlowState())
        #expect(trial.steps.map(\.action) == [.increment])
        #expect(trial.choices.stepEnds == [1])
        #expect(trial.interruptedOperation == .awaitBoundary(stepCount: 1))
    }

    @Test(.timeLimit(.minutes(1))) func rechecksAfterStateAdvancesDuringAwait() async throws {
        let gate = ScriptedGate()
        let audit = PR6Audit<Int>()
        let system = ScriptedSystem(script: .init(boundary: [0: [.classifyThenApply(.increment, suspendingAt: gate)]]))
        let spec = Specification<ScriptedState, ScriptedAction> {
            Invariant("recorded-revision") { state in
                audit.values.append(state.revision)
                return state.value == 1
            }
        }
        let task = Task { @MainActor in
            try await explore(spec, actions: pr6Increment, configuration: .init(runs: 1, maxSteps: 0)) { system }
        }
        defer { task.cancel() }
        try #require(await gate.arrived())
        #expect(audit.values.isEmpty)
        #expect(system.observations.isEmpty)
        gate.open()
        let result = try await task.value
        #expect(result.verdict == .passed)
        #expect(audit.values == [1])
        let observation = try #require(system.observations.first)
        #expect(observation.stateAdvancedAfterHint)
        #expect(observation.isSameInstantAsRecheck)
    }

    @Test func retriesUnobservableRecheckWithRemainingBudget() async throws {
        let clock = PR6Clock()
        let audit = PR6Audit<Int>()
        let system = ScriptedSystem(script: .init(boundary: [0: [
            .custom { system, _ in
                clock.advance(by: .seconds(2))
                system.deliver(.startEffect)
                return .quiescent
            },
            .settle,
        ]]))
        let spec = Specification<ScriptedState, ScriptedAction> {
            Invariant("settled") { state in
                audit.values.append(state.revision)
                return state.pendingEffects == 0 && state.value == 10
            }
        }
        let result = try await explore(
            spec, actions: pr6Increment,
            configuration: .init(runs: 1, maxSteps: 0, observationBudget: .init(wallClock: .seconds(5))),
            clock: clock.value
        ) {
            system
        }
        #expect(result.verdict == .passed)
        #expect(audit.values == [2])
        #expect(system.observations.count == 1)
        #expect(system.observations.first?.isSameInstantAsRecheck == true)
        let waits = system.events.compactMap { event -> Duration? in
            guard case .awaitBoundaryStarted(stepCount: 0, budget: let budget) = event else { return nil }
            return budget.wallClock
        }
        #expect(waits == [.seconds(5), .seconds(3)])
    }

    @Test func immediateRetriesYieldUntilObservationBudgetExpires() async throws {
        let clock = PR6Clock()
        let reason = NotQuiescentReason(code: .scriptedPendingEffects)
        let startCompetingTask = ScriptedSystem.BoundaryBehavior.custom { _, _ in
            clock.advance(by: .seconds(2))
            Task(priority: .high) { @MainActor in
                clock.advance(by: .seconds(1))
            }
            return .quiescent
        }
        let expireBudget = ScriptedSystem.BoundaryBehavior.custom { _, budget in
            // A bounded script lets the test finish even if the runner never yields.
            #expect(budget.wallClock == .seconds(2))
            clock.advance(by: budget.wallClock)
            return .quiescent
        }
        let system = ScriptedSystem(script: .init(boundary: [0:
            [.immediate, startCompetingTask] + Array(repeating: .immediate, count: 16) + [expireBudget],
        ]))
        system.boundaryOverride = .notQuiescent(reason)

        let result = try await explore(
            pr6ScriptedSpec, actions: pr6Increment,
            configuration: .init(runs: 1, maxSteps: 0, observationBudget: .init(wallClock: .seconds(5))),
            clock: clock.value
        ) { system }

        #expect(result.verdict == .notQuiescent(.init(code: .observationBudgetExceeded)))
        #expect(result.isTimingDependent)
        #expect(system.events.contains(.awaitBoundaryReturned(stepCount: 0, result: .notQuiescent(reason))))
        #expect(system.observations.isEmpty)
        #expect(system.tearDownEnds == [
            TrialEnd(reason: .notQuiescent, interruptedOperation: .awaitBoundary(stepCount: 0), lastObservedStepCount: nil),
        ])
    }

    @Test func expiredObservationBudgetOutranksExplorationDeadline() async throws {
        let clock = PR6Clock()
        let system = ScriptedSystem(script: .init(boundary: [0: [.custom { system, _ in
            system.deliver(.startEffect)
            clock.advance(by: .seconds(5))
            return .quiescent
        }]], isolation: { _ in .notConfirmed(reason: "pending") }))
        let result = try await explore(
            pr6ScriptedSpec, actions: pr6Increment,
            configuration: .init(runs: 3, observationBudget: .init(wallClock: .seconds(5)), timeLimit: .seconds(5)),
            clock: clock.value
        ) {
            system
        }
        #expect(result.verdict == .notQuiescent(.init(code: .observationBudgetExceeded)))
        #expect(result.isTimingDependent)
        #expect(result.runsExecuted == 1)
        #expect(system.observations.isEmpty)
        #expect(system.tearDownEnds == [
            TrialEnd(reason: .notQuiescent, interruptedOperation: .awaitBoundary(stepCount: 0), lastObservedStepCount: nil),
        ])
    }

    @Test(arguments: [false, true]) func rechecksAdapterBudgetFailureBeforeUsingIt(stillPending: Bool) async throws {
        let clock = PR6Clock()
        let reason = NotQuiescentReason(code: .observationBudgetExceeded, detail: "adapter budget")
        let system = ScriptedSystem(script: .init(boundary: [0: [.custom { system, _ in
            if stillPending { system.deliver(.startEffect) }
            return .notQuiescent(reason)
        }]]))
        let result = try await explore(
            pr6ScriptedSpec, actions: pr6Increment, configuration: .init(runs: 1, maxSteps: 0), clock: clock.value
        ) { system }
        #expect(result.verdict == (stillPending ? .notQuiescent(reason) : .passed))
        #expect(result.isTimingDependent == stillPending)
        #expect(system.observations.count == (stillPending ? 0 : 1))
    }

    @Test(.timeLimit(.minutes(1))) func cancellingWhileWaitingOutranksObserverCancellationAndDeadline() async throws {
        let gate = ScriptedGate()
        let clock = PR6Clock()
        let system = ScriptedSystem(script: .init(boundary: [1: [.wait(gate)]]))
        let task = Task { @MainActor in
            try await explore(
                pr6ScriptedSpec, actions: pr6Increment,
                configuration: .init(runs: 3, maxSteps: 2, timeLimit: .seconds(3)), clock: clock.value
            ) { system }
        }
        defer { task.cancel() }
        try #require(await gate.arrived())
        clock.advance(by: .seconds(3))
        task.cancel()
        let result = try await task.value
        #expect(result.verdict == .incomplete(.init(code: .cancelled)))
        #expect(!result.isTimingDependent)
        #expect(result.runsExecuted == 1)
        #expect(system.observations.map(\.stepCount) == [0])
        #expect(system.events.contains(.awaitBoundaryReturned(
            stepCount: 1, result: .notQuiescent(.init(code: .observerCancelled))
        )))
        #expect(system.tearDownEnds == [
            TrialEnd(reason: .cancelled, interruptedOperation: .awaitBoundary(stepCount: 1), lastObservedStepCount: 0),
        ])
    }

    @Test func adapterObserverCancellationKeepsItsOwnReason() async throws {
        let reason = NotQuiescentReason(code: .observerCancelled)
        let system = ScriptedSystem(script: .init(boundary: [0: [.immediate]]))
        system.boundaryOverride = .notQuiescent(reason)
        let result = try await explore(pr6ScriptedSpec, actions: pr6Increment, configuration: .init(runs: 2)) { system }
        #expect(result.verdict == .notQuiescent(reason))
        #expect(!result.isTimingDependent)
        #expect(system.observations.isEmpty)
        #expect(system.tearDownEnds == [
            TrialEnd(reason: .notQuiescent, interruptedOperation: .awaitBoundary(stepCount: 0), lastObservedStepCount: nil),
        ])
    }

    @Test func closesPartialSendAndKeepsPreviousObservation() async throws {
        let system = ThrowingSystem()
        let spec = Specification<ThrowingState, ThrowingAction> { Invariant("under-100") { $0.value < 100 } }
        let result = try await explore(
            spec, actions: ThrowingSystem.generator,
            configuration: .init(runs: 3, maxSteps: 20, output: .init(includeErrorDescriptions: true))
        ) { system }
        let trial = try #require(result.inconclusive)
        let index = try #require(system.sentActions.firstIndex(of: .explode))
        guard case .systemError(let failure) = result.verdict else {
            Issue.record("The partial send should produce systemError.")
            return
        }
        #expect(result.runsExecuted == 1)
        #expect(failure.phase == .send)
        #expect(failure.stepIndex == index)
        #expect(failure.errorType == String(describing: ThrowingError.self))
        #expect(failure.errorDescription == String(describing: ThrowingError.rejected(stepIndex: index)))
        #expect(system.state.value == index + 100)
        #expect(trial.lastObservedState?.value == index)
        #expect(trial.interruptedOperation == .send(stepIndex: index))
        #expect(trial.steps.last?.action == .explode)
        #expect(trial.choices.stepEnds.count == index + 1)
        #expect(result.coverage.exploration.steps == index + 1)
        #expect(result.coverage.exploration.specifications["under-100"]?.evaluated == index + 1)
        #expect(system.tearDownEnds == [
            TrialEnd(reason: .systemError, interruptedOperation: .send(stepIndex: index), lastObservedStepCount: index),
        ])
    }

    @Test(arguments: [0, 1]) func closesAfterSnapshotFailure(at count: Int) async throws {
        let system = ScriptedSystem(script: .init(snapshotFailures: [count]))
        let result = try await explore(pr6ScriptedSpec, actions: pr6Increment, configuration: .init(runs: 3, maxSteps: 3)) {
            system
        }
        let trial = try #require(result.inconclusive)
        #expect(result.verdict == .systemError(.init(
            phase: .snapshot, stepIndex: count > 0 ? count - 1 : nil,
            errorType: String(describing: ScriptedError.self), errorDescription: nil
        )))
        #expect(trial.lastObservedState == (count == 0 ? nil : ScriptedState()))
        #expect(trial.interruptedOperation == .snapshot(stepCount: count))
        #expect(trial.steps.count == count)
        #expect(system.tearDownEnds == [
            TrialEnd(reason: .systemError, interruptedOperation: .snapshot(stepCount: count),
                     lastObservedStepCount: count == 0 ? nil : count - 1),
        ])
    }

    @Test func stopsAfterFactoryErrorAndCountsTheAttempt() async throws {
        let factory = ScriptedSystemFactory(failingCalls: [1])
        let result = try await explore(
            pr6ScriptedSpec, actions: pr6Increment, configuration: .init(runs: 4, maxSteps: 0)
        ) { try factory.makeSystem() }
        let trial = try #require(result.inconclusive)
        #expect(result.verdict == .systemError(.init(
            phase: .makeSystem, stepIndex: nil, errorType: String(describing: ScriptedError.self), errorDescription: nil
        )))
        #expect(result.runsExecuted == 2)
        #expect(result.coverage.exploration.trials == 2)
        #expect(factory.callCount == 2)
        #expect(factory.created.count == 1)
        #expect(factory.created.first?.tearDownEnds == [
            TrialEnd(reason: .completed, interruptedOperation: nil, lastObservedStepCount: 0),
        ])
        #expect(trial.runIndex == 1)
        #expect(trial.choices.stepEnds.isEmpty)
        #expect(trial.lastObservedState == nil)
        #expect(trial.interruptedOperation == nil)
    }

    @Test func stopsWhenIsolationIsUnconfirmedOrAnInstanceRecurs() async throws {
        let unconfirmed = ScriptedSystemFactory { _ in .init(isolation: { _ in .notConfirmed(reason: "work remains") }) }
        let reused = ScriptedSystemFactory(reusesInstanceFromCall: 1)
        for (factory, expectedCalls) in [(unconfirmed, 1), (reused, 2)] {
            let result = try await explore(pr6ScriptedSpec, actions: pr6Increment, configuration: .init(runs: 4, maxSteps: 0)) {
                try factory.makeSystem()
            }
            #expect(result.verdict == .incomplete(.init(code: .isolationNotConfirmed)))
            #expect(result.runsExecuted == expectedCalls)
            #expect(factory.callCount == expectedCalls)
            #expect(factory.created.count == 1)
            #expect(factory.created.first?.tearDownEnds == [
                TrialEnd(reason: .completed, interruptedOperation: nil, lastObservedStepCount: 0),
            ])
        }

        let first = ScriptedSystem(id: 0)
        let second = ScriptedSystem(id: 1)
        var factories = 0
        let result = try await explore(pr6ScriptedSpec, actions: pr6Increment, configuration: .init(runs: 4, maxSteps: 0)) {
            defer { factories += 1 }
            return factories == 1 ? second : first
        }
        #expect(result.verdict == .incomplete(.init(code: .isolationNotConfirmed)))
        #expect(factories == 3)
        #expect(first.tearDownEnds.count == 1)
        #expect(second.tearDownEnds.count == 1)
    }

    @Test func isolationTrackerPrunesReleasedInstancesAtCleanupThreshold() {
        let tracker = TrialIsolationTracker()
        let retained = ScriptedSystem()
        let triggeringCleanup = ScriptedSystem()
        #expect(tracker.register(retained))
        do {
            let transient = (0..<62).map { ScriptedSystem(id: $0) }
            for system in transient {
                #expect(tracker.register(system))
            }
        }
        #expect(tracker.trackedInstanceCount == 63)
        #expect(tracker.register(triggeringCleanup))
        #expect(tracker.trackedInstanceCount == 2)
        #expect(!tracker.register(retained))
        #expect(!tracker.register(triggeringCleanup))
    }

    @Test func preservesViolationWhenIsolationIsUnconfirmed() async throws {
        let factory = ScriptedSystemFactory { _ in .init(isolation: { _ in .notConfirmed(reason: "work remains") }) }
        let result = try await explore(
            Specification<ScriptedState, ScriptedAction> { Invariant("broken") { _ in false } },
            actions: pr6Increment, configuration: .init(runs: 3)
        ) { try factory.makeSystem() }
        let example = try #require(result.counterexample)
        #expect(result.verdict == .violated("broken"))
        #expect(example.shrink.stoppedBy == .isolationNotConfirmed)
        #expect(result.coverage.shrinking == nil)
        #expect(factory.callCount == 1)
        #expect(factory.created.first?.tearDownEnds == [
            TrialEnd(reason: .violation, interruptedOperation: nil, lastObservedStepCount: 0),
        ])
    }

    @Test func stopsAtC1BeforeCreatingASystem() async throws {
        let clock = PR6Clock()
        let factory = ScriptedSystemFactory()
        let configuration = ExplorationConfiguration(runs: 2, timeLimit: .zero)
        let timed = try await explore(
            pr6ScriptedSpec, actions: pr6Increment, configuration: configuration, clock: clock.value
        ) { try factory.makeSystem() }
        #expect(timed.verdict == .incomplete(.init(code: .explorationTimeLimit)))
        #expect(timed.runsExecuted == 0)
        #expect(timed.isTimingDependent)

        let task = Task { @MainActor in
            try await explore(pr6ScriptedSpec, actions: pr6Increment, configuration: configuration, clock: clock.value) {
                try factory.makeSystem()
            }
        }
        task.cancel()
        let cancelled = try await task.value
        #expect(cancelled.verdict == .incomplete(.init(code: .cancelled)))
        #expect(cancelled.runsExecuted == 0)
        #expect(!cancelled.isTimingDependent)
        #expect(factory.callCount == 0)
    }

    @Test(arguments: [false, true]) func stopsAtC2WithoutCommittingTheGeneratedStep(cancelled: Bool) async throws {
        let clock = PR6Clock()
        let system = ScriptedSystem()
        let actions = ActionGenerator<ScriptedState, ScriptedAction> {
            ActionKind("increment") { _ in
                Gen { _ in
                    clock.advance(by: .seconds(2))
                    if cancelled { withUnsafeCurrentTask { $0?.cancel() } }
                    return .increment
                }
            }
        }
        await Task { @MainActor in
            let trial = await runTrial(
                plan: TrialPlan(
                    input: .generated(actions: actions, choices: .seed(0)), maxSteps: 2,
                    observationBudget: .default, clock: clock.value, deadline: .seconds(2)
                ),
                specification: pr6ScriptedSpec
            ) { system }
            #expect(trial.stop == (cancelled ? .cancelled : .timeLimit))
            #expect(trial.sentStepCount == 0)
            #expect(trial.choices?.values.isEmpty == true)
            #expect(trial.choices?.stepEnds.isEmpty == true)
            #expect(trial.coverage.actionKinds["increment"] == ActionKindCounts(enabled: 1, generated: 0))
            #expect(trial.coverage.selectionBoundaries == 1)
        }.value
        #expect(system.sentCount == 0)
        #expect(system.tearDownEnds == [
            TrialEnd(reason: cancelled ? .cancelled : .timeLimit, interruptedOperation: nil, lastObservedStepCount: 0),
        ])
    }

    @Test func lenientInputAtBoundaryWithNoEnabledKindsCountsSelectionWithoutDeadEnd() async {
        let actions = ActionGenerator<ScriptedState, ScriptedAction> {
            ActionKind("increment", isEnabled: { $0.value == 0 }, action: .increment)
        }
        let choices = ChoiceSequence(
            values: [0, 0], stepEnds: [1, 2], metadata: .init(generatorFingerprint: actions.fingerprint)
        )
        let trial = await runTrial(
            plan: TrialPlan(
                input: .generated(actions: actions, choices: .lenient(choices)), maxSteps: 2,
                observationBudget: .default, clock: .continuous(), deadline: nil
            ),
            specification: pr6ScriptedSpec
        ) { ScriptedSystem() }

        #expect(trial.verdict.status == .invalidTrace)
        if case .invalidTrace(let reason) = trial.verdict {
            #expect(reason.code == .choiceRejected)
            #expect(reason.stepIndex == 1)
        }
        #expect(trial.sentStepCount == 1)
        #expect(trial.choices?.stepEnds == [1])
        #expect(trial.coverage.selectionBoundaries == 2)
        #expect(trial.coverage.deadEnds == 0)
        #expect(trial.coverage.actionKinds["increment"] == ActionKindCounts(enabled: 1, generated: 1))
    }

    @Test(arguments: [false, true]) func closesAtInitialC3AfterFactoryReturns(unconfirmed: Bool) async throws {
        let clock = PR6Clock()
        let factory = ScriptedSystemFactory { _ in
            .init(isolation: { _ in unconfirmed ? .notConfirmed(reason: "work remains") : .isolated })
        }
        let result = try await explore(
            pr6ScriptedSpec, actions: pr6Increment,
            configuration: .init(runs: 3, timeLimit: .seconds(2), output: .init(includeTimings: true)), clock: clock.value
        ) {
            let system = try factory.makeSystem()
            clock.advance(by: .seconds(2))
            return system
        }
        let system = try #require(factory.created.first)
        let code: IncompleteReason.Code = unconfirmed ? .isolationNotConfirmed : .explorationTimeLimit
        #expect(result.verdict == .incomplete(.init(code: code)))
        #expect(result.isTimingDependent)
        #expect(result.timings?.exploration == .seconds(2))
        #expect(result.timings?.shrinking == .zero)
        #expect(factory.callCount == 1)
        #expect(system.observations.isEmpty)
        #expect(system.tearDownEnds == [
            TrialEnd(reason: .timeLimit, interruptedOperation: .awaitBoundary(stepCount: 0), lastObservedStepCount: nil),
        ])
    }

    @Test(.timeLimit(.minutes(1))) func sendErrorOutranksCancellationDeadlineAndUnconfirmedIsolation() async throws {
        let gate = ScriptedGate()
        let clock = PR6Clock()
        let system = ScriptedSystem(script: .init(
            send: [0: .custom { _, _ in
                _ = await gate.pass()
                throw ScriptedError.send(stepIndex: 0)
            }],
            isolation: { _ in .notConfirmed(reason: "work remains") }
        ))
        let task = Task { @MainActor in
            try await explore(
                pr6ScriptedSpec, actions: pr6Increment,
                configuration: .init(runs: 3, timeLimit: .seconds(2)), clock: clock.value
            ) { system }
        }
        defer { task.cancel() }
        try #require(await gate.arrived())
        clock.advance(by: .seconds(2))
        task.cancel()
        gate.open()
        let result = try await task.value
        #expect(result.verdict == .systemError(.init(
            phase: .send, stepIndex: 0, errorType: String(describing: ScriptedError.self), errorDescription: nil
        )))
        #expect(result.runsExecuted == 1)
        #expect(system.observations.map(\.stepCount) == [0])
        #expect(system.tearDownEnds == [
            TrialEnd(reason: .systemError, interruptedOperation: .send(stepIndex: 0), lastObservedStepCount: 0),
        ])
    }

    @Test(.timeLimit(.minutes(1))) func cancellationDuringSuccessfulSendStopsAtNextObservation() async throws {
        let gate = ScriptedGate()
        let system = ScriptedSystem(script: .init(send: [0: .custom { system, action in
            _ = await gate.pass()
            system.deliver(action)
        }]))
        let task = Task { @MainActor in
            try await explore(pr6ScriptedSpec, actions: pr6Increment, configuration: .init(runs: 3, maxSteps: 2)) {
                system
            }
        }
        defer { task.cancel() }
        try #require(await gate.arrived())
        task.cancel()
        let result = try await task.value

        #expect(result.verdict == .incomplete(.init(code: .cancelled)))
        #expect(!result.isTimingDependent)
        #expect(result.runsExecuted == 1)
        #expect(system.sentCount == 1)
        #expect(system.state.value == 1)
        #expect(system.events.contains(.sendFinished(stepIndex: 0)))
        #expect(system.observations.map(\.stepCount) == [0])
        #expect(system.tearDownEnds == [
            TrialEnd(reason: .cancelled, interruptedOperation: .awaitBoundary(stepCount: 1), lastObservedStepCount: 0),
        ])
    }

    @Test func confirmedViolationOutranksCancellationAndDeadline() async throws {
        let clock = PR6Clock()
        let factory = ScriptedSystemFactory()
        let spec = Specification<ScriptedState, ScriptedAction> {
            Invariant("broken-at-boundary") { _ in
                clock.advance(by: .seconds(5))
                withUnsafeCurrentTask { $0?.cancel() }
                return false
            }
        }
        let result = try await Task { @MainActor in
            try await explore(
                spec, actions: pr6Increment, configuration: .init(runs: 3, timeLimit: .seconds(5)),
                clock: clock.value
            ) { try factory.makeSystem() }
        }.value
        #expect(result.verdict == .violated("broken-at-boundary"))
        #expect(result.counterexample?.observation.after == ScriptedState())
        #expect(factory.callCount == 1)
        #expect(factory.created.first?.tearDownEnds == [
            TrialEnd(reason: .violation, interruptedOperation: nil, lastObservedStepCount: 0),
        ])
    }
}

@MainActor
final class PR6Clock {
    private(set) var now = Duration.zero
    var value: TrialClock { TrialClock { self.now } }
    func advance(by duration: Duration) { now += duration }
}

let pr6Increment = ActionGenerator<ScriptedState, ScriptedAction> {
    ActionKind("increment", action: .increment)
}

let pr6ScriptedSpec = Specification<ScriptedState, ScriptedAction> {
    Invariant("nonnegative") { $0.value >= 0 }
}
