@MainActor
func runTrial<System: TestSystem>(
    plan: TrialPlan<System.State, System.Action>,
    specification: Specification<System.State, System.Action>,
    isolationTracker: TrialIsolationTracker? = nil,
    isolationHandle: SimulationIsolationHandle? = nil,
    includeErrorDescriptions: Bool = false,
    makeSystem: @MainActor () async throws -> System
) async -> TrialOutcome<System.State, System.Action> {
    var trial = TrialExecution<System>(
        plan: plan, specification: specification, includeErrorDescriptions: includeErrorDescriptions
    )
    return await trial.run(isolationTracker: isolationTracker, isolationHandle: isolationHandle, makeSystem: makeSystem)
}

/// Shared by all trials and shrink candidates in one exploration.
@MainActor
final class TrialIsolationTracker {
    private final class Reference {
        weak var object: AnyObject?
        init(_ object: AnyObject) { self.object = object }
    }

    private var seen: [ObjectIdentifier: Reference] = [:]
    private var cleanupThreshold = 64

    /// Number of stored references, including released instances awaiting cleanup.
    var trackedInstanceCount: Int { seen.count }

    func register<System: TestSystem>(_ system: System) -> Bool {
        // Casting a value to AnyObject boxes it, which says nothing about shared dependencies.
        guard System.self is AnyObject.Type else { return true }
        let object = system as AnyObject
        let id = ObjectIdentifier(object)
        guard seen[id]?.object == nil else { return false }
        seen[id] = Reference(object)
        if seen.count >= cleanupThreshold {
            seen = seen.filter { $0.value.object != nil }
            cleanupThreshold = max(64, seen.count * 2)
        }
        return true
    }
}

extension TrialClock {
    @MainActor
    func interruption(at deadline: Instant?) -> ShrinkInterruption? {
        if Task.isCancelled { return .cancelled }
        if let deadline, now() >= deadline { return .timeLimit }
        return nil
    }
}

private struct TrialTermination {
    let verdict: Verdict
    let stop: TrialStop
    var interruptedOperation: InterruptedOperation? = nil

    var endReason: TrialEnd.Reason {
        switch stop {
        case .completed, .maxSteps, .deadEnd, .choicesExhausted, .generationRejected, .invalidTrace,
             .isolationNotConfirmed: .completed
        case .violation: .violation
        case .notQuiescent: .notQuiescent
        case .systemError: .systemError
        case .cancelled: .cancelled
        case .timeLimit: .timeLimit
        }
    }

    static func interrupted(_ interruption: ShrinkInterruption, during operation: InterruptedOperation? = nil) -> Self {
        // Shrink candidates use `stop == .timeLimit` to detect a deadline stop. The verdict
        // code is shared by exploration and shrinking.
        switch interruption {
        case .cancelled: Self(verdict: .incomplete(.init(code: .cancelled)), stop: .cancelled, interruptedOperation: operation)
        case .timeLimit: Self(verdict: .incomplete(.init(code: .explorationTimeLimit)), stop: .timeLimit, interruptedOperation: operation)
        }
    }

    static var isolationNotConfirmed: Self {
        Self(verdict: .incomplete(.init(code: .isolationNotConfirmed)), stop: .isolationNotConfirmed)
    }

    static func invalidTrace(_ reason: InvalidTraceReason) -> Self {
        Self(verdict: .invalidTrace(reason), stop: .invalidTrace)
    }
}

@MainActor
private struct TrialExecution<System: TestSystem> {
    typealias State = System.State
    typealias Action = System.Action

    let plan: TrialPlan<State, Action>
    let specification: Specification<State, Action>
    let includeErrorDescriptions: Bool

    private var source: ChoiceSource?
    private var coverage: Coverage
    private var steps: [TraceStep<Action>] = []
    private var lastObservedState: State?
    private var lastSimulationBoundary: SimulationBoundary?
    private var lastObservedStepCount: Int?
    private var violationObservation: Observation<State>?
    private var violations: [Violation] = []

    init(plan: TrialPlan<State, Action>, specification: Specification<State, Action>, includeErrorDescriptions: Bool) {
        self.plan = plan
        self.specification = specification
        self.includeErrorDescriptions = includeErrorDescriptions

        var kindNames: [String] = []
        if case let .generated(actions, reading) = plan.input {
            kindNames = actions.kinds.map(\.name)
            switch reading {
            case .seed(let seed):
                source = ChoiceSource(seed: seed, generatorFingerprint: actions.fingerprint)
            case .lenient(let choices):
                source = ChoiceSource(lenient: choices)
            case .strict(let choices):
                source = ChoiceSource(strict: choices, generatorFingerprint: actions.fingerprint)
            }
        }
        coverage = Coverage(specificationIDs: specification.ids, actionKindNames: kindNames)
    }

