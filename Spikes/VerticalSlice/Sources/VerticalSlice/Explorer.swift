struct ExplorationConfiguration {
    var seed: UInt64 = 42
    var runs = 100
    var maxSteps = 20
    var observationBudget: Duration = .seconds(2)
    var shrinkRuns = 200
}

enum Verdict: Equatable {
    case passed
    case violation(String)
    case notQuiescent(QuiescenceDiagnostics)
    case invalidTrace(String)
}

struct Trial: Equatable {
    var verdict: Verdict = .passed
    var choices: [Int] = []
    var choiceRanges: [Range<Int>] = []
    var trace: [TraceStep] = []
    var observed: SearchState?
    var coverage: Coverage
}

struct ExplorationReport: Codable, Equatable {
    enum Status: String, Codable {
        case passed, violation, notQuiescent, invalidTrace
    }

    let schemaVersion: Int
    let status: Status
    let specificationID: String?
    let seed: UInt64?
    let runsExecuted: Int
    let shrinkRunsExecuted: Int
    let originalStepCount: Int?
    let shrunkStepCount: Int?
    let choiceReplayPolicy: String?
    let trialChoices: [[Int]]?
    let shrunkChoices: [Int]?
    let trace: [TraceStep]
    let observed: SearchState?
    let observationFailure: QuiescenceDiagnostics?
    let invalidTraceReason: String?
    let coverage: Coverage

    init(
        trial: Trial,
        coverage: Coverage,
        seed: UInt64? = nil,
        trialChoices: [[Int]]? = nil,
        shrink: ShrinkResult? = nil
    ) {
        schemaVersion = TraceDocument.currentVersion
        self.seed = seed
        self.trialChoices = trialChoices
        runsExecuted = trialChoices?.count ?? 1
        shrinkRunsExecuted = shrink?.runs ?? 0
        originalStepCount = seed == nil || trial.verdict == .passed ? nil : trial.trace.count
        shrunkStepCount = shrink?.trial.trace.count
        choiceReplayPolicy = seed == nil ? nil : "clampToRange"
        shrunkChoices = shrink?.trial.choices

        let final = shrink?.trial ?? trial
        trace = final.trace
        observed = final.observed
        self.coverage = coverage.finalized()
        switch final.verdict {
        case .passed: (status, specificationID, observationFailure, invalidTraceReason) = (.passed, nil, nil, nil)
        case let .violation(id): (status, specificationID, observationFailure, invalidTraceReason) = (.violation, id, nil, nil)
        case let .notQuiescent(diagnostics):
            (status, specificationID, observationFailure, invalidTraceReason) = (.notQuiescent, nil, diagnostics, nil)
        case let .invalidTrace(reason):
            (status, specificationID, observationFailure, invalidTraceReason) = (.invalidTrace, nil, nil, reason)
        }
    }
}

@MainActor
struct Explorer {
    enum Input {
        case generate(seed: UInt64)
        case choices([Int])
        case trace([TraceStep])
    }

    let specification: Specification
    let makeSystem: () -> SearchSystem

    init(specification: Specification = .search, makeSystem: @escaping @MainActor () -> SearchSystem) {
        self.specification = specification
        self.makeSystem = makeSystem
    }

    func explore(_ configuration: ExplorationConfiguration) async -> ExplorationReport {
        precondition(configuration.runs >= 0 && configuration.maxSteps >= 0 && configuration.shrinkRuns >= 0)
        var generator = SplitMix64(state: configuration.seed)
        var coverage = Coverage(specification: specification)
        var tapes: [[Int]] = []
        for _ in 0..<configuration.runs {
            let trial = await runTrial(
                .generate(seed: generator.next()),
                maxSteps: configuration.maxSteps,
                observationBudget: configuration.observationBudget
            )
            tapes.append(trial.choices)
            coverage.merge(trial.coverage)

            switch trial.verdict {
            case .passed:
                continue
            case .violation:
                let shrunk = await shrink(trial, budget: configuration.shrinkRuns) { choices in
                    await runTrial(.choices(choices), maxSteps: configuration.maxSteps,
                                   observationBudget: configuration.observationBudget)
                }
                return ExplorationReport(trial: trial, coverage: coverage, seed: configuration.seed,
                                         trialChoices: tapes, shrink: shrunk)
            case .notQuiescent, .invalidTrace:
                return ExplorationReport(trial: trial, coverage: coverage, seed: configuration.seed, trialChoices: tapes)
            }
        }
        return ExplorationReport(trial: Trial(coverage: coverage), coverage: coverage,
                                 seed: configuration.seed, trialChoices: tapes)
    }

