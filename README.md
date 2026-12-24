# StateCheck

Deterministic behavioral testing for Swift.

StateCheck is stateful, property-based testing: you write a specification (invariants and contracts), and StateCheck explores random sequences of actions from a seed. When it finds a violation, it shrinks it to a short counterexample. The Core library depends on neither Swift Testing nor TCA.

## Status

The API is 0.x and may change. The opt-in TCA adapter supports trials with synchronous transitions and finite effects. The Simulation Runtime for controlling asynchronous effects is planned for Phase 3.

## Requirements

- Swift tools-version 6.2 or later, built in the Swift 6 language mode.
- Toolchain verified so far: Swift 6.4.2 from Xcode 27.2.
- Minimum OS versions (declared in `Package.swift`): macOS 14, iOS 17, tvOS 17, watchOS 10, visionOS 1. Builds targeting macOS 14 and iOS 17 are verified, and the tests pass on an iOS 26.2 simulator with an iOS 17 deployment target; running on macOS 14 or iOS 17 themselves, and on tvOS, watchOS and visionOS, is not yet tested.
- The TCA trait accepts TCA `1.26.0..<2.0.0`. Verified with TCA 1.26.0 and 1.26.2. Use tools-version 6.1 or later in the consumer manifest that declares `traits:` and a Swift 6.2 or later toolchain to read StateCheck's manifest. StateCheck's macOS 14 and iOS 17 deployment floors apply to the adapter. TCA itself declares macOS 13 and iOS 16.
- Linux: Core and Testing are included in CI on a best-effort basis.

## Installation

Add the package and the products to your test target. `StateCheckCore` is the library itself and does not depend on a test framework; `StateCheckTesting` provides helpers for Swift Testing.

```swift
// Package.swift
dependencies: [
    .package(url: "https://github.com/yuta24/swift-statecheck", branch: "main"),
],
targets: [
    .testTarget(
        name: "MyAppTests",
        dependencies: [
            "MyApp",
            .product(name: "StateCheckCore", package: "swift-statecheck"),
            .product(name: "StateCheckTesting", package: "swift-statecheck"),
        ]
    ),
]
```

### TCA trait

Enable the `TCA` trait on the package dependency and add the `StateCheckTCA` product to your test target. Keep `StateCheckCore` and `StateCheckTesting` if you import them directly. For a Core-only project, omit the trait and the adapter product.

```swift
.package(url: "https://github.com/yuta24/swift-statecheck", branch: "main", traits: [.defaults, "TCA"])
.product(name: "StateCheckTCA", package: "swift-statecheck")
```

When using a published release that includes the adapter, substitute its version for `<StateCheck release version>`. Declare the version at the top level of `Package.swift` and add the package entry to `dependencies`.

```swift
let stateCheckVersion: Version = "<StateCheck release version>"

.package(url: "https://github.com/yuta24/swift-statecheck",
         from: stateCheckVersion,
         traits: [.defaults, "TCA"])
```

Use a fresh `StoreSystem` in each trial factory. Give it an `@ObservableState` value, an external-action predicate, dependency configuration, and a shared reducer that returns `StoreEffect`. If the reducer has no dependency side effects, call `scope.declareNoDependencies()` in `configureDependencies`. Otherwise, create trial-local dependencies, wrap each operation with `wrap` or `wrapAsync`, and declare `scope.declareAllDependenciesWrapped()` once every path is covered. In an async operation, call `scope.checkOpen()` after suspension before writing state or invoking a callback.

For a SwiftPM consumer using Xcode 27.2, put the trait in the consumer's `Package.swift` and run the tests with `xcrun swift test`. For an Xcode project, add a local Swift package to the project. In its `Package.swift`, declare the StateCheck dependency with `traits: [.defaults, "TCA"]` and give one of its targets product dependencies on `StateCheckCore`, `StateCheckTesting`, and `StateCheckTCA`. Link the Xcode test target to that package's product. The test files can then import `StateCheckTCA` directly. This setup passed `xcodebuild test` on macOS and on an iOS 27.2 Simulator, resolving StateCheck from a local Git snapshot tagged `0.0.1`. Selecting the trait in Xcode's package dependency UI is unverified.

Trials observe `.none`, internal `.send` on the main queue, and finite `.run` bodies that await their work directly. For `Scope`, `ifLet`, and `forEach`, route the selected child transitions in the trial's root reducer and map their effects to parent actions. Effect composition such as `.merge` or `.concatenate`, ID cancellation such as `.cancellable` or `.cancel(id:)`, and long-lived effects are unobservable in a trial. Create the native effects inside a lazy `.unobserved` factory. In particular, `.cancel(id:)` cancels when the effect is created. See the [migration guide](docs/phase2/MIGRATION.md) for the supported forms and migration details.