    mutating func run(
        isolationTracker: TrialIsolationTracker?,
        isolationHandle: SimulationIsolationHandle?,
        makeSystem: @MainActor () async throws -> System
    ) async -> TrialOutcome<State, Action> {
        if let reason = invalidInput {
            return outcome(.invalidTrace(reason))
        }
        // C1
        if let interruption = plan.clock.interruption(at: plan.deadline) {
            return outcome(.interrupted(interruption))
        }

        coverage.recordTrial()
        let system: System
        do {
            system = try await SimulationFactoryContext.withIsolationHandle(isolationHandle, operation: makeSystem)
        } catch {
            return outcome(systemError(error, phase: .makeSystem, stepIndex: nil))
        }
        if let isolationTracker, !isolationTracker.register(system) {
            // This instance already received its one tearDown call.
            return outcome(.isolationNotConfirmed, isolation: .notConfirmed(reason: "Factory reused a system instance."))
        }

        // A trial launched from another factory must hide that factory's handle from its adapter.
        return await SimulationFactoryContext.withIsolationHandle(nil) {
            let termination = await execute(on: system)
            let end = TrialEnd(
                reason: termination.endReason,
                interruptedOperation: termination.interruptedOperation,
                lastObservedStepCount: lastObservedStepCount
            )
            let isolation = await system.tearDown(end)
            if case .notConfirmed = isolation {
                switch termination.verdict {
                case .violated, .systemError, .notQuiescent, .invalidTrace:
                    break
                case .passed, .incomplete:
                    return outcome(.isolationNotConfirmed, end: end, isolation: isolation)
                }
            }
            return outcome(termination, end: end, isolation: isolation)
        }
    }

    private var invalidInput: InvalidTraceReason? {
        switch plan.input {
        case .trace(let trace):
            for (index, step) in trace.steps.enumerated() {
                guard step.kind == .action else {
                    return InvalidTraceReason(code: .unknownStepKind, stepIndex: index)
                }
                if step.action == nil || step.event != nil {
                    return InvalidTraceReason(code: .malformedDocument, stepIndex: index)
                }
            }
            return nil
        case .simulationReplay(let trace):
            return invalidSimulationTrace(trace)
        case .generated:
            return source?.invalidTraceReason
        }
    }

    private mutating func execute(on system: System) async -> TrialTermination {
        let simulation: (any SimulationEventSystem<State, Action>)?
        if case .simulationReplay = plan.input {
            guard let capability = system as? any SimulationEventSystem<State, Action> else {
                preconditionFailure("Simulation trial input requires a SimulationEventSystem.")
            }
            simulation = capability
        } else {
            simulation = nil
        }
        if let termination = await observe(system, simulation: simulation) { return termination }

        switch plan.input {
        case let .generated(actions, reading):
            return await executeGenerated(on: system, actions: actions, reading: reading)
        case .trace(let trace):
            for step in trace.steps.prefix(plan.maxSteps) {
                // All concrete steps are checked before creating the system.
                if let action = step.action,
                   let termination = await send(action, step: TraceStep(action: action), to: system) {
                    return termination
                }
            }
            return TrialTermination(verdict: .passed, stop: steps.count == trace.steps.count ? .completed : .maxSteps)
        case .simulationReplay(let trace):
            return await executeSimulationReplay(on: system, simulation: simulation!, trace: trace)
        }
    }

    private mutating func executeSimulationReplay(
        on system: System, simulation: any SimulationEventSystem<State, Action>, trace: Trace<Action>
    ) async -> TrialTermination {
        for step in trace.steps.prefix(plan.maxSteps) {
            // The shape of every step was validated before creating the system.
            if let event = step.event {
                if let termination = apply(event, step: step, to: simulation) { return termination }
                if let termination = await observe(system, simulation: simulation) { return termination }
            } else if let action = step.action,
                      let termination = await send(action, step: TraceStep(action: action), to: system, simulation: simulation) {
                return termination
            }
        }
        return TrialTermination(verdict: .passed, stop: steps.count == trace.steps.count ? .completed : .maxSteps)
    }

