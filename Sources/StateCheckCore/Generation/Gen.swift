/// A generator of values driven by a `ChoiceSource`. Shrinking happens on the choice sequence,
/// so generators carry no shrinker of their own.
///
/// Closures are `@MainActor @Sendable` (decision D2): they run on the main actor during a trial,
/// so they may capture non-`Sendable` state that lives there (e.g. the `State` passed to
/// `ActionKind.generate`).
public struct Gen<Value>: Sendable {
    @usableFromInline
    let body: @MainActor @Sendable (inout ChoiceSource) throws(GenerationStop) -> Value

    public init(_ run: @escaping @MainActor @Sendable (inout ChoiceSource) throws(GenerationStop) -> Value) {
        self.body = run
    }

    @MainActor
    public func run(_ source: inout ChoiceSource) throws(GenerationStop) -> Value {
        fatalError("PR-1")
    }

    public func map<T>(_ transform: @escaping @MainActor @Sendable (Value) -> T) -> Gen<T> {
        fatalError("PR-1")
    }

    public func flatMap<T>(_ transform: @escaping @MainActor @Sendable (Value) -> Gen<T>) -> Gen<T> {
        fatalError("PR-1")
    }
}

extension Gen where Value: Sendable {
    public static func always(_ value: Value) -> Gen<Value> {
        fatalError("PR-1")
    }
}

extension Gen {
    /// Picks an element by index; shrinks toward the first element. Empty `elements` is a
    /// generator failure (`emptyDomain`). Main-actor isolated so that non-`Sendable` elements
    /// obtained from the state can be used.
    @MainActor
    public static func element(of elements: [Value]) -> Gen<Value> {
        fatalError("PR-1")
    }

    /// Picks one generator by index, then runs it. Empty `generators` is `emptyDomain`.
    public static func oneOf(_ generators: [Gen<Value>]) -> Gen<Value> {
        fatalError("PR-1")
    }

    /// Draws the length first (offset from `count.lowerBound`), then the elements. A negative
    /// lower bound is `invalidCount`.
    public static func array(of element: Gen<Value>, count: ClosedRange<Int>) -> Gen<[Value]> {
        fatalError("PR-1")
    }
}

extension Gen where Value == Int {
    /// Any range, including `Int.min...Int.max`. The recorded choice `k` is the rank of the value
    /// in the order `t, t+1, t-1, t+2, t-2, …` (values outside the range skipped), where `t` is the
    /// element of the range closest to zero. Shrinks toward `t`.
    public static func int(in range: ClosedRange<Int>) -> Gen<Int> { fatalError("PR-1") }
}

extension Gen where Value == Bool {
    /// Shrinks toward `false`.
    public static var bool: Gen<Bool> { fatalError("PR-1") }
}