A file that declares `@ObservableState` and imports all of `StateCheckCore` can encounter a collision between the Core type and the Apple module named `Observation`. Split the feature and trial into separate files or selectively import Core declarations.

This trial factory and test come from the [runnable search example](Examples/TCAAdoption/). The migration guide shows the search specification and generator.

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

#### Observation budget

The default observation budget is two seconds of wall-clock time, including time waiting for MainActor. Under load, `notQuiescent(observationBudgetExceeded)` can report `isTimingDependent == true` (`timingDependent` in JSON). Adapter detail can include `effectBodiesPending, unfinishedEffectIDs=[…]` or a specific diagnosis in place of `effectBodiesPending`. Core and redacted output can omit detail.

With Swift 6.4.2, `swift test` runs Swift Testing tests in parallel and XCTest tests serially by default. `--parallel` enables parallel execution for both frameworks, and `--no-parallel` runs both serially. Use `swift test --no-parallel` under Thread Sanitizer or on busy runners. In the macOS verification of an Xcode project that enables the trait through a local Swift package, `xcodebuild test -parallel-testing-enabled NO` ran Swift Testing tests serially. Swift Testing's `@Suite(.serialized)` serializes tests within that suite only. Run the StateCheck tests in a separate process, for example by selecting their own test target in a separate invocation, to isolate them from other suites.

Pass the example's `configuration:` to `expectNoViolations`, `expectViolation`, or `explore` to change the budget. Give `replay(..., observationBudget:)` the same budget when replaying a trace. Diagnostics such as `unsupportedEffect`, `longLivedEffect`, and `externalActionFromEffect` require migration changes. A short or zero budget can help identify these branches. Unobservable boundaries can wait for the full budget, and teardown has a separate, fixed two-second limit for confirming isolation.

## Verify the repository on macOS

Run these commands from the repository root using the selected Xcode toolchain.

```sh
xcrun swift build --build-tests
xcrun swift test
```

To verify the adapter too, enable `TCA` for both commands. The skipped test checks the default, Core-only dependency graph and runs in the first configuration above.

```sh
xcrun swift build --build-tests --traits TCA
xcrun swift test --traits TCA --no-parallel \
  --skip 'CoreDependencyTests.*packageHasNoExternalDependencies'
```

Opening the repository root in Xcode and running its tests with `xcodebuild` are unverified. For a consumer package, see the [migration guide](docs/phase2/MIGRATION.md).

## Quick start

The snippets assume `import CartExample`, `import StateCheckCore`, `import StateCheckTesting`, and `import Testing`. The complete code is in `Sources/Examples/CartExample` and `Tests/AcceptanceTests/ExampleTests.swift`; run it with `swift test`. Note that `CartExample` is a sample bundled with this repository (a target, not a product), so it is not importable from outside; in your own code, replace it with your own types.

The example is a small shopping cart. Its `allowsZeroQuantity` variant has an intentional bug: decrementing the last unit leaves the item in the cart with quantity 0, which the specification catches.

By default the exploration runs 100 trials of up to 30 actions each from seed 0, so the same code explores the same sequences every time. Pass `configuration: ExplorationConfiguration(seed: 42, runs: 500)` to change this.

### 1. Describe the system

`ReducerSystem` adapts a synchronous reducer written in plain Swift. `makeCartSystem` returns a new system for every call, as `explore` requires.

<!-- snippet: cart-model -->
```swift
public struct CartItem: Sendable, Hashable, Codable {
    public var id: String
    public var quantity: Int

    public init(id: String, quantity: Int) {
        self.id = id
        self.quantity = quantity
    }
}

public struct CartState: Sendable, Hashable, Codable {
    public var items: [CartItem] = []

    public init(items: [CartItem] = []) {
        self.items = items
    }
}

public enum CartAction: Sendable, Hashable, Codable {
    case add(id: String)
    case decrement(id: String)
    case remove(id: String)
}

/// `allowsZeroQuantity` has an intentional bug: decrementing the last unit leaves the item
/// in the cart with quantity 0.
public enum CartVariant: Sendable {
    case correct
    case allowsZeroQuantity
}

/// Returns a new system for every call, as `explore` requires.
@MainActor
public func makeCartSystem(_ variant: CartVariant = .correct) -> ReducerSystem<CartState, CartAction> {
    ReducerSystem(initialState: CartState()) { state, action in
        switch action {
        case let .add(id):
            if let index = state.items.firstIndex(where: { $0.id == id }) {
                state.items[index].quantity += 1
            } else {
                state.items.append(CartItem(id: id, quantity: 1))
            }
        case let .decrement(id):
            guard let index = state.items.firstIndex(where: { $0.id == id }) else { return }
            if state.items[index].quantity > 1 || variant == .allowsZeroQuantity {
                state.items[index].quantity -= 1
            } else {
                state.items.remove(at: index)
            }
        case let .remove(id):
            state.items.removeAll { $0.id == id }
        }
    }
}
```
<!-- /snippet: cart-model -->