    func replay(_ trace: [TraceStep], observationBudget: Duration = .seconds(2)) async -> ExplorationReport {
        let trial = await runTrial(.trace(trace), maxSteps: trace.count, observationBudget: observationBudget)
        return ExplorationReport(trial: trial, coverage: trial.coverage)
    }

    func runTrial(_ input: Input, maxSteps: Int, observationBudget: Duration = .seconds(2)) async -> Trial {
        let system = makeSystem()
        let trial = await execute(input, on: system, maxSteps: maxSteps, observationBudget: observationBudget)
        if case .notQuiescent = trial.verdict {
            await system.finish(waitForEffects: false)
        } else {
            await system.finish(waitForEffects: true)
        }
        return trial
    }

    private func execute(
        _ input: Input,
        on system: SearchSystem,
        maxSteps: Int,
        observationBudget: Duration
    ) async -> Trial {
        var trial = Trial(coverage: Coverage(specification: specification))
        var tape: ChoiceTape?
        switch input {
        case let .generate(seed): tape = ChoiceTape(seed: seed)
        case let .choices(choices): tape = ChoiceTape(replaying: choices)
        case .trace: break
        }

        guard await observe(system, budget: observationBudget, transition: nil, trial: &trial) else { return trial }
        var time = 0
        steps: for index in 0..<maxSteps {
            let pending = system.runtime.pendingRequests
            let operation: Operation
            let expectedTime: Int?
            switch input {
            case .generate, .choices:
                guard let next = tape?.nextOperation(pending: pending) else { break steps }
                operation = next
                expectedTime = nil
            case let .trace(trace):
                guard index < trace.count else { break steps }
                operation = trace[index].operation
                expectedTime = trace[index].virtualTimeMilliseconds
            }

            let before = system.state
            let request: PendingRequest<String>?
            switch operation {
            case .queryChanged, .advanceTime: request = nil
            case let .complete(id, _): request = pending.first { $0.id == id }
            }
            if let problem = apply(operation, pendingRequest: request, expectedTime: expectedTime, time: &time, system: system) {
                trial.verdict = .invalidTrace("Step \(index + 1): \(problem)")
                return trial
            }

            trial.coverage.record(operation)
            trial.trace.append(TraceStep(operation, virtualTimeMilliseconds: time))
            if let position = tape?.position {
                let start = trial.choiceRanges.last?.upperBound ?? 0
                trial.choiceRanges.append(start..<position)
            }
            let atBoundary = await observe(system, budget: observationBudget, transition: { after in
                Transition(before: before, operation: operation, after: after, completedRequest: request)
            }, trial: &trial)
            if !atBoundary { break }
        }
        if let tape { trial.choices = tape.prefix(through: trial.choiceRanges.last?.upperBound ?? 0) }
        return trial
    }

    private func observe(
        _ system: SearchSystem,
        budget: Duration,
        transition: ((SearchState) -> Transition)?,
        trial: inout Trial
    ) async -> Bool {
        switch await system.runtime.waitForQuiescence(budget: budget) {
        case let .notQuiescent(diagnostics):
            trial.verdict = .notQuiescent(diagnostics)
            return false
        case .quiescent:
            let state = system.state
            trial.observed = state
            if let id = trial.coverage.evaluate(specification, state: state, transition: transition?(state)) {
                trial.verdict = .violation(id)
                return false
            }
            return true
        }
    }

    private func apply(
        _ operation: Operation,
        pendingRequest: PendingRequest<String>?,
        expectedTime: Int?,
        time: inout Int,
        system: SearchSystem
    ) -> String? {
        var resultingTime = time
        if case let .advanceTime(milliseconds) = operation {
            let (sum, overflow) = time.addingReportingOverflow(milliseconds)
            guard milliseconds >= 0, !overflow else { return "invalid virtual time advance" }
            resultingTime = sum
        }
        if let expectedTime, expectedTime != resultingTime { return "virtual time does not match the trace" }

        switch operation {
        case let .queryChanged(query):
            system.changeQuery(query)
        case let .complete(id, completion):
            guard pendingRequest != nil else { return "request \(id.endpoint)#\(id.ordinal) is not pending" }
            let completed: Bool
            switch completion {
            case let .success(response): completed = system.runtime.complete(id, .success(response))
            case .failure: completed = system.runtime.fail(id)
            }
            guard completed else { return "request \(id.endpoint)#\(id.ordinal) could not be completed" }
        case let .advanceTime(milliseconds):
            system.runtime.advance(by: .milliseconds(milliseconds))
        }
        time = resultingTime
        return nil
    }
}