    private mutating func apply(
        _ event: SimulationEvent, step: TraceStep<Action>, to simulation: any SimulationEventSystem<State, Action>
    ) -> TrialTermination? {
        // C2, matching, recording and application share a synchronous MainActor section.
        if let interruption = plan.clock.interruption(at: plan.deadline) {
            return .interrupted(interruption)
        }
        let index = steps.count
        if let code = lastSimulationBoundary!.mismatch(for: event) {
            return .invalidTrace(.init(code: code, stepIndex: index))
        }
        recordStep(step)
        do {
            try simulation.applySimulationEvent(event)
        } catch {
            return systemError(error, phase: .send, stepIndex: index, during: .send(stepIndex: index))
        }
        return nil
    }

    private mutating func executeGenerated(
        on system: System,
        actions: ActionGenerator<State, Action>,
        reading: TrialPlan<State, Action>.ChoiceReading
    ) async -> TrialTermination {
        // The initial boundary was observed, and every iteration either observes the next
        // boundary or stops. The outer optional distinguishes an unobserved Optional State.
        while let state = lastObservedState {
            if source?.hasRemainingInput == false {
                return complete(at: .completed)
            }
            if steps.count == plan.maxSteps {
                if case .strict = reading {
                    return .invalidTrace(.init(code: .choiceBoundaryMismatch, stepIndex: steps.count))
                }
                return complete(at: .maxSteps)
            }

            let enabled = actions.enabledKindIndices(in: state)
            let selection: (kindIndex: Int, action: Action)?
            do {
                selection = try actions.generate(in: state, enabledKindIndices: enabled, using: &source!)
            } catch {
                recordSelection(enabled, in: actions)
                return generationEnded(error, reading: reading)
            }
            guard let selection else {
                return complete(at: .deadEnd)
            }
            recordSelection(enabled, in: actions)
            let name = actions.kinds[selection.kindIndex].name
            let step = TraceStep(action: selection.action, kindName: name)
            if let termination = await send(selection.action, step: step, to: system, reading: reading) {
                return termination
            }
        }
        preconditionFailure("Selection requires an observed state.")
    }

    private mutating func complete(at stop: TrialStop) -> TrialTermination {
        if stop.countsAsSelectionBoundary {
            coverage.recordSelectionBoundary(enabledKinds: [])
        }
        return TrialTermination(verdict: .passed, stop: stop)
    }

    private mutating func recordSelection(
        _ enabled: [Int], in actions: ActionGenerator<State, Action>
    ) {
        if enabled.isEmpty {
            // A supplied choice at this boundary may be rejected. Count the attempt, with no
            // enabled kinds and no normal dead end.
            coverage.recordSelectionAttemptWithoutEnabledKinds()
        } else {
            coverage.recordSelectionBoundary(enabledKinds: enabled.map { actions.kinds[$0].name })
        }
    }

    private mutating func send(
        _ action: Action, step: TraceStep<Action>, to system: System,
        reading: TrialPlan<State, Action>.ChoiceReading? = nil,
        simulation: (any SimulationEventSystem<State, Action>)? = nil
    ) async -> TrialTermination? {
        // C2. Only commit choices after this check, and count every attempted send.
        if let interruption = plan.clock.interruption(at: plan.deadline) {
            return .interrupted(interruption)
        }
        if let reading {
            do {
                try source?.finishStep()
            } catch {
                return generationEnded(error, reading: reading)
            }
            if let name = step.kindName { coverage.recordGenerated(kind: name) }
        }

        let index = steps.count
        recordStep(step)
        do {
            try await system.send(action)
        } catch {
            let interruptedOperation = InterruptedOperation.send(stepIndex: index)
            if error is CancellationError, Task.isCancelled {
                // The send was attempted, so it still counts, with the previous
                // boundary as the last observation.
                return .interrupted(.cancelled, during: interruptedOperation)
            }
            return systemError(error, phase: .send, stepIndex: index, during: interruptedOperation)
        }
        return await observe(system, simulation: simulation)
    }

    private mutating func recordStep(_ step: TraceStep<Action>) {
        steps.append(step)
        coverage.recordStep()
    }

