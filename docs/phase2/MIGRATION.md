# Adopt StateCheck in a TCA test target

The [runnable search example](../../Examples/TCAAdoption/) takes external search inputs, waits for their finite effects, and checks which results the feature displays. You can keep the production target's TCA dependency and make the shared transition available to its test target.

## 1. Add the dependencies

Use Swift tools-version 6.1 or later in the manifest that declares `traits:`. Use a Swift 6.2 or later toolchain to read StateCheck's own manifest. The adapter accepts TCA `1.26.0..<2.0.0` and has been tested with 1.26.0 and 1.26.2. StateCheck requires macOS 14 or iOS 17 for these targets. TCA itself declares macOS 13 and iOS 16.

Add StateCheck with `traits: [.defaults, "TCA"]` and retain your direct TCA dependency. In SwiftPM, add these entries to the manifest's dependencies and targets.

```swift
dependencies: [
    .package(url: "https://github.com/pointfreeco/swift-composable-architecture", from: "1.26.0"),
    .package(url: "https://github.com/yuta24/swift-statecheck", branch: "main", traits: [.defaults, "TCA"]),
],
targets: [
    // Your existing SearchFeature target depends on ComposableArchitecture.
    .testTarget(name: "SearchFeatureStateCheckTests", dependencies: [
        "SearchFeature",
        .product(name: "ComposableArchitecture", package: "swift-composable-architecture"),
        .product(name: "StateCheckTCA", package: "swift-statecheck"),
        .product(name: "StateCheckCore", package: "swift-statecheck"),
        .product(name: "StateCheckTesting", package: "swift-statecheck"),
    ]),
]
```

The [example manifest](../../Examples/TCAAdoption/Package.swift) opts in through a local path so it tests the checkout it ships with. When using the Xcode 27.2 toolchain, you can run this consumer configuration with `xcrun swift test`. The Xcode 27.2 `xcodebuild` help lists no package-trait option. In an Xcode project, declare the trait in a local Swift package's `Package.swift`, give one of its targets product dependencies on the StateCheck products, and link the test target to that package's product (§9). Direct trait selection in the Xcode GUI remains unverified.

## 2. Share the transition

Keep the feature's State and Action. Move state mutations and decisions about which effect to run from `body` into a synchronous, nonisolated transition. Keep any UI-side actor isolation at the caller. [SearchFeature](../../Examples/TCAAdoption/Sources/SearchFeature/SearchFeature.swift) returns a feature-owned command with the query and injected client. Its production `Reduce` converts the command to a native `Effect` and reuses the same response logic as the trial. The test reducer converts the command to `StoreEffect`.

If the feature target also depends on `StateCheckTCA`, the shared transition can return `StoreEffect` directly. Convert it in the production reducer with `asEffect()`.

```swift
Reduce { state, action in
    transition(&state, action).asEffect()
}
```