### 2. Write the specification

`Invariant` is evaluated at the initial state and at every observable boundary after each action. `Contract` relates the state before and after an action; it is not applied to actions for which `when:` returns `nil` (those are counted as `notApplicable`). Specification IDs must be unique within a specification.

<!-- snippet: cart-specification -->
```swift
public let cartSpecification = Specification<CartState, CartAction> {
    Invariant("cart.positive-quantity") { state in
        state.items.allSatisfy { $0.quantity > 0 }
    }
    Contract("cart.remove-deletes-only-target", when: { action -> String? in
        guard case let .remove(id) = action else { return nil }
        return id
    }) { before, id, after in
        after.items == before.items.filter { $0.id != id }
    }
}
```
<!-- /snippet: cart-specification -->

### 3. List the actions to explore

Only the external actions you enumerate here are explored; StateCheck does not look for actions on its own. `isEnabled` decides from the current state whether a kind may run. The kinds form a fixed enumeration, and recorded choice values refer to indexes into the kinds.

<!-- snippet: cart-actions -->
```swift
/// A fixed catalog of item IDs.
public let cartItemIDs = ["A", "B", "C"]

public let cartActions = ActionGenerator<CartState, CartAction> {
    ActionKind("add") { _ in
        Gen.element(of: cartItemIDs).map { CartAction.add(id: $0) }
    }
    ActionKind("decrement", isEnabled: { !$0.items.isEmpty }) { state in
        Gen.element(of: state.items.map(\.id)).map { CartAction.decrement(id: $0) }
    }
    ActionKind("remove", isEnabled: { !$0.items.isEmpty }) { state in
        Gen.element(of: state.items.map(\.id)).map { CartAction.remove(id: $0) }
    }
}
```
<!-- /snippet: cart-actions -->

### 4. Run it with Swift Testing

`expectNoViolations` explores and, unless the verdict is `passed`, records a single issue. `expectViolation(of:)` is for checking that an intentional bug is actually detected. Violations are shrunk; in this example the counterexample shrinks to two steps, `add(A)` and `decrement(A)`.

<!-- snippet: cart-tests -->
```swift
@MainActor
struct CartExampleTests {
    @Test func correctCartHasNoViolations() async {
        await expectNoViolations(cartSpecification, actions: cartActions, codec: .codable) {
            makeCartSystem(.correct)
        }
    }

    @Test func zeroQuantityBugIsFound() async throws {
        let result = try #require(await expectViolation(
            of: "cart.positive-quantity",
            cartSpecification,
            actions: cartActions
        ) {
            makeCartSystem(.allowsZeroQuantity)
        })
        #expect(result.counterexample?.steps.count == 2)
    }
}
```
<!-- /snippet: cart-tests -->

## Reading a failure

The issue message contains the status, the ID of the primary violation, the number of steps before and after shrinking, the exploration seed and the failing run number, and whether the result depends on real time. When the output policy allows choices and the choice sequence has at most 256 values (currently), the message also contains a line beginning with `Replay choices: `; read it with `ChoiceSequence(jsonBytes: Array(json.utf8))` and pass the result to `replay(choices:specification:actions:makeSystem:)` to reproduce that single attempt. The run seed is for diagnostics only: passing it to `ExplorationConfiguration.seed` does not reproduce the same attempt. When you pass a codec, the resulting JSON (`statecheck.result` v1) is attached to the issue.

A generator failure (`systemError` with phase `.generate`) is the exception: the values of the failing step are still uncommitted, so it cannot be replayed from a choice sequence and the issue shows a note instead of a `Replay choices:` line. When the result JSON is attached, its `trace` is absent (a concrete trace cannot represent generation), and its `choices`, if the output policy includes them, holds only the values committed before the failure. Replaying those `choices` runs only the steps before the failing one, so it typically reports `.passed` rather than the generator failure.

## Replaying a saved trace

A concrete trace (`statecheck.trace` v1) can be replayed without a seed or a generator. Check the result's `expectation`: it is `.reproduced`, or `.notReproduced(reason)` when the replay did not match. When the trace is broken, from an unknown version, or redacted, decoding problems are not reported by throwing: the result's `verdict` is `.invalidTrace(reason)`, and `expectation` is `nil`.

