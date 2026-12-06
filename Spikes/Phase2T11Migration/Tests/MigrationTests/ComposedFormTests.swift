import ComposableArchitecture
import MigrationBaseline
import MigrationFeature
import MigrationNativeProduct
import MigrationTypedProduct
import StateCheckTCA
import Testing

/// T11 で未検証だった 4 形（`ifLet` / `forEach` / `.merge` / 明示的な `.cancel(id:)`）について、
/// 従来の reducer、ネイティブ製品、型付き製品の状態を比べ、試行側で生成時登録・送信・終了を
/// 追えるかを記録する。
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct ComposedFormTests {
    // MARK: - (a) ifLet

    @Test func ifLetKeepsChildFirstOrderAndTracksTheChildEffect() async {
        let baseline = Store(initialState: BaselineIfLetFeature.State()) { BaselineIfLetFeature() }
        let native = Store(initialState: IfLetFeature.State()) { NativeIfLetProduct() }
        let typed = Store(initialState: IfLetFeature.State()) { TypedIfLetProduct() }
        let gate = TrialGate()
        let trial = Store(initialState: IfLetFeature.State()) {
            trialReducer(transition: ifLetTrialTransition, isExternal: \.isExternal, gate: gate)
        }

        await baseline.send(.toggle).finish()
        await baseline.send(.child(.start)).finish()
        await native.send(.toggle).finish()
        await native.send(.child(.start)).finish()
        await typed.send(.toggle).finish()
        await typed.send(.child(.start)).finish()
        await trial.send(.toggle).finish()
        await trial.send(.child(.start)).finish()

        let expected = ifLetSnapshot(baseline)
        #expect(ifLetSnapshot(native) == expected)
        #expect(ifLetSnapshot(typed) == expected)
        #expect(ifLetSnapshot(trial) == expected)
        #expect(expected.childSteps == 2)
        #expect(expected.events == [
            "parent present", "parent start, child steps=1", "parent response, child steps=2",
        ])
        #expect(gate.events == ["register 0", "start 0", "send 0", "end 0"])
        #expect(gate.pending.isEmpty)
    }

    // MARK: - (b) forEach

    @Test func forEachTracksEachElementEffect() async {
        let baseline = Store(initialState: BaselineRowListFeature.State()) { BaselineRowListFeature() }
        let native = Store(initialState: RowListFeature.State()) { NativeRowListProduct() }
        let typed = Store(initialState: RowListFeature.State()) { TypedRowListProduct() }
        let gate = TrialGate()
        let trial = Store(initialState: RowListFeature.State()) {
            trialReducer(transition: rowListTrialTransition, isExternal: \.isExternal, gate: gate)
        }

        for id in 0..<2 {
            await baseline.send(.add(id: id)).finish()
            await native.send(.add(id: id)).finish()
            await typed.send(.add(id: id)).finish()
            await trial.send(.add(id: id)).finish()
        }
        await baseline.send(.rows(.element(id: 0, action: .start))).finish()
        await baseline.send(.checkpoint).finish()
        await baseline.send(.rows(.element(id: 1, action: .start))).finish()
        await native.send(.rows(.element(id: 0, action: .start))).finish()
        await native.send(.checkpoint).finish()
        await native.send(.rows(.element(id: 1, action: .start))).finish()
        await typed.send(.rows(.element(id: 0, action: .start))).finish()
        await typed.send(.checkpoint).finish()
        await typed.send(.rows(.element(id: 1, action: .start))).finish()
        await trial.send(.rows(.element(id: 0, action: .start))).finish()
        await trial.send(.checkpoint).finish()
        await trial.send(.rows(.element(id: 1, action: .start))).finish()

        let expected = rowListSnapshot(baseline)
        #expect(rowListSnapshot(native) == expected)
        #expect(rowListSnapshot(typed) == expected)
        #expect(rowListSnapshot(trial) == expected)
        #expect(expected.steps == [0: 2, 1: 2])
        #expect(expected.events == [
            "parent row 0 start, steps=1", "parent row 0 response, steps=2", "parent checkpoint",
            "parent row 1 start, steps=1", "parent row 1 response, steps=2",
        ])
        #expect(gate.events == [
            "register 0", "start 0", "send 0", "end 0",
            "register 1", "start 1", "send 1", "end 1",
        ])
        #expect(gate.pending.isEmpty)
    }

    // MARK: - (c) .merge

    @Test func mergeRunsInBothProductsButIsUnobservedInTheTrial() async {
        let baselineRequests = GatedSearch()
        let baseline = Store(initialState: BaselineMergeFeature.State()) {
            BaselineMergeFeature()
        } withDependencies: {
            $0.searchClient = baselineRequests.client
        }

        let nativeRequests = GatedSearch()
        let native = Store(initialState: MergeFeature.State()) {
            nativeMerge(MergeFeature())
        } withDependencies: {
            $0.searchClient = nativeRequests.client
        }

        let typedRequests = GatedSearch()
        let typed = Store(initialState: MergeFeature.State()) {
            typedMerge(MergeFeature())
        } withDependencies: {
            $0.searchClient = typedRequests.client
        }

        let trialRequests = GatedSearch()
        let gate = TrialGate()
        let trial = Store(initialState: MergeFeature.State()) {
            trialReducer(
                transition: { state, action in typedMergeTransition(MergeFeature(), &state, action) },
                isExternal: \.isExternal,
                gate: gate
            )
        } withDependencies: {
            $0.searchClient = trialRequests.client
        }

        let baselineStart = baseline.send(.start)
        await baselineRequests.waitUntilStarted("A")
        await baselineRequests.waitUntilStarted("B")
        await baselineRequests.releaseAll(["A", "B"])
        await baselineStart.finish()

        let nativeStart = native.send(.start)
        await nativeRequests.waitUntilStarted("A")
        await nativeRequests.waitUntilStarted("B")
        await nativeRequests.releaseAll(["A", "B"])
        await nativeStart.finish()

        let typedStart = typed.send(.start)
        await typedRequests.waitUntilStarted("A")
        await typedRequests.waitUntilStarted("B")
        await typedRequests.releaseAll(["A", "B"])
        await typedStart.finish()

        let expected = mergeSnapshot(baseline)
        #expect(mergeSnapshot(native) == expected)
        #expect(mergeSnapshot(typed) == expected)
        #expect(expected.applied == ["A:A-result", "B:B-result"])

        await trial.send(.start).finish()
        #expect(gate.diagnostic == .unsupportedEffect)
        #expect(gate.events == ["unobserved"])
        #expect(gate.pending.isEmpty)
        #expect(await trialRequests.starts.isEmpty)
        #expect(mergeSnapshot(trial).applied.isEmpty)
        #expect(mergeSnapshot(trial) != expected)
    }

    // MARK: - (d) 明示的な .cancel(id:)

    @Test func explicitCancelRunsInBothProductsButIsUnobservedInTheTrial() async {
        let baselineRequests = GatedSearch()
        let baseline = Store(initialState: BaselineCancellationFeature.State()) {
            BaselineCancellationFeature()
        } withDependencies: {
            $0.searchClient = baselineRequests.client
        }

        let nativeRequests = GatedSearch()
        let native = Store(initialState: CancellationFeature.State()) {
            nativeCancellation(CancellationFeature())
        } withDependencies: {
            $0.searchClient = nativeRequests.client
        }

        let typedRequests = GatedSearch()
        let typed = Store(initialState: CancellationFeature.State()) {
            typedCancellation(CancellationFeature())
        } withDependencies: {
            $0.searchClient = typedRequests.client
        }

        let trialRequests = GatedSearch()
        let gate = TrialGate()
        let trial = Store(initialState: CancellationFeature.State()) {
            trialReducer(
                transition: { state, action in typedCancellationTransition(CancellationFeature(), &state, action) },
                isExternal: \.isExternal,
                gate: gate
            )
        } withDependencies: {
            $0.searchClient = trialRequests.client
        }

        let baselineStart = baseline.send(.start)
        await baselineRequests.waitUntilStarted("A")
        await baseline.send(.cancel).finish()
        await baselineRequests.releaseAll(["A"])
        await baselineStart.finish()

        let nativeStart = native.send(.start)
        await nativeRequests.waitUntilStarted("A")
        await native.send(.cancel).finish()
        await nativeRequests.releaseAll(["A"])
        await nativeStart.finish()

        let typedStart = typed.send(.start)
        await typedRequests.waitUntilStarted("A")
        await typed.send(.cancel).finish()
        await typedRequests.releaseAll(["A"])
        await typedStart.finish()

        #expect(await baselineRequests.finishes == ["A:true"])
        #expect(await nativeRequests.finishes == ["A:true"])
        #expect(await typedRequests.finishes == ["A:true"])
        let expected = cancellationSnapshot(baseline)
        #expect(cancellationSnapshot(native) == expected)
        #expect(cancellationSnapshot(typed) == expected)
        #expect(expected.applied.isEmpty)
        #expect(expected.status == "cancelled")

        await trial.send(.start).finish()
        await trial.send(.cancel).finish()
        #expect(await trialRequests.starts.isEmpty)
        #expect(cancellationSnapshot(trial) == expected)
        #expect(gate.diagnostic == .unsupportedEffect)
        #expect(gate.events == ["unobserved", "unobserved"])
        #expect(gate.pending.isEmpty)
    }

    // MARK: - Snapshots

    private struct IfLetSnapshot: Equatable {
        let childSteps: Int?
        let events: [String]
    }

    private func ifLetSnapshot(_ store: Store<IfLetFeature.State, IfLetFeature.Action>) -> IfLetSnapshot {
        IfLetSnapshot(childSteps: store.state.child?.steps, events: store.state.events)
    }

    private func ifLetSnapshot(
        _ store: Store<BaselineIfLetFeature.State, BaselineIfLetFeature.Action>
    ) -> IfLetSnapshot {
        IfLetSnapshot(childSteps: store.state.child?.steps, events: store.state.events)
    }

    private struct RowListSnapshot: Equatable {
        let steps: [Int: Int]
        let events: [String]
    }

    private func rowListSnapshot(_ store: Store<RowListFeature.State, RowListFeature.Action>) -> RowListSnapshot {
        RowListSnapshot(
            steps: Dictionary(store.state.rows.map { ($0.id, $0.steps) }, uniquingKeysWith: { $1 }),
            events: store.state.events
        )
    }

    private func rowListSnapshot(
        _ store: Store<BaselineRowListFeature.State, BaselineRowListFeature.Action>
    ) -> RowListSnapshot {
        RowListSnapshot(
            steps: Dictionary(store.state.rows.map { ($0.id, $0.steps) }, uniquingKeysWith: { $1 }),
            events: store.state.events
        )
    }

    private struct MergeSnapshot: Equatable {
        let applied: [String]
        let status: String
    }

    private func mergeSnapshot(_ store: Store<MergeFeature.State, MergeFeature.Action>) -> MergeSnapshot {
        MergeSnapshot(applied: store.state.applied.sorted(), status: store.state.status)
    }

    private func mergeSnapshot(
        _ store: Store<BaselineMergeFeature.State, BaselineMergeFeature.Action>
    ) -> MergeSnapshot {
        MergeSnapshot(applied: store.state.applied.sorted(), status: store.state.status)
    }

    private struct CancellationSnapshot: Equatable {
        let status: String
        let applied: [String]
    }

    private func cancellationSnapshot(
        _ store: Store<CancellationFeature.State, CancellationFeature.Action>
    ) -> CancellationSnapshot {
        CancellationSnapshot(status: store.state.status, applied: store.state.applied.sorted())
    }

    private func cancellationSnapshot(
        _ store: Store<BaselineCancellationFeature.State, BaselineCancellationFeature.Action>
    ) -> CancellationSnapshot {
        CancellationSnapshot(status: store.state.status, applied: store.state.applied.sorted())
    }
}

/// 検索を 1 件ずつ止めて解放できるクライアント。2 本が同時に走ることを確かめる。
private actor GatedSearch {
    private(set) var starts: [String] = []
    private(set) var finishes: [String] = []
    private var pending: [String: CheckedContinuation<Void, Never>] = [:]
    private var notifications: [String: CheckedContinuation<Void, Never>] = [:]
    private var released: Set<String> = []

    nonisolated var client: SearchClient {
        SearchClient { query in await self.search(query) }
    }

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

    func releaseAll(_ queries: [String]) {
        for query in queries {
            released.insert(query)
            pending.removeValue(forKey: query)?.resume()
        }
    }
}
