import StateCheckCore

/// Upper bound on the number of choice values shown in the `Replay choices:` line (provisional).
let replayChoicesLineLimit = 256

/// Escapes line breaks (`\n` becomes the two characters `\n`) so that every item of the issue
/// text stays on one line (DESIGN §7.2) and a free-text value can never forge a `Replay choices:` line.
func singleLine(_ text: String) -> String {
    var result = ""
    for scalar in text.unicodeScalars {
        switch scalar {
        case "\n": result += "\\n"
        case "\r": result += "\\r"
        case "\u{0B}", "\u{0C}", "\u{85}", "\u{2028}", "\u{2029}":
            result += "\\u{" + String(scalar.value, radix: 16, uppercase: true) + "}"
        default: result.unicodeScalars.append(scalar)
        }
    }
    return result
}

/// Builds the report for any verdict, including `.passed` (used by `expectViolation`).
@MainActor
func makeIssueReport<State, Action>(
    for result: ExplorationResult<State, Action>,
    codec: TraceCodec<Action>?,
    headline: String
) -> IssueReport {
    var attachment: [UInt8]?
    var failure: TraceEncodingFailure?
    if let codec {
        do throws(TraceEncodingFailure) {
            attachment = try result.document(codec: codec).jsonBytes()
        } catch {
            failure = error
        }
    }

    let policy = result.configuration.output.resolved(codecRedactsPayloads: codec?.redactsPayloads ?? false)
    let counterexample = result.counterexample
    let inconclusive = result.inconclusive
    let includeFreeText = policy.includeFreeText == true
    let includeChoices = policy.includeChoices == true

    var lines: [String] = []
    lines.append("StateCheck: \(singleLine(headline))")
    lines.append("Status: \(result.verdict.status.rawValue)")
    lines.append(
        "Seed: \(result.configuration.seed); runs executed: \(result.runsExecuted) of \(result.configuration.runs)"
    )
    if let counterexample {
        lines.append(
            "Failing run: \(counterexample.runIndex) (run seed \(counterexample.runSeed); diagnostic only, it does not reproduce the run)"
        )
    } else if let inconclusive {
        lines.append(
            "Failing run: \(inconclusive.runIndex) (run seed \(inconclusive.runSeed); diagnostic only, it does not reproduce the run)"
        )
    }
    if let counterexample {
        let shrink = counterexample.shrink
        lines.append(
            "Steps: \(counterexample.originalStepCount) -> \(counterexample.steps.count) after shrinking (\(shrink.candidatesTried) candidates tried, stopped by \(shrink.stoppedBy.rawValue))"
        )
    } else if let inconclusive {
        lines.append("Steps: \(inconclusive.steps.count) before the failure")
    }
    if result.isTimingDependent {
        lines.append(
            "Timing dependent: yes (wall-clock time affected this result; a larger observation budget or time limit may change it)"
        )
    } else {
        lines.append("Timing dependent: no")
    }
    if includeFreeText, let message = counterexample?.violations.first?.message {
        lines.append("Message: \(singleLine(message))")
    }
    if includeFreeText, case .notQuiescent(let reason) = result.verdict, let detail = reason.detail {
        lines.append("Detail: \(singleLine(detail))")
    }
    if case .systemError(let error) = result.verdict {
        lines.append("Error type: \(singleLine(error.errorType))")
        if policy.includeErrorDescriptions, let description = error.errorDescription {
            lines.append("Error description: \(singleLine(description))")
        }
    }
    if let counterexample, counterexample.violations.count > 1 {
        let others = counterexample.violations.dropFirst().map { singleLine("\($0.specificationID)") }
        lines.append("Also violated at the same boundary: \(others.joined(separator: ", "))")
    }
    if let counterexample {
        let rejections = counterexample.shrink.rejections
        if rejections["originalNotReproduced", default: 0] > 0 || rejections["originalChanged", default: 0] > 0 {
            lines.append(
                "The original counterexample did not reproduce on a fresh system (or its primary violation changed), so it was not shrunk. Check that the system, its dependencies, the generators and the specification are deterministic."
            )
        }
    }

    // A generator failure cannot be reproduced from a choice sequence (the failing step's values
    // are still uncommitted), so no `Replay choices:` line is shown for it.
    // The explanation contains no choice values, so it is shown regardless of `includeChoices`.
    var isGenerateFailure = false
    if case .systemError(let error) = result.verdict, error.phase == .generate { isGenerateFailure = true }
    if isGenerateFailure {
        lines.append("A generator failure cannot be reproduced from a choice sequence, so no replay choices are shown.")
    } else if includeChoices, let choices = counterexample?.choices ?? inconclusive?.choices {
        if choices.values.count <= replayChoicesLineLimit {
            lines.append("Replay choices: \(String(decoding: choices.jsonBytes(), as: UTF8.self))")
        } else {
            // Three cases: the attachment exists, no codec was passed (so the text suggests passing
            // one), or a codec was passed but encoding failed (so the line only states why the
            // choices are omitted; the attachment-failure line below explains the missing attachment).
            let prefix = "The choice sequence has \(choices.values.count) values (more than \(replayChoicesLineLimit)), so it is not shown here"
            if attachment != nil {
                lines.append(prefix + "; use \"choices\" in the result JSON attachment.")
            } else if failure != nil {
                lines.append(prefix + ".")
            } else {
                lines.append(prefix + "; pass a codec to include \"choices\" in the result JSON.")
            }
        }
    }

    if let failure {
        var text = "The result JSON attachment could not be created (\(failure.code.rawValue)"
        if let index = failure.stepIndex { text += ", step index \(index)" }
        text += ")."
        lines.append(text)
    }

    return IssueReport(comment: lines.joined(separator: "\n"), attachment: attachment, attachmentFailure: failure)
}

/// The first line's text after "StateCheck: " for the default report.
func defaultHeadline<State, Action>(for result: ExplorationResult<State, Action>) -> String {
    switch result.verdict {
    case .violated(let id):
        if let counterexample = result.counterexample {
            return "Specification \"\(id)\" (\(counterexample.kind.rawValue)) was violated."
        }
        return "Specification \"\(id)\" was violated."
    case .notQuiescent(let reason):
        return "A boundary could not be observed (\(reason.code.rawValue))."
    case .systemError(let error):
        var text = "The system under test failed during \(error.phase.rawValue)"
        if let index = error.stepIndex { text += " at step index \(index)" }
        return text + "."
    case .incomplete(let reason):
        return "The exploration stopped before finishing (\(reason.code.rawValue))."
    case .invalidTrace(let reason):
        return "The input could not be replayed (\(reason.code.rawValue))."
    case .passed:
        return "All runs passed."
    }
}

/// "passed", "a violation of \"<id>\"", "notQuiescent (<code>)", ...
func verdictDescription(_ verdict: Verdict) -> String {
    switch verdict {
    case .passed: "passed"
    case .violated(let id): "a violation of \"\(id)\""
    case .notQuiescent(let reason): "notQuiescent (\(reason.code.rawValue))"
    case .systemError(let error): "systemError (\(error.phase.rawValue))"
    case .incomplete(let reason): "incomplete (\(reason.code.rawValue))"
    case .invalidTrace(let reason): "invalidTrace (\(reason.code.rawValue))"
    }
}

func configurationErrorComment(_ error: ConfigurationError) -> String {
    "StateCheck: invalid configuration: \(singleLine("\(error)"))"
}