The result's `isolation` reports what the trial's single `tearDown` call returned: `.notConfirmed(reason)` warns that work of the replayed trial may still be running, even when the verdict and `stopReason` look clean (an unconfirmed isolation turns a `passed` or `incomplete` verdict into `incomplete(isolationNotConfirmed)`, but leaves `violated` / `systemError` / `notQuiescent` / `invalidTrace` alone). It is `nil` when `tearDown` was never called, because `makeSystem` was not reached or threw. In-memory `replay(_ trace:)` validates the trace's `expectation` like the other entry points do, stopping with `.invalidTrace(malformedDocument)` before creating a system.

Replay takes its own `observationBudget`; pass the same budget the exploration used, otherwise the replay may stop at a different boundary and report a different result. Error descriptions also do not survive the round trip: the exploration verdict carries `errorDescription` only when `includeErrorDescriptions` is enabled, and a replay's verdict has `errorDescription == nil` even when the saved trace's `expectation` is `.reproduced`.

If the saved JSON is read in other languages, note that integers above 2^53 can lose precision in runtimes such as JavaScript: codecs that need portable IDs should encode them as strings.

<!-- snippet: cart-replay -->
```swift
@MainActor
struct CartReplayTests {
    @Test func savedTraceReplaysWithoutSeed() async throws {
        let result = try await explore(cartSpecification, actions: cartActions) {
            makeCartSystem(.allowsZeroQuantity)
        }
        let trace = try #require(try result.document(codec: .codable).trace)
        let bytes = try trace.jsonBytes() // Save these bytes as a regression file.

        let replayed = try await replay(
            json: bytes,
            codec: TraceCodec<CartAction>.codable,
            specification: cartSpecification
        ) {
            makeCartSystem(.allowsZeroQuantity)
        }
        #expect(replayed.expectation == .reproduced)
    }
}
```
<!-- /snippet: cart-replay -->

## Keeping secrets out of shared output

`OutputPolicy` decides what goes into the result JSON, the trace JSON, issue messages, and attachments. A codec built with `redacting(_:)` defaults to `.redacted`: it omits the choice sequence (because redacted values could be reconstructed from indexes into the fixed catalog), free-form specification messages, and observed states. Redacted steps cannot be replayed. Error descriptions are included only when `includeErrorDescriptions` is enabled.

The closure returns `true` for the actions whose payloads are redacted: in this example, `decrement` and `remove` payloads are redacted and `add` payloads are kept. The example must run inside an async `@MainActor` test.

```swift
// Inside an async @MainActor test:
// Return true for the actions whose payloads must not leave the process.
let codec = TraceCodec<CartAction>.codable.redacting { action in
    if case .add = action { return false }
    return true
}
await expectNoViolations(cartSpecification, actions: cartActions, codec: codec) {
    makeCartSystem()
}
```

## Rules for systems and tests

1. **State has value semantics.** The state returned by `snapshot()` shares no mutable reference with the system. `State` and `Action` need not be `Sendable` or `Equatable`; `Action` must be `Codable` if you use `TraceCodec.codable`. Trials run on the MainActor.
2. **The factory returns a fresh system every time.** `makeSystem` must create a new system and new dependencies (clocks, randomness, log destinations) used only by that system on every call. Do not return cached instances or mutable dependencies shared across trials. When the factory returns the same instance a second time within the same exploration, exploration stops with `incomplete(isolationNotConfirmed)` (value types cannot be detected).
3. **Determinism is assumed.** If the generator, specification, codec, and system are pure and their ordering is stable, the same seed yields the same verdict, choice sequence, counterexample, and coverage. When that assumption breaks, StateCheck cannot guarantee that results match. For result JSON to match byte for byte, the action's `Codable` must also be deterministic (for example, no `Set`). Results that depend on real time are marked `timingDependent` (the JSON key; the Swift API is `isTimingDependent`).
4. **Bump `version` when you change what the generator means.** This is the value of `ActionGenerator(version:)`, for example `ActionGenerator(version: "2") { … }`. Bump it when you add, remove, or reorder kinds, change the contents or ordering of a catalog, or change how `Gen` draws values. Fingerprinting can detect only changes to `version` and to the order of kind names. If you do not bump it, saved choice sequences will point at different actions.
5. **Do not call `#expect` or `Issue.record` inside specifications, generators, codecs, or systems.** Exploration and shrinking run the same code hundreds of times, so issues would pile up. Report violations through the specification's return value (`Bool` / `Evaluation`), generation failures through `GenerationStop`, and system failures by throwing.
6. **Constraints.** An infinite loop inside a synchronous reducer occupies the MainActor and cannot be interrupted by the observation budget. The explorer checks time limits and cancellation at its checkpoints. It also treats a `CancellationError` thrown by `send` while the task is cancelled as task cancellation.

## License

Copyright 2026 yuta24. Licensed under the Apache License, Version 2.0; see [`LICENSE`](LICENSE) and [`NOTICE`](NOTICE).
