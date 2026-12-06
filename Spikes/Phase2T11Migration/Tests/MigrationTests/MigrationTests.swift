import ComposableArchitecture
import MigrationBaseline
import MigrationFeature
import MigrationNativeProduct
import MigrationTypedProduct
import StateCheckTCA
import Testing

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct MigrationTests {
    @Test(arguments: [SearchFeature.Mode.buggyStaleResponse, .guarded])
    func searchPreservesStaleResponseSemantics(_ mode: SearchFeature.Mode) async {
        let baselineRequests = ControlledRequests()
        let baseline = Store(initialState: BaselineSearchFeature.State()) {
            BaselineSearchFeature(mode: mode == .guarded ? .guarded : .buggyStaleResponse)
        } withDependencies: {
            $0.searchClient = baselineRequests.client
        }
        let original = await driveSearch(baseline, queryChanged: BaselineSearchFeature.Action.searchQueryChanged,
                                         requests: baselineRequests, inspect: snapshotBaseline)

        let nativeRequests = ControlledRequests()
        let native = Store(initialState: SearchFeature.State()) {
            nativeSearch(SearchFeature(mode: mode))
        } withDependencies: {
            $0.searchClient = nativeRequests.client
        }
        let nativeSnapshots = await driveSearch(native, queryChanged: SearchFeature.Action.searchQueryChanged,
                                                requests: nativeRequests, inspect: snapshot)

        let typedRequests = ControlledRequests()
        let product = Store(initialState: SearchFeature.State()) {
            typedSearch(SearchFeature(mode: mode))
        } withDependencies: {
            $0.searchClient = typedRequests.client
        }
        let productSnapshots = await driveSearch(product, queryChanged: SearchFeature.Action.searchQueryChanged,
                                                 requests: typedRequests, inspect: snapshot)

        let trialRequests = ControlledRequests()
        let scope = DependencyScope()
        let gate = TrialGate()
        let trial = Store(initialState: SearchFeature.State()) {
            trialReducer(transition: { state, action in
                typedTransition(SearchFeature(mode: mode), &state, action)
            }, isExternal: \.isExternal, gate: gate)
        } withDependencies: {
            $0.searchClient.search = scope.wrapAsync { query in
                MainActor.preconditionIsolated()
                return await trialRequests.search(query)
            }
        }
        let trialSnapshots = await driveSearch(trial, queryChanged: SearchFeature.Action.searchQueryChanged,
                                               requests: trialRequests, inspect: snapshot, gate: gate)

        #expect(nativeSnapshots == original)
        #expect(productSnapshots == original)
        #expect(trialSnapshots == original)
        #expect(original.map(\.appliedQuery) == [nil, "B", mode == .guarded ? "B" : "A", nil])
        #expect(gate.events == ["register 0", "start 0", "register 1", "start 1",
                                "send 1", "end 1", "send 0", "end 0"])
        #expect(gate.pending.isEmpty)
        print("T11 search \(mode): original/native/typed/trial = \(original), trial = \(gate.events)")
    }

    @Test func cancellationRemainsNativeAndIsUnobservedInTrial() async {
        let baselineRequests = ControlledRequests()
        let baseline = Store(initialState: BaselineSearchFeature.State()) {
            BaselineSearchFeature(mode: .cancelInFlight)
        } withDependencies: {
            $0.searchClient = baselineRequests.client
        }
        let original = await driveSearch(baseline, queryChanged: BaselineSearchFeature.Action.searchQueryChanged,
                                         requests: baselineRequests, inspect: snapshotBaseline)
        #expect(await baselineRequests.finishes == ["B:false", "A:true"])

        let nativeRequests = ControlledRequests()
        let native = Store(initialState: SearchFeature.State()) {
            nativeSearch(SearchFeature(mode: .cancelInFlight))
        } withDependencies: {
            $0.searchClient = nativeRequests.client
        }
        let nativeSnapshots = await driveSearch(native, queryChanged: SearchFeature.Action.searchQueryChanged,
                                                requests: nativeRequests, inspect: snapshot)
        #expect(await nativeRequests.finishes == ["B:false", "A:true"])
        #expect(nativeSnapshots == original)

        let builds = LockIsolated(0)
        let typedRequests = ControlledRequests()
        let feature = SearchFeature(mode: .cancelInFlight)
        let product = Store(initialState: SearchFeature.State()) {
            Reduce { state, action in
                typedTransition(feature, &state, action) { request in
                    builds.withValue { $0 += 1 }
                    return typedCancellableSearch(request)
                }.asEffect()
            }
        } withDependencies: {
            $0.searchClient = typedRequests.client
        }
        let productSnapshots = await driveSearch(product, queryChanged: SearchFeature.Action.searchQueryChanged,
                                                 requests: typedRequests, inspect: snapshot)
        #expect(await typedRequests.finishes == ["B:false", "A:true"])
        #expect(productSnapshots == original)
        #expect(original.map(\.appliedQuery) == [nil, "B", "B", nil])
        #expect(builds.value == 2)

        let trialRequests = ControlledRequests()
        let gate = TrialGate()
        let trial = Store(initialState: SearchFeature.State()) {
            trialReducer(transition: { state, action in
                typedTransition(feature, &state, action) { request in
                    builds.withValue { $0 += 1 }
                    return typedCancellableSearch(request)
                }
            }, isExternal: \.isExternal, gate: gate)
        } withDependencies: {
            $0.searchClient = trialRequests.client
        }
        await trial.send(.searchQueryChanged("A")).finish()
        #expect(trial.state.status == "searching")
        #expect(await trialRequests.starts.isEmpty)
        #expect(builds.value == 2)
        #expect(gate.diagnostic == .unsupportedEffect)
        #expect(gate.events == ["unobserved"])
        #expect(gate.pending.isEmpty)
        print("T11 cancellation: native/typed B:false, A:true; builds product=2 trial=0; trial=unsupportedEffect")
    }

    @Test func scopePreservesChildFirstOrderAndInternalRouting() async {
        let product = Store(initialState: ParentFeature.State()) { ScopedProduct() }
        let gate = TrialGate()
        let trial = Store(initialState: ParentFeature.State()) {
            trialReducer(transition: scopedTrialTransition, isExternal: {
                switch $0 {
                case .child(.response): return false
                case .child(.start), .checkpoint: return true
                }
            }, gate: gate)
        }

        let productTask = product.send(.child(.start))
        let trialTask = trial.send(.child(.start))
        #expect(gate.events == ["register 0"])
        #expect(gate.pending == [0])
        product.send(.checkpoint)
        trial.send(.checkpoint)
        await productTask.finish()
        await trialTask.finish()

        let expected = ["parent start, child steps=1", "parent checkpoint", "parent response, child steps=2"]
        #expect(product.state.events == expected)
        #expect(trial.state.events == expected)
        #expect(product.state.child.steps == 2)
        #expect(trial.state.child.steps == 2)
        #expect(gate.events == ["register 0", "start 0", "send 0", "end 0"])
        #expect(gate.pending.isEmpty)
        print("T11 Scope: \(trial.state.events), trial = \(gate.events)")
    }

    @Test func ordinaryAsyncKeyHopsToMainActorAndRejectsUseAfterClosure() async throws {
        let scope = DependencyScope()
        let worker = ResultWorker()
        var dependencies = DependencyValues()
        dependencies.searchClient.search = scope.wrapAsync { query in
            MainActor.preconditionIsolated()
            return await worker.results(for: query)
        }
        let key = dependencies.searchClient.search
        let value = try await Task.detached { try await key("a") }.value
        #expect(value == ["A-result"])
        #expect(await worker.count == 1)
        scope.close()
        await #expect(throws: DependencyScope.Closed.trialClosed) {
            try await Task.detached { try await key("b") }.value
        }
        #expect(await worker.count == 1)
        print("T11 dependency: ordinary @Sendable async key -> MainActor -> worker actor, closed call rejected")
    }

    private func driveSearch<State, Action>(
        _ store: Store<State, Action>,
        queryChanged: (String) -> Action,
        requests: ControlledRequests,
        inspect: (Store<State, Action>) -> Snapshot,
        gate: TrialGate? = nil
    ) async -> [Snapshot] {
        let a = store.send(queryChanged("A"))
        if let gate { #expect(gate.events == ["register 0"]) }
        await requests.waitUntilStarted("A")
        let b = store.send(queryChanged("B"))
        if let gate { #expect(gate.pending == [0, 1]) }
        let before = inspect(store)
        await requests.release("B")
        await b.finish()
        let afterB = inspect(store)
        await requests.release("A")
        await a.finish()
        let afterA = inspect(store)
        await store.send(queryChanged("")).finish()
        return [before, afterB, afterA, inspect(store)]
    }

    private struct Snapshot: Equatable {
        let query: String
        let status: String
        let appliedQuery: String?
        let results: [String]
    }

    private func snapshot(_ store: Store<SearchFeature.State, SearchFeature.Action>) -> Snapshot {
        let state = store.state
        return Snapshot(query: state.query, status: state.status, appliedQuery: state.appliedQuery, results: state.results)
    }

    private func snapshotBaseline(_ store: Store<BaselineSearchFeature.State, BaselineSearchFeature.Action>) -> Snapshot {
        let state = store.state
        return Snapshot(query: state.query, status: state.status, appliedQuery: state.appliedQuery, results: state.results)
    }
}

private actor ControlledRequests {
    private(set) var starts: [String] = []
    private(set) var finishes: [String] = []
    private var pending: [String: CheckedContinuation<Void, Never>] = [:]
    private var notifications: [String: CheckedContinuation<Void, Never>] = [:]
    private var released: Set<String> = []

    nonisolated var client: SearchClient { SearchClient { query in await self.search(query) } }

    func search(_ query: String) async -> [String] {
        starts.append(query)
        notifications.removeValue(forKey: query)?.resume()
        if !released.contains(query) {
            await withCheckedContinuation { pending[query] = $0 }
        }
        finishes.append("\(query):\(Task.isCancelled)")
        return ["\(query)-result"]
    }

    func waitUntilStarted(_ query: String) async {
        if !starts.contains(query) {
            await withCheckedContinuation { notifications[query] = $0 }
        }
    }

    func release(_ query: String) {
        released.insert(query)
        pending.removeValue(forKey: query)?.resume()
    }
}

private actor ResultWorker {
    private(set) var count = 0

    func results(for query: String) -> [String] {
        count += 1
        return ["\(query.uppercased())-result"]
    }
}
