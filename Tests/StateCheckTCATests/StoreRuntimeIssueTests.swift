#if TCA
import ComposableArchitecture
import os
import Testing

@Suite
@MainActor
struct StoreRuntimeIssueTests {
    enum Operation: String, CaseIterable, Sendable {
        case cancel
        case release
    }

    @Test(arguments: Operation.allCases, [false, true])
    func gatedEffectReportsNoIssue(_ operation: Operation, afterStart: Bool) async throws {
        let reporter = RecordingReporter()
        try await withIssueReporters([reporter]) {
            let probe = EffectProbe()
            var store: Store<Int, ProbeAction>? = makeStore(probe)
            weak let weakStore = store
            let task = try #require(store?.send(.start))

            // Wait for the actual start and finish events to keep their order deterministic.
            // A timeout race would still have to join finish(), which waits for the effect to exit.
            if afterStart {
                await probe.waitUntilStarted()
                #expect(probe.events == ["started(cancelled=false)"], "events: \(probe.events)")
            } else {
                #expect(probe.events.isEmpty, "events: \(probe.events)")
            }
            print("T14 \(operation.rawValue) afterStart=\(afterStart) before: \(probe.events), issues=\(reporter.messages.count)")

            switch operation {
            case .cancel:
                task.cancel()
                #expect(task.isCancelled)
                #expect(weakStore != nil)
            case .release:
                #expect(!task.isCancelled)
                store = nil
                #expect(weakStore == nil)
                #expect(!task.isCancelled)
            }
            print("T14 \(operation.rawValue) afterStart=\(afterStart) after: \(probe.events), storeAlive=\(weakStore != nil), handleCancelled=\(task.isCancelled), issues=\(reporter.messages.count)")

            // Releasing this gate lets user code continue even after Task cancellation.
            probe.openGate()
            await task.finish()
            // On release, RootCore deinitializes effectCancellables. Its AnyCancellable
            // cancels the .run task even though the StoreTask handle stays uncancelled.
            // TCA 1.26.0: Core.swift:59,194–196. TCA 1.26.2: Core.swift:59,194–196.
            #expect(probe.events == [
                "started(cancelled=\(!afterStart))",
                "resumed(cancelled=true)",
                "ended",
            ], "events: \(probe.events)")
            if operation == .cancel {
                #expect(weakStore != nil)
                store = nil
            }
            #expect(weakStore == nil)
            print("T14 \(operation.rawValue) afterStart=\(afterStart) cleanup: \(probe.events), storeAlive=\(weakStore != nil), issues=\(reporter.messages.count)")
        }
        #expect(reporter.messages.isEmpty, "issues: \(reporter.messages)")
    }

    @Test func gatedEffectDeliversResponseWithLiveStore() async {
        let reporter = RecordingReporter()
        await withIssueReporters([reporter]) {
            let probe = EffectProbe()
            let store = makeStore(probe)
            let task = store.send(.start)

            await probe.waitUntilStarted()
            #expect(probe.events == ["started(cancelled=false)"], "events: \(probe.events)")
            probe.openGate()
            await task.finish()
            withExtendedLifetime(store) {}

            #expect(probe.events == [
                "started(cancelled=false)",
                "resumed(cancelled=false)",
                "response delivered",
                "ended",
            ], "events: \(probe.events)")
        }
        #expect(reporter.messages.isEmpty, "issues: \(reporter.messages)")
    }

    @Test func reporterCapturesUnhandledRunError() async throws {
        let reporter = RecordingReporter()
        await withIssueReporters([reporter]) {
            let store = makeStore(EffectProbe())
            await store.send(.fail).finish()
            withExtendedLifetime(store) {}
        }

        #expect(reporter.messages.count == 1, "issues: \(reporter.messages)")
        let message = try #require(reporter.messages.first)
        #expect(message.contains("threw an unhandled error"))
        #expect(message.contains("t14UnhandledControl"))
        print("T14 positive control (\(reporter.messages.count) issue): \(message)")
    }

    private func makeStore(_ probe: EffectProbe) -> Store<Int, ProbeAction> {
        Store(initialState: 0) {
            Reduce { _, action in
                switch action {
                case .start:
                    return .run { send in
                        await probe.run(send)
                    }
                case .response:
                    MainActor.assumeIsolated { probe.events.append("response delivered") }
                    return .none
                case .fail:
                    return .run { _ in throw PositiveControl.t14UnhandledControl }
                }
            }
        }
    }
}

private enum ProbeAction: Sendable {
    case start
    case response
    case fail
}

private enum PositiveControl: Error {
    case t14UnhandledControl
}

@MainActor
private final class EffectProbe {
    private let started = AsyncStream<Void>.makeStream()
    private var gate: CheckedContinuation<Void, Never>?
    private var isOpen = false
    var events: [String] = []

    func waitUntilStarted() async {
        var iterator = started.stream.makeAsyncIterator()
        _ = await iterator.next()
    }

    func run(_ send: Send<ProbeAction>) async {
        events.append("started(cancelled=\(Task.isCancelled))")
        started.continuation.yield(())
        started.continuation.finish()
        if !isOpen {
            await withCheckedContinuation { gate = $0 }
        }
        events.append("resumed(cancelled=\(Task.isCancelled))")
        send(.response)
        events.append("ended")
    }

    func openGate() {
        isOpen = true
        gate?.resume()
        gate = nil
    }
}

private struct RecordingReporter: IssueReporter {
    private let storage = OSAllocatedUnfairLock(initialState: [String]())

    var messages: [String] { storage.withLock { $0 } }

    func reportIssue(
        _ message: @autoclosure () -> String?,
        severity: IssueSeverity,
        fileID: StaticString,
        filePath: StaticString,
        line: UInt,
        column: UInt
    ) {
        let text = message() ?? ""
        storage.withLock { $0.append(text) }
    }
}
#endif