    private mutating func observe(
        _ system: System, simulation: (any SimulationEventSystem<State, Action>)?
    ) async -> TrialTermination? {
        let count = steps.count
        let operation = InterruptedOperation.awaitBoundary(stepCount: count)
        var budget = plan.observationBudget
        let started = plan.clock.now()
        while true {
            let hint = await system.awaitBoundary(budget: budget)
            // C3. A terminal observation failure can outrank an interruption. Checking the
            // current boundary also prevents a stale hint from masking an observable boundary.
            let interruption = plan.clock.interruption(at: plan.deadline)
            if case .notQuiescent(let current) = system.currentBoundary() {
                switch simulation?.terminalSimulationDiagnostic {
                case .notQuiescent(let reason):
                    return TrialTermination(verdict: .notQuiescent(reason), stop: .notQuiescent, interruptedOperation: operation)
                case .systemError(let error):
                    return systemError(
                        error, phase: count == 0 ? .makeSystem : .send, stepIndex: count == 0 ? nil : count - 1,
                        during: operation
                    )
                case nil:
                    break
                }

                let reason: NotQuiescentReason?
                if current.isTimingDependent || current.code == .observerCancelled {
                    reason = current
                } else if case .notQuiescent(let hinted) = hint,
                          hinted.isTimingDependent || hinted.code == .observerCancelled {
                    reason = hinted
                } else {
                    let elapsed = plan.clock.now() - started
                    reason = elapsed >= plan.observationBudget.wallClock ? .init(code: .observationBudgetExceeded) : nil
                }
                if let reason, !(reason.code == .observerCancelled && interruption == .cancelled) {
                    return TrialTermination(verdict: .notQuiescent(reason), stop: .notQuiescent, interruptedOperation: operation)
                }
                if let interruption { return .interrupted(interruption, during: operation) }
                // Let queued executor work run. The next notification still needs a boundary recheck.
                await Task.yield()
                budget.wallClock = max(.zero, plan.observationBudget.wallClock - (plan.clock.now() - started))
                continue
            }
            if let interruption { return .interrupted(interruption, during: operation) }

            // currentBoundary, snapshot and evaluation run in one synchronous MainActor section.
            let state: State
            do {
                state = try system.snapshot()
            } catch {
                return systemError(
                    error, phase: .snapshot, stepIndex: count > 0 ? count - 1 : nil,
                    during: .snapshot(stepCount: count)
                )
            }
            let boundary = simulation?.simulationBoundary()
            let before = lastObservedState
            let evaluations: [SpecificationResult]
            if let before {
                let metadata: SimulationTransition?
                if let previous = lastSimulationBoundary, let boundary {
                    metadata = SimulationTransition(before: previous, after: boundary, event: steps.last?.event)
                } else {
                    metadata = nil
                }
                evaluations = specification.evaluateBoundary(
                    Transition(
                        before: before, after: state, action: steps.last?.action, stepIndex: count - 1,
                        simulation: metadata
                    )
                )
            } else {
                evaluations = specification.evaluateInvariants(state)
            }
            lastObservedState = state
            lastSimulationBoundary = boundary
            lastObservedStepCount = count
            coverage.recordEvaluations(evaluations)
            violations = evaluations.compactMap { result in
                guard case .violated(let message) = result.evaluation else { return nil }
                return Violation(specificationID: result.id, kind: result.kind, message: message)
            }
            guard let primary = violations.first else { return nil }
            violationObservation = Observation(before: before, after: state)
            return TrialTermination(verdict: .violated(primary.specificationID), stop: .violation)
        }
    }

    private func generationEnded(
        _ error: GenerationStop, reading: TrialPlan<State, Action>.ChoiceReading
    ) -> TrialTermination {
        if let reason = source?.strictReplayReason(for: error) { return .invalidTrace(reason) }
        let index = steps.count
        switch (reading, error) {
        case (.lenient, .exhausted):
            return TrialTermination(verdict: .passed, stop: .choicesExhausted(stepIndex: index))
        case (.lenient, .rejected(let reason)):
            return TrialTermination(
                verdict: .invalidTrace(.init(code: .choiceRejected, stepIndex: index, detail: reason)),
                stop: .generationRejected(stepIndex: index, reason: reason)
            )
        default:
            return systemError(error, phase: .generate, stepIndex: index)
        }
    }

    private func systemError(
        _ error: any Error, phase: SystemErrorInfo.Phase, stepIndex: Int?,
        during operation: InterruptedOperation? = nil
    ) -> TrialTermination {
        let info = SystemErrorInfo(
            phase: phase, stepIndex: stepIndex, errorType: String(describing: type(of: error)),
            errorDescription: includeErrorDescriptions ? String(describing: error) : nil
        )
        return TrialTermination(verdict: .systemError(info), stop: .systemError, interruptedOperation: operation)
    }

    private func outcome(
        _ termination: TrialTermination, end: TrialEnd? = nil, isolation: IsolationReport? = nil
    ) -> TrialOutcome<State, Action> {
        TrialOutcome(
            verdict: termination.verdict, stop: termination.stop, end: end, steps: steps,
            sentStepCount: steps.count, choices: source?.recordedSequence,
            lastObservedState: lastObservedState, violationObservation: violationObservation,
            violations: violations, coverage: coverage, isolation: isolation
        )
    }
}