In the [migration spike's debug builds](cards/PR-TCA1.md#52-実装時の記録欄), the typed product's static archive grew by about 3 MB (21%) and took about 3 seconds longer to build on each tested TCA version. These measurements are for the spike's two product variants.

### Specify the behavior

The specification checks that the displayed results belong to `appliedQuery`. The example's search index returns a fixed result for each query, so the specification can state the exact expected result. At each boundary the generator offers new queries and a clear action. Only these external inputs go into the search history. The full [test source](../../Examples/TCAAdoption/Tests/SearchFeatureStateCheckTests/SearchFeatureStateCheckTests.swift) also uses `expectViolation(of:)` to catch the variant that appends results. Two completed searches with different queries suffice to expose that bug.

<!-- snippet: tca-search-specification -->
```swift
private let resultsMatchAppliedQuery: SpecificationID = "search.results-match-applied-query"

private let searchSpecification = Specification<SearchFeature.State, SearchFeature.Action> {
    Invariant(resultsMatchAppliedQuery) { state in
        let expectedResults = state.appliedQuery.map { ["\($0)-result"] } ?? []
        return state.results == expectedResults
    }
}

private let searchActions = ActionGenerator<SearchFeature.State, SearchFeature.Action> {
    ActionKind("search-swift", isEnabled: { $0.appliedQuery != "swift" }, action: .searchQueryChanged("swift"))
    ActionKind("search-mac", isEnabled: { $0.appliedQuery != "mac" }, action: .searchQueryChanged("mac"))
    ActionKind("clear", action: .searchQueryChanged(""))
}
```
<!-- /snippet: tca-search-specification -->

## 3. Keep effect bodies finite

The typed `StoreEffect.run` body is `@MainActor @Sendable`. When used via `asEffect()`, its synchronous work also occupies the main actor in production. Put heavy synchronous work behind an async dependency on another actor. The example's [SearchIndex](../../Examples/TCAAdoption/Sources/SearchFeature/SearchClient.swift) illustrates that boundary with a fixed lookup. In the test-only integration, production continues to use native TCA `Effect.run` and the trial uses the typed body.

Await work directly and sequentially inside the body. Keep child tasks, subscriptions, and escaping callbacks out of the body. The trial tracks the body from creation until it returns.

## 4. Route effect responses to internal actions

Classify user inputs separately from responses that effects emit. If an effect resends an external action such as `.searchQueryChanged(query)`, move the response handling to an internal action such as `.searchResponse(query:results:)`. The caller still sends the original external action. The trial rejects an effect delivery classified as external and reports `externalActionFromEffect`. The spike's comparison preserved the same state changes after this split. [T11 spike comparison](cards/PR-TCA1.md#52-実装時の記録欄)

## 5. Handle composition and unobservable effects

The [T11 findings](../../Spikes/Phase2T11Migration/FINDINGS-untested-forms.md) describe the tested cases and limitations.

| Effect or reducer form | Production | Trial |
| --- | --- | --- |
| `.none`, internal `.send`, and finite `.run` | Convert the command or call `asEffect()`. | An internal `.send` is observed on the main queue. A finite `.run` is registered on creation and the boundary waits for the body to finish. |
| `Scope`, `ifLet`, and `forEach` | Build each inner `Reduce` from its shared transition. TCA's `forEach` needs an `IdentifiedAction` case. | Route the child branch in the root transition and map its effect to a parent action. |
| `.merge` and `.concatenate` | Build the native effect inside `.unobserved(.unsupportedEffect) { … }`. | The trial marks the boundary unobservable with `observationBudgetExceeded`. The production branches can change state beyond what the trial observes. |
| `.cancellable(id:)`, `.cancel(id:)`, and `cancelInFlight` | Use the same lazy factory for both the cancellable work and the cancellation command. `.cancel(id:)` cancels on creation, so create it inside the factory. | The boundary is unobservable. The trial leaves the factory unevaluated. |
| Long-lived subscriptions and timers | Build the native effect inside `.unobserved(.longLivedEffect) { … }`. | The boundary is unobservable. |

The T11 spike ran child input through `Scope`, presentation and child input through `ifLet`, and element insertion and input through `forEach`. Dismissal and element removal remain unverified. The rewritten trial transition omits TCA's automatic cancellation when a child or element disappears. If a child action arrives while the child state is nil, TCA's `ifLet` calls `reportIssue`. The spike's rewritten trial runs the parent transition alone.

This excerpt adapts the spike's merge branch to the public API. [Spike source](../../Spikes/Phase2T11Migration/Sources/MigrationTypedProduct/TypedComposedProduct.swift#L144-L148)

```swift
return .unobserved(.unsupportedEffect) {
    .merge(mergeRun(first), mergeRun(second))
}
```

This excerpt adapts the spike's cancellation branches to the public API. [Spike source](../../Spikes/Phase2T11Migration/Sources/MigrationTypedProduct/TypedComposedProduct.swift#L170-L179)

```swift
case .work(let work):
    return .unobserved(.unsupportedEffect) {
        workRun(work).cancellable(id: CancellationFeature.CancelID.work)
    }
case .cancel(let id):
    return .unobserved(.unsupportedEffect) {
        Effect<CancellationFeature.Action>.cancel(id: id)
    }
```

## 6. Isolate dependencies per trial

Build a fresh `StoreSystem` and fresh dependency instances for each call to the factory. In `configureDependencies`, protect synchronous operations with `wrap` and asynchronous ones with `wrapAsync`. After a suspension, call `checkOpen()` before writing state or invoking a callback. The async wrapper also checks the gate on entry and before it returns.

Finish with `declareAllDependenciesWrapped()` once every path uses the gate. Call `declareNoDependencies()` when the feature has no dependency side effects. The adapter relies on the declaration and cannot detect a wrapper you forgot to install.

The Core type `Observation` can shadow the Apple `Observation` module in `@ObservableState` expansion. Put the feature and trial in separate files, as the example does, or selectively import individual Core declarations in the macro's file.

<!-- snippet: tca-trial-factory -->
```swift
@MainActor
private func makeSearchTrial(
    _ variant: SearchFeature.Variant
) -> StoreSystem<SearchFeature.State, SearchFeature.Action> {
    let feature = SearchFeature(variant: variant)
    return StoreSystem(
        initialState: SearchFeature.State(),
        isExternalAction: { $0.isExternal },
        configureDependencies: { dependencies, scope in
            let index = SearchIndex()
            dependencies.searchClient = SearchClient(search: scope.wrapAsync { query, scope in
                let results = await index.results(for: query)
                try scope.checkOpen()
                return results
            })
            scope.declareAllDependenciesWrapped()
        }
    ) { state, action in
        switch feature.transition(&state, action) {
        case .none:
            return .none
        case .search(let request):
            return .run { send in
                if let response = await request.response() { send(response) }
            }
        }
    }
}

@MainActor
struct SearchFeatureStateCheckTests {
    @Test func replacesResultsAfterEachSearch() async {
        await expectNoViolations(
            searchSpecification,
            actions: searchActions,
            configuration: ExplorationConfiguration(observationBudget: ObservationBudget(wallClock: .seconds(10)))
        ) {
            makeSearchTrial(.correct)
        }
    }
}
```
<!-- /snippet: tca-trial-factory -->

## 7. Read the diagnostics

Use `.full` output while diagnosing a failure. `.redacted` omits `detail`.

| Result | What to check | Source |
| --- | --- | --- |
| `notQuiescent(observationBudgetExceeded)` with `detail` | Look for `unsupportedEffect`, `unattributedEffect`, `longLivedEffect`, `cancellationUnconfirmed`, `externalActionFromEffect`, `invalidEffectSender`, `synchronousEffectOffMainQueue`, or unfinished effect IDs. | [Effect tracking](../../Sources/StateCheckTCA/EffectTracker.swift) |
| `systemError(phase: .send)` with `NonExternalActionError` | The generator or replay sent an action that the external-action predicate excludes. | [Trial store](../../Sources/StateCheckTCA/StoreSystem.swift) |
| `incomplete(isolationNotConfirmed)` | Check for `effectBodiesUnfinished`, `effectSenderOutlivedBody`, `dependencyOutsideGate`, or `dependenciesUndeclared`. | [Trial store](../../Sources/StateCheckTCA/StoreSystem.swift), [dependency scope](../../Sources/StateCheckTCA/StoreDependencyScope.swift) |
| `StoreDependencyError.trialClosed`, `StoreSystemError.deliveryClosed` or `.tornDown` | Code used a dependency, sent an action, or read trial state after the corresponding gate closed. | [Phase 2 design](DESIGN.md#33-試行の終了とキャンセル) |

## 8. Observation budget and parallel execution

The default observation budget is two seconds of wall-clock time, including time waiting for MainActor. A busy runner can report `notQuiescent(observationBudgetExceeded)` with `isTimingDependent == true` (`timingDependent` in JSON). When effect bodies are still pending, adapter detail takes the form `effectBodiesPending, unfinishedEffectIDs=[…]`. A specific adapter diagnosis can replace `effectBodiesPending`. Core can produce this reason without detail, and redacted output also omits it.

Pass `ExplorationConfiguration(observationBudget: ObservationBudget(wallClock: .seconds(10)))` as `configuration:` to `expectNoViolations`, `expectViolation`, or `explore`, as in the factory example. To replay a saved trace, pass the same budget as `replay(..., observationBudget:)`. An unobservable boundary can wait for the full budget, and teardown has a separate, fixed two-second limit for confirming isolation.

With Swift 6.4.2, `swift test` runs Swift Testing tests in parallel and XCTest tests serially by default. `--parallel` enables parallel execution for both frameworks, and `--no-parallel` runs both serially. The CLI help lists `--no-parallel` as the default, while Swift Testing uses its own parallel default when neither flag is passed.

For Thread Sanitizer or a busy CI runner, run `swift test --no-parallel`. In the PR-TCA2 TSan measurements, tests exceeded the observation budget with the default Swift Testing scheduling and passed when run serially. TSan reported zero races in those runs. [PR-TCA2 measurements](cards/PR-TCA2.md#52-実装時の記録欄)

Swift Testing's `@Suite(.serialized)` applies within that suite, and other suites can still run concurrently. To avoid sharing MainActor with unrelated tests, run the StateCheck tests in a separate process. For example, put them in their own test target and select that target in a dedicated invocation.

Diagnostics such as `unsupportedEffect`, `longLivedEffect`, and `externalActionFromEffect` require the migration steps above. During adoption, use a short or zero budget to isolate known unsupported branches.

## 9. Verified configurations

TCA 1.26.0 and 1.26.2 both build and pass the example's two tests on macOS 27.2.1 (arm64) with Xcode 27.2 and Swift 6.4.2. The macOS target triple is `arm64-apple-macosx14.0` (deployment target macOS 14). With the iPhoneSimulator 27.2 SDK, both versions build using `--triple arm64-apple-ios-simulator`. This keeps each dependency's own deployment target and produces example tests for `arm64-apple-ios17.0-simulator`. Passing the versioned triple directly leads to an availability error in PerceptionCore's `SwiftUI/Bindable.swift`. The iOS verification here covers compilation.

Temporary Xcode 27.2 projects resolved StateCheck from a local Git snapshot (a `file://` URL) tagged `0.0.1` and passed `xcodebuild test` on macOS and on an iPhone 18 Pro Simulator running iOS 27.2, with TCA 1.26.0 and 1.26.2. A project whose test target links `StateCheckCore` and `StateCheckTesting` as its only StateCheck products needs no trait. For the adapter, a local Swift package declares `traits: [.defaults, "TCA"]` in its `Package.swift`, and one of its targets depends on `StateCheckCore`, `StateCheckTesting`, and `StateCheckTCA`. The project's test target links that package's product, and the tests import `StateCheckTCA` directly, without a re-export. Selecting the trait in Xcode's package dependency UI was not tested.

In the macOS project that uses the local Swift package, with TCA 1.26.2 and a shared scheme whose test target is parallelizable, two Swift Testing tests ran in parallel by default. With `xcodebuild test -parallel-testing-enabled NO`, they ran serially.

For either lockfile, the checkout root must be named `swift-statecheck` because SwiftPM uses that directory name as the local dependency's identity. Run the example from that directory using its checked-in lockfile.

```sh
xcrun swift test --package-path Examples/TCAAdoption --only-use-versions-from-resolved-file
```

The example's default lockfile pins TCA 1.26.2. For 1.26.0, copy `Examples/TCAAdoption/Pins/1.26.0/Package.resolved` to `Examples/TCAAdoption/Package.resolved` in a separate copy of the checkout, then run the same command.
